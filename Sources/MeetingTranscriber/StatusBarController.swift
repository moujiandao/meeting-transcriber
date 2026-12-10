import AppKit
import TranscriptPipeline

@MainActor
final class StatusBarController {
    private let statusItem: NSStatusItem
    private weak var coordinator: AppCoordinator?
    private let onShowWindow: () -> Void

    init(coordinator: AppCoordinator, onShowWindow: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onShowWindow = onShowWindow
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        update()
    }

    func update() {
        guard let coordinator, let button = statusItem.button else { return }

        if coordinator.phase.isRecording {
            button.image = nil
            button.title = "财"
            button.toolTip = "Meeting Transcriber - Recording (\(MarkdownFormatter.formatTimestamp(coordinator.telemetry.elapsedSeconds)))"
        } else {
            button.title = ""
            button.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Meeting Transcriber")
            button.toolTip = "Meeting Transcriber"
        }

        let menu = NSMenu()
        let statusTitle: String
        switch coordinator.phase {
        case .idle:
            statusTitle = "Idle"
        case .recording:
            statusTitle = "Recording - \(MarkdownFormatter.formatTimestamp(coordinator.telemetry.elapsedSeconds))"
        case .transcribing(let status):
            statusTitle = status
        case .completed(let url):
            statusTitle = "Saved \(url.lastPathComponent)"
        case .failed:
            statusTitle = "Error (see window)"
        }

        let statusItemRow = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusItemRow.isEnabled = false
        menu.addItem(statusItemRow)
        menu.addItem(.separator())

        if coordinator.phase.isRecording {
            let stopItem = NSMenuItem(title: "Stop Recording", action: #selector(toggleRecord), keyEquivalent: "")
            stopItem.target = self
            menu.addItem(stopItem)
        } else if !coordinator.phase.isBusy {
            let startItem = NSMenuItem(title: "Start Recording", action: #selector(toggleRecord), keyEquivalent: "")
            startItem.target = self
            menu.addItem(startItem)
        }

        let showItem = NSMenuItem(title: "Show Meeting Transcriber", action: #selector(showMainWindow), keyEquivalent: "")
        showItem.target = self
        menu.addItem(showItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    @objc private func toggleRecord() {
        guard let coordinator else { return }
        if coordinator.phase.isRecording {
            coordinator.stopRecording()
        } else if !coordinator.phase.isBusy {
            coordinator.startRecording()
        }
    }

    @objc private func showMainWindow() {
        onShowWindow()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}
