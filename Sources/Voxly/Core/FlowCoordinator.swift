import AppKit
import ApplicationServices
import Foundation
import Observation
import os
import ServiceManagement

@MainActor
@Observable
final class FlowCoordinator {
    static let shared = FlowCoordinator()

    let settings = AppSettings.shared
    let permissions = PermissionManager.shared
    let audioRecorder = AudioRecorder()
    let transcriptionService = TranscriptionService()
    let textProcessor = TextProcessor()
    let textInserter = TextInserter()
    let hotkeyManager = HotkeyManager()

    var phase: DictationPhase = .idle {
        didSet { onPhaseChanged?(phase) }
    }
    var availableMicrophones: [AudioInputDevice] = []
    var lastError: String?
    var launchAtLoginEnabled: Bool = false

    var onPhaseChanged: ((DictationPhase) -> Void)?

    private let logger = Logger(subsystem: "com.pankaj.Voxly", category: "Coordinator")
    private var activeTask: Task<Void, Never>?
    private var liveStreamTask: Task<Void, Never>?
    private var noticeDismissTask: Task<Void, Never>?
    private var isHandsFreeSession = false
    private var isFinishingRelease = false
    private var liveCommittedText = ""
    private var cachedSounds: [String: NSSound] = [:]

    private init() {
        refreshMicrophones()
        refreshLaunchAtLoginStatus()
        configureHotkey()
        hotkeyManager.onAction = { [weak self] action in
            self?.handleHotkeyAction(action)
        }
        permissions.onPermissionsChanged = { [weak self] oldStatus, newStatus in
            guard let self else { return }
            let axBecameGranted = !oldStatus.accessibility && newStatus.accessibility
            let inputBecameGranted = !oldStatus.inputMonitoring && newStatus.inputMonitoring
            if axBecameGranted || inputBecameGranted {
                self.restartHotkeyListener()
            }
            if !oldStatus.microphone && newStatus.microphone {
                self.audioRecorder.prewarm(deviceUID: self.settings.selectedMicUID)
            }
        }
    }

    func startup() {
        permissions.refresh()
        permissions.startLivePolling()
        refreshMicrophones()
        refreshLaunchAtLoginStatus()
        hotkeyManager.start()
        logger.info("Voxly started. tapActive=\(self.hotkeyManager.isTapActive, privacy: .public) mic=\(self.permissions.status.microphone, privacy: .public) ax=\(self.permissions.status.accessibility, privacy: .public)")

        // Prewarm audio engine and sound cues so recording starts with minimal latency
        if permissions.status.microphone {
            audioRecorder.prewarm(deviceUID: settings.selectedMicUID)
        }
        preloadCueSounds()

        // Preload WhisperKit model in the background if already cached locally
        if settings.backend == .whisperKit,
           transcriptionService.isModelCachedLocally(
            settings.whisperModel,
            modelsDir: settings.modelsDirectoryURL
           ) {
            transcriptionService.prepareWhisperModel(
                settings.whisperModel,
                modelsDir: settings.modelsDirectoryURL
            )
        }
    }

    func shutdown() {
        liveStreamTask?.cancel()
        permissions.stopLivePolling()
        hotkeyManager.stop()
        audioRecorder.cancelRecording()
    }

