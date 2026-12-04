import AppKit
import SwiftUI

@main
struct KnockSenseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(state)
        } label: {
            menuBarIcon
        }
        .menuBarExtraStyle(.window)
    }

    /// Laptop Guard keeps its shield so an armed Mac is obvious; otherwise the KnockSense mark.
    @ViewBuilder private var menuBarIcon: some View {
        if state.guardian.isAlarming {
            Image(systemName: "exclamationmark.shield.fill")
        } else if state.guardian.isActive {
            Image(systemName: "lock.shield.fill")
        } else {
            Image(nsImage: KnockMark.menuBarImage(
                state.flash ? .knocked : (state.listening && state.config.enabled ? .normal : .paused)))
        }
    }
}

/// Menu-bar apps have no Dock icon, and the icon can be hidden behind the MacBook notch. So when the
/// user opens KnockSense again from Finder / Launchpad / Spotlight while it's running, show the window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard AppState.isSnapshotMode else { return }
        let arguments = CommandLine.arguments
        let folder = arguments.firstIndex(of: "--ui-snapshots").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
            ?? NSTemporaryDirectory() + "knocksense-ui"
        // AppState is created when SwiftUI first builds the menu bar item; give it a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if let state = AppState.current {
                UISnapshotter.run(state: state, folder: URL(fileURLWithPath: folder))
            } else {
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let state = AppState.current {
            SettingsWindowController.shared.show(state: state)
        }
        return true
    }
}

/// Hosts the SwiftUI settings view in a regular window (menu-bar apps have no main window).
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(state: AppState) {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView().environmentObject(state))
            let window = NSWindow(contentViewController: host)
            window.title = "KnockSense"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.setContentSize(NSSize(width: 900, height: 640))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
