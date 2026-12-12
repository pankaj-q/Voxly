import AppKit
import SwiftUI

public enum VoxlyRunner {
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
        Analytics.setup(enabled: coordinator.settings.telemetryEnabled)
        Analytics.captureAppLaunch(version: AppVersion.current, buildNumber: AppVersion.buildNumber)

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

        // Only open dashboard automatically on very first launch; otherwise stay silent in the menu bar
        if !coordinator.settings.hasCompletedOnboarding {
            coordinator.settings.hasCompletedOnboarding = true
            coordinator.setLaunchAtLogin(true)
            showMainWindow()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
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
            window.title = "Voxly"
            window.setContentSize(NSSize(width: 840, height: 580))
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.center()
            window.isReleasedWhenClosed = false
            window.delegate = self
            mainWindow = window
        }

        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        SoundEffectManager.shared.play(.windowOpen)
    }

    func windowWillClose(_ notification: Notification) {
        SoundEffectManager.shared.play(.windowClose)
        // Return to clean menu-bar accessory mode when dashboard closes
        DispatchQueue.main.async {
            if self.mainWindow?.isVisible == false {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
