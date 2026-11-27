import AppKit
import Foundation

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let coordinator: FlowCoordinator
    private let onOpenMainWindow: () -> Void
    private let menu = NSMenu()

    init(coordinator: FlowCoordinator, onOpenMainWindow: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onOpenMainWindow = onOpenMainWindow
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        menu.delegate = self
        statusItem.menu = menu
        updateIcon(for: coordinator.phase)
    }

    func updateIcon(for phase: DictationPhase) {
        guard let button = statusItem.button else { return }
        let symbolName: String
        switch phase {
        case .listening:
            symbolName = "waveform.circle.fill"
        case .transcribing, .polishing:
            symbolName = "ellipsis.circle"
        default:
            symbolName = "waveform"
        }
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Voxly")
        image?.isTemplate = true
        button.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let statusTitle: String
        switch coordinator.phase {
        case .idle:
            statusTitle = "Ready • \(coordinator.settings.hotkeyPreset.shortBadge)"
        case .listening(let handsFree):
            statusTitle = handsFree ? "Listening (Hands-Free)…" : "Listening…"
        case .transcribing:
            statusTitle = "Transcribing…"
        case .polishing:
            statusTitle = "Polishing text…"
        case .notice(let message, _):
            statusTitle = message
        }

        let statusMenuItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        menu.addItem(.separator())

        let toggleTitle = coordinator.phase.isActive ? "Stop Dictation" : "Start Hands-Free Dictation"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleDictation), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let liveItem = NSMenuItem(
            title: "Live Type While Speaking",
            action: #selector(toggleLiveStreaming),
            keyEquivalent: ""
        )
        liveItem.target = self
        liveItem.state = coordinator.settings.liveStreamInsertion ? .on : .off
        menu.addItem(liveItem)

        // Backend submenu
        let backendMenu = NSMenu()
        for backend in TranscriptionBackend.allCases {
            let item = NSMenuItem(title: backend.displayName, action: #selector(selectBackend(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = backend.rawValue
            item.state = (coordinator.settings.backend == backend) ? .on : .off
            backendMenu.addItem(item)
        }
        let backendRoot = NSMenuItem(title: "Engine", action: nil, keyEquivalent: "")
        backendRoot.submenu = backendMenu
        menu.addItem(backendRoot)

        // Hotkey submenu
        let hotkeyMenu = NSMenu()
        for preset in HotkeyPreset.allCases {
            let item = NSMenuItem(title: preset.displayName, action: #selector(selectHotkey(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.rawValue
            item.state = (coordinator.settings.hotkeyPreset == preset) ? .on : .off
            hotkeyMenu.addItem(item)
        }
        let hotkeyRoot = NSMenuItem(title: "Hotkey", action: nil, keyEquivalent: "")
        hotkeyRoot.submenu = hotkeyMenu
        menu.addItem(hotkeyRoot)

        // Recent transcripts
        if !coordinator.settings.history.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "Recent (Click to Copy)", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for record in coordinator.settings.history.prefix(3) {
                let preview = record.finalText.count > 44
                    ? String(record.finalText.prefix(44)) + "…"
                    : record.finalText
                let item = NSMenuItem(title: preview, action: #selector(copyHistoryItem(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = record.finalText
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open Voxly…", action: #selector(openMainWindow), keyEquivalent: ",")
        openItem.target = self
        menu.addItem(openItem)

        let quitItem = NSMenuItem(title: "Quit Voxly", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func toggleDictation() {
        SoundEffectManager.shared.play(.buttonTap)
        coordinator.toggleManualRecording()
    }

    @objc private func toggleLiveStreaming() {
        SoundEffectManager.shared.play(.toggleChanged)
        coordinator.settings.liveStreamInsertion.toggle()
    }

    @objc private func selectBackend(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let backend = TranscriptionBackend(rawValue: raw) else { return }
        SoundEffectManager.shared.play(.optionPicked)
        coordinator.settings.backend = backend
    }

    @objc private func selectHotkey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = HotkeyPreset(rawValue: raw) else { return }
        SoundEffectManager.shared.play(.optionPicked)
        coordinator.settings.hotkeyPreset = preset
        coordinator.restartHotkeyListener()
    }

    @objc private func copyHistoryItem(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        SoundEffectManager.shared.play(.copyItem)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func openMainWindow() {
        SoundEffectManager.shared.play(.windowOpen)
        onOpenMainWindow()
    }

    @objc private func quitApp() {
        SoundEffectManager.shared.play(.windowClose)
        NSApplication.shared.terminate(nil)
    }
}
