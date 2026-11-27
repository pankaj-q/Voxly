import AppKit
import SwiftUI

@MainActor
final class FloatingHUDController {
    private var panel: NonActivatingHUDPanel?
    private var hostingView: NSHostingView<FloatingHUDView>?
    private let coordinator: FlowCoordinator

    init(coordinator: FlowCoordinator) {
        self.coordinator = coordinator
        coordinator.onPhaseChanged = { [weak self] phase in
            self?.updateVisibility(for: phase)
        }
    }

    private func ensurePanel() -> NonActivatingHUDPanel {
        if let panel {
            return panel
        }

        let created = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        created.isFloatingPanel = true
        created.level = .statusBar
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        created.backgroundColor = .clear
        created.isOpaque = false
        created.hasShadow = false
        created.hidesOnDeactivate = false
        created.isMovableByWindowBackground = false

        let view = FloatingHUDView(coordinator: coordinator)
        let hosting = NSHostingView(rootView: view)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        created.contentView = hosting

        self.panel = created
        self.hostingView = hosting
        return created
    }

    private func updateVisibility(for phase: DictationPhase) {
        switch phase {
        case .idle:
            panel?.orderOut(nil)
        default:
            let hudPanel = ensurePanel()
            hostingView?.rootView = FloatingHUDView(coordinator: coordinator)
            layoutAndPosition(hudPanel)
            hudPanel.orderFrontRegardless()
        }
    }

    private func layoutAndPosition(_ hudPanel: NSPanel) {
        hostingView?.layoutSubtreeIfNeeded()
        let fittingSize = hostingView?.fittingSize ?? NSSize(width: 240, height: 54)
        let width = max(160, fittingSize.width)
        let height = max(44, fittingSize.height)

        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: {
            NSMouseInRect(mouseLocation, $0.frame, false)
        }) ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen = targetScreen else { return }
        let visible = screen.visibleFrame
        let x = visible.midX - (width / 2.0)
        let y = visible.minY + 26.0

        hudPanel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }
}

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
