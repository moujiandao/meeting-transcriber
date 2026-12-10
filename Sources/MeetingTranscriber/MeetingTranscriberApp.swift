import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = AppCoordinator()
    private var statusBarController: StatusBarController?
    private var hotkeyManager: GlobalHotkeyManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let controller = StatusBarController(coordinator: coordinator) {
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: { $0.title == "Meeting Transcriber" }) ?? NSApp.windows.first {
                window.makeKeyAndOrderFront(nil)
            }
        }
        coordinator.onStateChange = { [weak controller] in
            controller?.update()
        }
        statusBarController = controller

        let hk = GlobalHotkeyManager { [weak self] in
            // Toggle silently in the background without activating or restoring any window.
            self?.coordinator.toggleRecording()
        }
        hk.apply(
            enabled: coordinator.settingsStore.settings.startStopHotkeyEnabled,
            shortcut: coordinator.settingsStore.settings.startStopHotkey
        )
        coordinator.settingsStore.onSettingsChanged = { [weak hk] newSettings in
            hk?.apply(
                enabled: newSettings.startStopHotkeyEnabled,
                shortcut: newSettings.startStopHotkey
            )
        }
        hotkeyManager = hk
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep background recording and menu bar item alive if the window is closed.
        false
    }
}

@main
struct MeetingTranscriberApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Meeting Transcriber", id: "main") {
            MainContentView(coordinator: appDelegate.coordinator)
                .frame(minWidth: 680, minHeight: 540)
        }
        .defaultSize(width: 740, height: 600)
    }
}

private struct MainContentView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        TabView(selection: $coordinator.selectedTab) {
            RecordView(coordinator: coordinator)
                .tabItem {
                    Label("Record", systemImage: "mic.circle")
                }
                .tag(AppTab.record)

            HistoryView(coordinator: coordinator)
                .tabItem {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .tag(AppTab.history)

            SettingsView(
                settingsStore: coordinator.settingsStore,
                modelManager: coordinator.modelManager,
                selectedSection: $coordinator.selectedSettingsSection
            )
            .tabItem {
                Label("Settings", systemImage: "gearshape")
            }
            .tag(AppTab.settings)
        }
    }
}
