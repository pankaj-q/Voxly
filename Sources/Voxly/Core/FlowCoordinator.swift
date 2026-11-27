import AppKit
import Foundation
import Observation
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

    private var activeTask: Task<Void, Never>?
    private var noticeDismissTask: Task<Void, Never>?
    private var isHandsFreeSession = false
    private var isFinishingRelease = false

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
        }
    }

    func startup() {
        permissions.refresh()
        permissions.startLivePolling()
        refreshMicrophones()
        refreshLaunchAtLoginStatus()
        hotkeyManager.start()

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
        activeTask?.cancel()
        audioRecorder.cancelRecording()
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
            activeTask?.cancel()
            audioRecorder.cancelRecording()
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
        permissions.refresh()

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
            try audioRecorder.startRecording(deviceUID: settings.selectedMicUID)
            isHandsFreeSession = handsFree
            lastError = nil
            phase = .listening(handsFree: handsFree)
            if settings.playSoundCues {
                playCue(named: settings.startSoundName, volume: Float(settings.soundVolume))
            }
        } catch {
            hotkeyManager.forceResetToIdle()
            lastError = error.localizedDescription
            showNotice("Mic error: \(error.localizedDescription)", isError: true, duration: 3.0)
        }
    }

    func finishRecording() {
        guard case .listening = phase, !isFinishingRelease else { return }
        isFinishingRelease = true

        // Play release sound immediately when shortcut key is released
        if settings.playSoundCues {
            playCue(named: settings.stopSoundName, volume: Float(settings.soundVolume))
        }

        let targetApp = textInserter.frontmostAppName()
        let backendSnapshot = settings.backend
        let cleanupSnapshot = settings.cleanupMode

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isFinishingRelease = false }

            // Brief tail capture (120ms) so the last syllable isn't clipped on key release
            try? await Task.sleep(for: .milliseconds(120))
            let (samples, duration) = self.audioRecorder.stopRecording()
            self.isHandsFreeSession = false
            self.hotkeyManager.forceResetToIdle()

            guard samples.count > 2000, duration >= 0.12 else {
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
                    self.phase = .idle
                    return
                }

                let outcome = await self.textInserter.insertText(
                    finalText,
                    restoreClipboard: self.settings.restoreClipboard,
                    pressEnterAfter: self.settings.autoEnterAfterPaste
                )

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
                self.phase = .idle
            } catch {
                self.lastError = error.localizedDescription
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

    private func playCue(named soundName: String, volume: Float) {
        guard soundName != SoundChoice.noneName, !soundName.isEmpty else { return }
        let path = "/System/Library/Sounds/\(soundName).aiff"
        if let sound = NSSound(contentsOfFile: path, byReference: true) {
            sound.volume = max(0.05, min(1.0, volume))
            sound.play()
        } else if let named = NSSound(named: NSSound.Name(soundName)) {
            named.volume = max(0.05, min(1.0, volume))
            named.play()
        }
    }
}
