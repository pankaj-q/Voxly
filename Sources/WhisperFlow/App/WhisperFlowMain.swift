import AppKit
import SwiftUI

public enum WhisperFlowRunner {
    @MainActor
    public static func run() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let coordinator = FlowCoordinator.shared
    private var hudController: FloatingHUDController?
    private var menuBarController: MenuBarController?
    private var mainWindow: NSWindow?
    private let mainWindowViewModel = MainWindowViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        hudController = FloatingHUDController(coordinator: coordinator)
        menuBarController = MenuBarController(coordinator: coordinator) { [weak self] in
            self?.showMainWindow()
        }

        let previousPhaseHook = coordinator.onPhaseChanged
        coordinator.onPhaseChanged = { [weak self] phase in
            previousPhaseHook?(phase)
            self?.menuBarController?.updateIcon(for: phase)
        }

        coordinator.startup()

        // Show dashboard on first launch or if permissions aren't complete yet
        let perms = coordinator.permissions.status
        if !coordinator.settings.hasCompletedOnboarding || !perms.microphone || !perms.accessibility {
            coordinator.settings.hasCompletedOnboarding = true
            showMainWindow()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)

        if mainWindow == nil {
            let rootView = MainWindowView(coordinator: coordinator, viewModel: mainWindowViewModel)
            let hosting = NSHostingController(rootView: rootView)
            let window = NSWindow(contentViewController: hosting)
            window.title = "WhisperFlow"
            window.setContentSize(NSSize(width: 840, height: 580))
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.center()
            window.isReleasedWhenClosed = false
            window.delegate = self
            mainWindow = window
        }

        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Return to clean menu-bar accessory mode when dashboard closes
        DispatchQueue.main.async {
            if self.mainWindow?.isVisible == false {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
