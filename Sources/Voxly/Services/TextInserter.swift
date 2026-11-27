import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

@MainActor
final class TextInserter {
    struct InsertionOutcome {
        let pasted: Bool
        let targetAppName: String
    }

    private struct PasteboardSnapshot {
        let items: [[NSPasteboard.PasteboardType: Data]]
    }

    func frontmostAppName() -> String {
        NSWorkspace.shared.frontmostApplication?.localizedName ?? "Active App"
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
                // Wait long enough for heavy Electron/browser apps (ChatGPT, Claude, VS Code) to finish pasting
                try? await Task.sleep(for: .milliseconds(800))
                if pasteboard.changeCount == writtenChangeCount {
                    self.restorePasteboard(snapshot, to: pasteboard)
                }
            }
        }

        return InsertionOutcome(pasted: true, targetAppName: appName)
    }

    private func sendKeyPress(virtualKey: CGKeyCode, flags: CGEventFlags) async {
        // Use .privateState so residual physical modifier keys (e.g. Right Option) never corrupt Cmd+V into Opt+Cmd+V
        guard let source = CGEventSource(stateID: .privateState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: false) else {
            return
        }
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(12))
        keyUp.post(tap: .cghidEventTap)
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