    func refreshMicrophones() {
        availableMicrophones = AudioRecorder.availableInputDevices()
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            lastError = error.localizedDescription
        }
        refreshLaunchAtLoginStatus()
    }

    func configureHotkey() {
        hotkeyManager.configure(
            preset: settings.hotkeyPreset,
            triggerMode: settings.triggerMode
        )
    }

    func restartHotkeyListener() {
        configureHotkey()
        hotkeyManager.start()
        permissions.refresh()
        logger.info("Hotkey restarted. tapActive=\(self.hotkeyManager.isTapActive, privacy: .public) ax=\(self.permissions.status.accessibility, privacy: .public)")
    }

    func toggleManualRecording() {
        switch phase {
        case .idle, .notice:
            startRecording(handsFree: true)
        case .listening:
            finishRecording()
        case .transcribing, .polishing:
            break
        }
    }

    func cancelActiveRecording() {
        hotkeyManager.forceResetToIdle()
        liveStreamTask?.cancel()
        liveStreamTask = nil
        activeTask?.cancel()
        audioRecorder.cancelRecording()
        Task {
            if !liveCommittedText.isEmpty {
                _ = await textInserter.applyLiveDelta(from: liveCommittedText, to: "")
                liveCommittedText = ""
            }
            textInserter.finishLiveSession(restoreClipboard: settings.restoreClipboard)
        }
        isHandsFreeSession = false
        isFinishingRelease = false
        if settings.playSoundCues {
            playCue(named: "Basso", volume: 0.45)
        }
        phase = .idle
    }

    private func handleHotkeyAction(_ action: HotkeyManager.Action) {
        switch action {
        case .startRecording(let handsFree):
            startRecording(handsFree: handsFree)
        case .promoteToHandsFree:
            isHandsFreeSession = true
            if case .listening = phase {
                phase = .listening(handsFree: true)
                if settings.playSoundCues {
                    playCue(named: "Morse", volume: 0.55)
                }
            }
        case .finishRecording:
            finishRecording()
        case .cancelRecording:
            liveStreamTask?.cancel()
            liveStreamTask = nil
            activeTask?.cancel()
            audioRecorder.cancelRecording()
            if !liveCommittedText.isEmpty {
                let committed = liveCommittedText
                liveCommittedText = ""
                Task {
                    _ = await textInserter.applyLiveDelta(from: committed, to: "")
                    textInserter.finishLiveSession(restoreClipboard: settings.restoreClipboard)
                }
            } else {
                textInserter.finishLiveSession(restoreClipboard: settings.restoreClipboard)
            }
            isHandsFreeSession = false
            isFinishingRelease = false
            phase = .idle
        }
    }

    private func startRecording(handsFree: Bool) {
        if case .transcribing = phase { return }
        if case .polishing = phase { return }
        if isFinishingRelease { return }

        noticeDismissTask?.cancel()

        // Use cached mic status on the hot path instead of running slow TCC/CGEvent probes on keypress
        if !permissions.status.microphone {
            permissions.refresh()
        }
        guard permissions.status.microphone else {
            hotkeyManager.forceResetToIdle()
            Task {
                let granted = await permissions.requestMicrophone()
                if !granted {
                    showNotice("Enable Microphone in Settings", isError: true, duration: 2.8)
                }
            }
            return
        }

        do {
            liveCommittedText = ""
            isHandsFreeSession = handsFree
            lastError = nil
            // Update HUD & play cached sound immediately, then start prewarmed audio engine
            phase = .listening(handsFree: handsFree)
            if settings.playSoundCues {
                playCue(named: settings.startSoundName, volume: Float(settings.soundVolume))
            }
            try audioRecorder.startRecording(deviceUID: settings.selectedMicUID)
            textInserter.beginLiveSession(captureClipboard: settings.restoreClipboard)
            startLiveStreamIfEnabled()
        } catch {
            hotkeyManager.forceResetToIdle()
            phase = .idle
            lastError = error.localizedDescription
            showNotice("Mic error: \(error.localizedDescription)", isError: true, duration: 3.0)
        }
    }

    private func startLiveStreamIfEnabled() {
        liveStreamTask?.cancel()
        liveStreamTask = nil

        guard settings.liveStreamInsertion,
              AXIsProcessTrusted(),
              settings.backend == .whisperKit,
              transcriptionService.loadedVariant == settings.whisperModel else {
            return
        }

        liveStreamTask = Task { [weak self] in
            guard let self else { return }
            // Wait slightly so first words are captured cleanly
            try? await Task.sleep(for: .milliseconds(750))

            while !Task.isCancelled {
                guard case .listening = self.phase else { break }
                let snapshot = self.audioRecorder.currentSamplesSnapshot()
                if snapshot.count >= 11_200 { // >= 0.7s
                    do {
                        let raw = try await self.transcriptionService.transcribe(
                            samples: snapshot,
                            settings: self.settings
                        )
                        try Task.checkCancellation()
                        guard case .listening = self.phase else { break }

                        let stabilized = self.stabilizePartialTranscript(raw)
                        if !stabilized.isEmpty && stabilized != self.liveCommittedText {
                            let outcome = await self.textInserter.applyLiveDelta(
                                from: self.liveCommittedText,
                                to: stabilized,
                                pressEnterAfter: false
                            )
                            if outcome.pasted {
                                self.liveCommittedText = stabilized
                            }
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        self.logger.debug("Live stream chunk skipped: \(error.localizedDescription, privacy: .public)")
                    }
                }
                try? await Task.sleep(for: .milliseconds(650))
            }
        }
    }

    private func stabilizePartialTranscript(_ raw: String) -> String {
        let cleaned = textProcessor.applyRuleCleanup(raw, removeFillers: settings.removeFillerWords)
        let words = cleaned.split(whereSeparator: \.isWhitespace).map(String.init)
        // Hold back the very last in-progress word while speaking to avoid backspacing partial syllables
        guard words.count >= 2 else { return "" }
        return words.dropLast().joined(separator: " ") + " "
    }

    func finishRecording() {
        guard case .listening = phase, !isFinishingRelease else { return }
        isFinishingRelease = true

        liveStreamTask?.cancel()
        liveStreamTask = nil

        if settings.playSoundCues {
            playCue(named: settings.stopSoundName, volume: Float(settings.soundVolume))
        }

        let targetApp = textInserter.frontmostAppName()
        let backendSnapshot = settings.backend
        let cleanupSnapshot = settings.cleanupMode
        let committedPrefix = liveCommittedText

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isFinishingRelease = false }

            try? await Task.sleep(for: .milliseconds(120))
            let (samples, duration) = self.audioRecorder.stopRecording()
            self.isHandsFreeSession = false
            self.hotkeyManager.forceResetToIdle()

            guard samples.count > 2000, duration >= 0.12 else {
                self.liveCommittedText = ""
                self.textInserter.finishLiveSession(restoreClipboard: self.settings.restoreClipboard)
                self.phase = .idle
                return
            }

            self.phase = .transcribing

            do {
                let raw = try await self.transcriptionService.transcribe(
                    samples: samples,
                    settings: self.settings
                )

                try Task.checkCancellation()

                let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedRaw.isEmpty else {
                    if !committedPrefix.isEmpty {
                        _ = await self.textInserter.applyLiveDelta(from: committedPrefix, to: "")
                    }
                    self.liveCommittedText = ""
                    self.textInserter.finishLiveSession(restoreClipboard: self.settings.restoreClipboard)
                    self.showNotice("No speech detected", isError: false, duration: 1.5)
                    return
                }

                if cleanupSnapshot == .appleIntelligence || cleanupSnapshot == .cloudLLM {
                    self.phase = .polishing
                }

                let finalText = await self.textProcessor.process(
                    rawText: trimmedRaw,
                    targetAppName: targetApp,
                    settings: self.settings
                )

                try Task.checkCancellation()

                guard !finalText.isEmpty else {
                    self.liveCommittedText = ""
                    self.textInserter.finishLiveSession(restoreClipboard: self.settings.restoreClipboard)
                    self.phase = .idle
                    return
                }

                let outcome: TextInserter.InsertionOutcome
                if !committedPrefix.isEmpty {
                    outcome = await self.textInserter.applyLiveDelta(
                        from: committedPrefix,
                        to: finalText,
                        pressEnterAfter: self.settings.autoEnterAfterPaste
                    )
                    self.liveCommittedText = ""
                    self.textInserter.finishLiveSession(restoreClipboard: self.settings.restoreClipboard)
                } else {
                    self.textInserter.finishLiveSession(restoreClipboard: false)
                    outcome = await self.textInserter.insertText(
                        finalText,
                        restoreClipboard: self.settings.restoreClipboard,
                        pressEnterAfter: self.settings.autoEnterAfterPaste
                    )
                }

                let words = finalText.split(whereSeparator: \.isWhitespace).count
                let record = TranscriptRecord(
                    rawText: trimmedRaw,
                    finalText: finalText,
                    targetAppName: outcome.targetAppName,
                    durationSeconds: duration,
                    wordCount: words,
                    backendName: backendSnapshot.displayName
                )
                self.settings.addHistoryRecord(record)
                self.logger.info("Inserted \(words) words into \(outcome.targetAppName, privacy: .public) pasted=\(outcome.pasted, privacy: .public)")

                if outcome.pasted {
                    self.phase = .idle
                } else {
                    self.showNotice(
                        "Copied! Grant Accessibility to auto-paste",
                        isError: true,
                        duration: 3.0
                    )
                }
            } catch is CancellationError {
                self.liveCommittedText = ""
                self.textInserter.finishLiveSession(restoreClipboard: self.settings.restoreClipboard)
                self.phase = .idle
            } catch {
                self.liveCommittedText = ""
                self.textInserter.finishLiveSession(restoreClipboard: self.settings.restoreClipboard)
                self.lastError = error.localizedDescription
                self.logger.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
                self.showNotice(error.localizedDescription, isError: true, duration: 3.2)
            }
        }
    }

    private func showNotice(_ message: String, isError: Bool, duration: TimeInterval) {
        noticeDismissTask?.cancel()
        phase = .notice(message: message, isError: isError)
        noticeDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            if case .notice = self.phase {
                self.phase = .idle
            }
        }
    }

    func previewSound(named soundName: String) {
        playCue(named: soundName, volume: Float(settings.soundVolume))
    }

    private func preloadCueSounds() {
        for name in [settings.startSoundName, settings.stopSoundName, "Morse", "Basso"] {
            _ = soundInstance(named: name)
        }
    }

    private func soundInstance(named soundName: String) -> NSSound? {
        guard soundName != SoundChoice.noneName, !soundName.isEmpty else { return nil }
        if let existing = cachedSounds[soundName] {
            return existing
        }
        let path = "/System/Library/Sounds/\(soundName).aiff"
        let sound = NSSound(contentsOfFile: path, byReference: true) ?? NSSound(named: NSSound.Name(soundName))
        if let sound {
            cachedSounds[soundName] = sound
        }
        return sound
    }

    private func playCue(named soundName: String, volume: Float) {
        guard let sound = soundInstance(named: soundName) else { return }
        sound.stop()
        sound.volume = max(0.05, min(1.0, volume))
        sound.play()
    }
}
