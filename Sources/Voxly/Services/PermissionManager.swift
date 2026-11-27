import AppKit
@preconcurrency import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import Observation
import Speech

@MainActor
@Observable
final class PermissionManager {
    static let shared = PermissionManager()

    var status = PermissionStatus()
    var onPermissionsChanged: ((PermissionStatus, PermissionStatus) -> Void)?

    private var pollTimer: Timer?
    private var activeObserver: NSObjectProtocol?

    var runningBundlePath: String {
        Bundle.main.bundleURL.path
    }

    private init() {
        refresh()
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    func startLivePolling() {
        stopLivePolling()
        refresh()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    func stopLivePolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func refresh() {
        let previous = status
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let ax = AXIsProcessTrusted()
        // CGPreflightListenEventAccess caches false in-process after denial until relaunch,
        // and Accessibility alone also allows CGEvent.tapCreate. Probe live event tap capability too.
        let inputMon = CGPreflightListenEventAccess() || Self.canCreateListenEventTap()
        let speech = SFSpeechRecognizer.authorizationStatus() == .authorized
        let next = PermissionStatus(
            microphone: mic,
            accessibility: ax,
            inputMonitoring: inputMon,
            speechRecognition: speech
        )
        if next != previous {
            status = next
            onPermissionsChanged?(previous, next)
        }
    }

    private static func canCreateListenEventTap() -> Bool {
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        let callback: CGEventTapCallBack = { _, _, event, _ in
            Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else {
            return false
        }
        CFMachPortInvalidate(tap)
        return true
    }

    func requestMicrophone() async -> Bool {
        let authStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        switch authStatus {
        case .authorized:
            refresh()
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            refresh()
            if !granted {
                openMicrophoneSettings()
            }
            return granted
        case .denied, .restricted:
            openMicrophoneSettings()
            return false
        @unknown default:
            openMicrophoneSettings()
            return false
        }
    }

    func requestAccessibilityPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        refresh()
        if !trusted {
            openAccessibilitySettings()
        }
    }

    func requestInputMonitoring() {
        let granted = CGRequestListenEventAccess()
        refresh()
        if !granted && !status.inputMonitoring {
            openInputMonitoringSettings()
        }
    }

    func requestSpeechRecognition() async -> Bool {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current == .authorized {
            refresh()
            return true
        }
        if current == .denied || current == .restricted {
            openSpeechRecognitionSettings()
            return false
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { authStatus in
                Task { @MainActor in
                    self.refresh()
                    if authStatus != .authorized {
                        self.openSpeechRecognitionSettings()
                    }
                    continuation.resume(returning: authStatus == .authorized)
                }
            }
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }

    func openMicrophoneSettings() {
        openPrivacyPane("Privacy_Microphone")
    }

    func openAccessibilitySettings() {
        openPrivacyPane("Privacy_Accessibility")
    }

    func openInputMonitoringSettings() {
        openPrivacyPane("Privacy_ListenEvent")
    }

    func openSpeechRecognitionSettings() {
        openPrivacyPane("Privacy_SpeechRecognition")
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
