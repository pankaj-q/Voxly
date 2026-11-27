import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

@MainActor
final class TextInserter {
    static let syntheticEventTag: Int64 = 0x564F584C // "VOXL"

    struct InsertionOutcome {
        let pasted: Bool
        let targetAppName: String
    }

    struct LiveDelta: Equatable {
        let deleteCount: Int
        let appendText: String
    }

    private struct PasteboardSnapshot {
        let items: [[NSPasteboard.PasteboardType: Data]]
    }

    private var sessionSnapshot: PasteboardSnapshot?
    private var sessionLastChangeCount: Int?

    func frontmostAppName() -> String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "Active App"
    }

    func beginLiveSession(captureClipboard: Bool) {
        let pasteboard = NSPasteboard.general
        sessionSnapshot = captureClipboard ? capturePasteboard(pasteboard) : nil
        sessionLastChangeCount = nil
    }

    func finishLiveSession(restoreClipboard: Bool) {
        guard restoreClipboard, let snapshot = sessionSnapshot else {
            sessionSnapshot = nil
            sessionLastChangeCount = nil
            return
        }
        let expectedCount = sessionLastChangeCount
        let pasteboard = NSPasteboard.general
        sessionSnapshot = nil
        sessionLastChangeCount = nil

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            if expectedCount == nil || pasteboard.changeCount == expectedCount {
                self.restorePasteboard(snapshot, to: pasteboard)
            }
        }
    }

    func applyLiveDelta(
        from previousText: String,
        to nextText: String,
        pressEnterAfter: Bool = false
    ) async -> InsertionOutcome {
        let appName = frontmostAppName()
        let delta = Self.computeDelta(from: previousText, to: nextText)

        let pasteboard = NSPasteboard.general
        let hasAccessibility = AXIsProcessTrusted()

        guard hasAccessibility else {
            if !nextText.isEmpty {
                pasteboard.clearContents()
                pasteboard.setString(nextText, forType: .string)
                sessionLastChangeCount = pasteboard.changeCount
            }
            return InsertionOutcome(pasted: false, targetAppName: appName)
        }

        if delta.deleteCount == 0 && delta.appendText.isEmpty {
            if pressEnterAfter {
                try? await Task.sleep(for: .milliseconds(60))
                await sendKeyPress(virtualKey: CGKeyCode(kVK_Return), flags: [])
            }
            return InsertionOutcome(pasted: true, targetAppName: appName)
        }

        if delta.deleteCount > 0 {
            for _ in 0..<delta.deleteCount {
                await sendKeyPress(virtualKey: CGKeyCode(kVK_Delete), flags: [], holdMs: 4)
                try? await Task.sleep(for: .milliseconds(4))
            }
            try? await Task.sleep(for: .milliseconds(25))
        }

        if !delta.appendText.isEmpty {
            pasteboard.clearContents()
            pasteboard.setString(delta.appendText, forType: .string)
            sessionLastChangeCount = pasteboard.changeCount
            try? await Task.sleep(for: .milliseconds(40))
            await sendKeyPress(virtualKey: CGKeyCode(kVK_ANSI_V), flags: .maskCommand)
        }

        if pressEnterAfter {
            try? await Task.sleep(for: .milliseconds(85))
            await sendKeyPress(virtualKey: CGKeyCode(kVK_Return), flags: [])
        }

        return InsertionOutcome(pasted: true, targetAppName: appName)
    }

    func insertText(
        _ text: String,
        restoreClipboard: Bool,
        pressEnterAfter: Bool
    ) async -> InsertionOutcome {
        let appName = frontmostAppName()
        let pasteboard = NSPasteboard.general
        let snapshot = restoreClipboard ? capturePasteboard(pasteboard) : nil

        // Let any recently released modifier key (e.g. Right Option / Fn) settle cleanly
        try? await Task.sleep(for: .milliseconds(35))

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let writtenChangeCount = pasteboard.changeCount

        let hasAccessibility = AXIsProcessTrusted()
        guard hasAccessibility else {
            return InsertionOutcome(pasted: false, targetAppName: appName)
        }

        // Give Electron / browser / terminal apps enough time to observe pasteboard update
        try? await Task.sleep(for: .milliseconds(45))
        await sendKeyPress(virtualKey: CGKeyCode(kVK_ANSI_V), flags: .maskCommand)

        if pressEnterAfter {
            try? await Task.sleep(for: .milliseconds(85))
            await sendKeyPress(virtualKey: CGKeyCode(kVK_Return), flags: [])
        }

        if let snapshot {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                if pasteboard.changeCount == writtenChangeCount {
                    self.restorePasteboard(snapshot, to: pasteboard)
                }
            }
        }

        return InsertionOutcome(pasted: true, targetAppName: appName)
    }

    static func computeDelta(from previousText: String, to nextText: String) -> LiveDelta {
        let prevChars = Array(previousText)
        let nextChars = Array(nextText)
        var common = 0
        let limit = min(prevChars.count, nextChars.count)
        while common < limit && prevChars[common] == nextChars[common] {
            common += 1
        }
        let deleteCount = prevChars.count - common
        let appendText = String(nextChars.dropFirst(common))
        return LiveDelta(deleteCount: deleteCount, appendText: appendText)
    }

    private func sendKeyPress(virtualKey: CGKeyCode, flags: CGEventFlags, holdMs: Int = 12) async {
        // Use .privateState so residual physical modifier keys (e.g. Right Option) never corrupt Cmd+V into Opt+Cmd+V
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            return
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
        keyUp.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
        keyDown.post(tap: .cgSessionEventTap)
        try? await Task.sleep(for: .milliseconds(holdMs))
        keyUp.post(tap: .cgSessionEventTap)
    }

    private func capturePasteboard(_ pasteboard: NSPasteboard) -> PasteboardSnapshot {
        var captured: [[NSPasteboard.PasteboardType: Data]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            if !dict.isEmpty {
                captured.append(dict)
            }
        }
        return PasteboardSnapshot(items: captured)
    }

    private func restorePasteboard(_ snapshot: PasteboardSnapshot, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !snapshot.items.isEmpty else { return }
        let items: [NSPasteboardItem] = snapshot.items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }
}
