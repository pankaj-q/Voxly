import AppKit
import ApplicationServices
@preconcurrency import AVFoundation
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
        didSet {
            for observer in phaseObservers {
                observer(phase)
            }
        }
    }
    var availableMicrophones: [AudioInputDevice] = []
    var lastError: String?
    var launchAtLoginEnabled: Bool = false

    private var phaseObservers: [(DictationPhase) -> Void] = []

    func addPhaseObserver(_ observer: @escaping (DictationPhase) -> Void) {
        phaseObservers.append(observer)
    }

    private let logger = Logger(subsystem: "com.pankaj.Voxly", category: "Coordinator")
    private var activeTask: Task<Void, Never>?
    private var liveStreamTask: Task<Void, Never>?
    private var chunkPollTask: Task<Void, Never>?
    private var inFlightChunkTask: Task<String?, Error>?
    private var completedChunkTexts: [String] = []
    private var chunkFallbackTriggered = false
    private var noticeDismissTask: Task<Void, Never>?
    private var isHandsFreeSession = false
    private var isFinishingRelease = false
    private var liveCommittedText = ""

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
        Analytics.capture("voxly_started", properties: [
            "backend": settings.backend.rawValue,
            "hotkey_tap_active": hotkeyManager.isTapActive,
            "microphone_permission": permissions.status.microphone,
            "accessibility_permission": permissions.status.accessibility
        ])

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
        stopBackgroundChunking(cancelInFlight: true)
        transcriptionService.cancelAppleSpeechStreaming()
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
            Analytics.capture("launch_at_login_changed", properties: ["enabled": enabled])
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
        if phase.isActive {
            Analytics.capture("dictation_cancelled", properties: ["backend": settings.backend.rawValue])
        }
        hotkeyManager.forceResetToIdle()
        liveStreamTask?.cancel()
        liveStreamTask = nil
        stopBackgroundChunking(cancelInFlight: true)
        transcriptionService.cancelAppleSpeechStreaming()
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
            Analytics.capture("dictation_cancelled", properties: ["backend": settings.backend.rawValue])
            liveStreamTask?.cancel()
            liveStreamTask = nil
            stopBackgroundChunking(cancelInFlight: true)
            transcriptionService.cancelAppleSpeechStreaming()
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
            completedChunkTexts.removeAll()
            chunkFallbackTriggered = false
            stopBackgroundChunking(cancelInFlight: true)
            isHandsFreeSession = handsFree
            lastError = nil
            // Update HUD & play cached sound immediately, then start prewarmed audio engine
            phase = .listening(handsFree: handsFree)
            if settings.playSoundCues {
                playCue(named: settings.startSoundName, volume: Float(settings.soundVolume))
            }
            let streamHandler: (@Sendable (AVAudioPCMBuffer) -> Void)? =
                settings.backend == .appleSpeech
                ? transcriptionService.beginAppleSpeechStreaming(languageCode: settings.languageCode)
                : nil
            try audioRecorder.startRecording(
                deviceUID: settings.selectedMicUID,
                onConvertedBuffer: streamHandler
            )
            if settings.backend != .appleSpeech {
                startBackgroundChunkWorker()
            }
            textInserter.beginLiveSession(captureClipboard: settings.restoreClipboard)
            Analytics.capture("dictation_started", properties: [
                "hands_free": handsFree,
                "backend": settings.backend.rawValue
            ])
        } catch {
            transcriptionService.cancelAppleSpeechStreaming()
            stopBackgroundChunking(cancelInFlight: true)
            hotkeyManager.forceResetToIdle()
            phase = .idle
            lastError = error.localizedDescription
            showNotice("Mic error: \(error.localizedDescription)", isError: true, duration: 3.0)
        }
    }

    private func startBackgroundChunkWorker() {
        chunkPollTask?.cancel()
        chunkPollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled,
                      case .listening = self.phase,
                      self.audioRecorder.isRecording,
                      !self.chunkFallbackTriggered else {
                    break
                }
                guard let chunk = self.audioRecorder.popReadySpeechChunk(minSeconds: 5.0, maxSeconds: 12.0) else {
                    continue
                }
                guard AudioRecorder.hasActiveSpeech(in: chunk) else {
                    continue
                }
                let settingsSnapshot = self.settings
                let worker = Task<String?, Error> { [weak self] in
                    guard let self else { return nil }
                    let text = try await self.transcriptionService.transcribe(samples: chunk, settings: settingsSnapshot)
                    return text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                self.inFlightChunkTask = worker
                do {
                    if let chunkText = try await worker.value, !chunkText.isEmpty {
                        self.completedChunkTexts.append(chunkText)
                    }
                } catch is CancellationError {
                    break
                } catch {
                    self.chunkFallbackTriggered = true
                    break
                }
                if self.inFlightChunkTask == worker {
                    self.inFlightChunkTask = nil
                }
            }
        }
    }

    private func stopBackgroundChunking(cancelInFlight: Bool) {
        chunkPollTask?.cancel()
        chunkPollTask = nil
        if cancelInFlight {
            inFlightChunkTask?.cancel()
            inFlightChunkTask = nil
            completedChunkTexts.removeAll()
        }
    }

    func finishRecording() {
        guard case .listening = phase, !isFinishingRelease else { return }
        isFinishingRelease = true

        liveStreamTask?.cancel()
        liveStreamTask = nil
        chunkPollTask?.cancel()
        chunkPollTask = nil

        let targetApp = textInserter.frontmostAppName()
        let backendSnapshot = settings.backend
        let cleanupSnapshot = settings.cleanupMode
        let committedPrefix = liveCommittedText
        let shouldPlayStopCue = settings.playSoundCues
        let stopCueName = settings.stopSoundName
        let cueVolume = Float(settings.soundVolume)

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isFinishingRelease = false
                self.inFlightChunkTask = nil
                self.completedChunkTexts.removeAll()
            }

            // Short trailing settle, stop mic capture FIRST, then play stop cue cleanly
            try? await Task.sleep(for: .milliseconds(25))
            let capture = self.audioRecorder.stopRecordingTail()
            if shouldPlayStopCue {
                self.playCue(named: stopCueName, volume: cueVolume)
            }
            self.isHandsFreeSession = false
            self.hotkeyManager.forceResetToIdle()

            guard capture.allSamples.count > 2000, capture.duration >= 0.12 else {
                self.inFlightChunkTask?.cancel()
                self.transcriptionService.cancelAppleSpeechStreaming()
                self.liveCommittedText = ""
                self.textInserter.finishLiveSession(restoreClipboard: self.settings.restoreClipboard)
                self.phase = .idle
                return
            }

            self.phase = .transcribing

            do {
                let raw: String
                if backendSnapshot == .appleSpeech {
                    if let streamed = await self.transcriptionService.finishAppleSpeechStreaming(),
                       !streamed.isEmpty {
                        raw = streamed
                    } else {
                        raw = try await self.transcriptionService.transcribe(
                            samples: capture.allSamples,
                            settings: self.settings
                        )
                    }
                } else {
                    if let pendingWorker = self.inFlightChunkTask {
                        self.inFlightChunkTask = nil
                        do {
                            if let pendingText = try await pendingWorker.value, !pendingText.isEmpty {
                                self.completedChunkTexts.append(pendingText)
                            }
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            self.chunkFallbackTriggered = true
                        }
                    }

                    if !self.chunkFallbackTriggered && !self.completedChunkTexts.isEmpty {
                        var tailText = ""
                        if capture.tailSamples.count > 1600,
                           AudioRecorder.hasActiveSpeech(in: capture.tailSamples) {
                            tailText = try await self.transcriptionService.transcribe(
                                samples: capture.tailSamples,
                                settings: self.settings
                            )
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        var parts = self.completedChunkTexts
                        if !tailText.isEmpty {
                            parts.append(tailText)
                        }
                        raw = parts.joined(separator: " ")
                    } else {
                        raw = try await self.transcriptionService.transcribe(
                            samples: capture.allSamples,
                            settings: self.settings
                        )
                    }
                }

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
                    durationSeconds: capture.duration,
                    wordCount: words,
                    backendName: backendSnapshot.displayName
                )
                self.settings.addHistoryRecord(record)
                Analytics.capture("dictation_completed", properties: [
                    "backend": backendSnapshot.rawValue,
                    "cleanup_mode": cleanupSnapshot.rawValue,
                    "language": self.settings.languageCode,
                    "duration_seconds": capture.duration,
                    "word_count": words,
                    "pasted": outcome.pasted
                ])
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
                Analytics.capture("dictation_failed", properties: [
                    "backend": backendSnapshot.rawValue,
                    "cleanup_mode": cleanupSnapshot.rawValue
                ])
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
        SoundEffectManager.shared.preloadAll()
        for name in [settings.startSoundName, settings.stopSoundName, "Morse", "Basso"] {
            SoundEffectManager.shared.playCue(named: "", volume: 0)
            _ = name
        }
    }

    private func playCue(named soundName: String, volume: Float) {
        SoundEffectManager.shared.playCue(named: soundName, volume: volume)
    }
}
