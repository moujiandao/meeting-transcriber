import AppKit
import AudioCapture
import SwiftUI
import TranscriptPipeline
import TranscriptionEngine

struct SettingsView: View {
    @Bindable var settingsStore: SettingsStore
    @Bindable var modelManager: ModelManager
    @Binding var selectedSection: SettingsSection

    @State private var inputDevices: [AudioInputDevice] = []
    @State private var runningAudioApps: [RunningAudioApp] = []
    @State private var isExcludedAppsExpanded: Bool = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detailPane
        }
        .onAppear {
            refreshAudioLists()
            modelManager.refreshStatuses()
        }
    }

    // MARK: - Left Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(SettingsSection.allCases) { section in
                let isSelected = selectedSection == section
                Button {
                    selectedSection = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.systemImage)
                            .frame(width: 18)
                        Text(section.rawValue)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
                    )
                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(12)
        .frame(width: 170)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch selectedSection {
                case .audio:
                    audioSection
                case .models:
                    modelsSection
                case .storage:
                    storageSection
                case .hotkeys:
                    hotkeysSection
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Audio Section

    private var audioSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Audio Input & Output")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    refreshAudioLists()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Input Microphone (Me)")
                                .frame(width: 160, alignment: .leading)
                            Picker("", selection: $settingsStore.settings.inputDeviceUID) {
                                Text("System Default (Auto, avoids Bluetooth HFP)").tag(Optional<String>.none)
                                ForEach(inputDevices) { device in
                                    let suffix = device.isBluetooth
                                        ? " (Bluetooth - lowers headphone audio)"
                                        : (device.isDefault ? " (Default)" : "")
                                    Text("\(device.name)\(suffix)")
                                        .tag(Optional(device.uid))
                                }
                            }
                            .labelsHidden()
                        }
                        Text("Using System Default automatically prefers your built-in/wired mic when AirPods or Bluetooth headphones are active so playback audio is never altered.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 168)
                    }

                    Divider()

                    Toggle("Capture System Output Audio (Them)", isOn: $settingsStore.settings.captureSystemAudio)

                    if settingsStore.settings.captureSystemAudio {
                        VStack(alignment: .leading, spacing: 8) {
                            let allExcluded = Set(settingsStore.settings.excludedAppBundleIDs)
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    isExcludedAppsExpanded.toggle()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isExcludedAppsExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .frame(width: 12)
                                    Text("Exclude specific apps from system audio capture")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if !allExcluded.isEmpty {
                                        Text("(\(allExcluded.count) excluded)")
                                            .font(.caption)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    Spacer()
                                    Text(isExcludedAppsExpanded ? "Hide" : "Show (\(runningAudioApps.count))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if isExcludedAppsExpanded {
                                if runningAudioApps.isEmpty && allExcluded.isEmpty {
                                    Text("No active audio apps detected right now.")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .padding(.leading, 18)
                                } else {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(runningAudioApps) { app in
                                            Toggle(isOn: Binding(
                                                get: { allExcluded.contains(app.bundleID) },
                                                set: { _ in settingsStore.toggleExcludedApp(bundleID: app.bundleID) }
                                            )) {
                                                HStack(spacing: 6) {
                                                    Text(app.name)
                                                    Text("(\(app.bundleID))")
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            .toggleStyle(.checkbox)
                                        }
                                    }
                                    .padding(.leading, 18)
                                }
                            }
                        }
                        .padding(.leading, 4)
                    }
                }
                .padding(8)
            }
        }
    }

    // MARK: - Models Section

    private var modelsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Transcription Models (CoreML)")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    modelManager.refreshStatuses()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            GroupBox {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Input Model (Me)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Input Model", selection: $settingsStore.settings.inputModel) {
                            ForEach(ModelCatalog.allModels) { model in
                                Text(model.name).tag(model.id)
                            }
                        }
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Output Model (Them)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Output Model", selection: $settingsStore.settings.outputModel) {
                            ForEach(ModelCatalog.allModels) { model in
                                Text(model.name).tag(model.id)
                            }
                        }
                        .labelsHidden()
                    }
                }
                .padding(8)
            }

            VStack(spacing: 10) {
                ForEach(ModelCatalog.allModels) { descriptor in
                    ModelCardRow(
                        descriptor: descriptor,
                        state: modelManager.state(for: descriptor.id),
                        isInputActive: settingsStore.settings.inputModel == descriptor.id,
                        isOutputActive: settingsStore.settings.outputModel == descriptor.id,
                        onDownload: { modelManager.download(descriptor.id) },
                        onCancel: { modelManager.cancelDownload(descriptor.id) },
                        onDelete: { modelManager.delete(descriptor.id) }
                    )
                }
            }
        }
    }

    // MARK: - Storage & Naming Section

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Storage & Filename Convention")
                .font(.title3.weight(.semibold))

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Save Folder")
                            .frame(width: 120, alignment: .leading)
                        Text(settingsStore.saveDirectoryURL.path)
                            .font(.callout)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Choose...") {
                            pickSaveFolder()
                        }
                        Button("Reveal") {
                            try? FileManager.default.createDirectory(
                                at: settingsStore.saveDirectoryURL,
                                withIntermediateDirectories: true
                            )
                            NSWorkspace.shared.activateFileViewerSelecting([settingsStore.saveDirectoryURL])
                        }
                    }

                    Divider()

                    HStack {
                        Text("Filename Template")
                            .frame(width: 120, alignment: .leading)
                        TextField(FilenameTemplate.defaultTemplate, text: $settingsStore.settings.filenameTemplate)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack {
                        Text("Preview")
                            .frame(width: 120, alignment: .leading)
                        let preview = FilenameTemplate.render(
                            template: settingsStore.settings.filenameTemplate,
                            sequence: settingsStore.settings.nextSequenceNumber,
                            date: Date(),
                            title: "Weekly Sync"
                        )
                        Text(preview)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Spacer()
                    }

                    Text("Available tokens: {seq}, {YYYY-MM-DD}, {HHmm}, {title}")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 128)

                    Divider()

                    HStack(spacing: 16) {
                        HStack {
                            Text("Input Label")
                                .frame(width: 75, alignment: .leading)
                            TextField("Me", text: $settingsStore.settings.inputSpeakerLabel)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 95)
                        }
                        HStack {
                            Text("Output Label")
                                .frame(width: 80, alignment: .leading)
                            TextField("Them", text: $settingsStore.settings.outputSpeakerLabel)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 95)
                        }
                        Spacer()
                    }

                    Stepper("Next sequence number: #\(settingsStore.settings.nextSequenceNumber)", value: $settingsStore.settings.nextSequenceNumber, in: 1...999_999)
                }
                .padding(8)
            }
        }
    }

    // MARK: - Hotkeys Section

    private var hotkeysSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Hotkeys")
                .font(.title3.weight(.semibold))

            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Enable global Start / Stop shortcut", isOn: $settingsStore.settings.startStopHotkeyEnabled)

                    Divider()

                    HStack(spacing: 12) {
                        Text("Start / Stop Recording")
                            .frame(width: 150, alignment: .leading)

                        ShortcutRecorderButton(shortcut: $settingsStore.settings.startStopHotkey)
                            .disabled(!settingsStore.settings.startStopHotkeyEnabled)

                        Spacer()

                        Button("Reset Default") {
                            settingsStore.settings.startStopHotkey = .defaultStartStop
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!settingsStore.settings.startStopHotkeyEnabled)
                    }

                    Text("Pressing this shortcut starts or stops recording silently in the background without opening or unminimizing the app window. Watch for 财 in the menu bar to confirm recording is active.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(8)
            }
        }
    }

    private func refreshAudioLists() {
        inputDevices = AudioDeviceEnumerator.inputDevices()
        runningAudioApps = AudioDeviceEnumerator.runningAudioApps()
    }

    private func pickSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settingsStore.saveDirectoryURL
        if panel.runModal() == .OK, let url = panel.url {
            settingsStore.settings.saveDirectoryPath = url.path
        }
    }
}

private struct ModelCardRow: View {
    let descriptor: ASRModelDescriptor
    let state: ModelInstallState
    let isInputActive: Bool
    let isOutputActive: Bool
    let onDownload: () -> Void
    let onCancel: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(descriptor.name)
                            .font(.headline)
                        if isInputActive {
                            BadgePill(text: "Input", color: .accentColor)
                        }
                        if isOutputActive {
                            BadgePill(text: "Output", color: .green)
                        }
                    }
                    Text(descriptor.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    ScoreBar(label: "accuracy", value: descriptor.accuracyScore)
                    ScoreBar(label: "speed", value: descriptor.speedScore)
                }
            }

            HStack(spacing: 12) {
                Label(descriptor.languagesLabel, systemImage: "globe")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if descriptor.supportsStreaming {
                    Label("Streaming", systemImage: "waveform")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if descriptor.supportsTranslation {
                    Label("Translate", systemImage: "character.book.closed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                actionControls
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    (isInputActive || isOutputActive) ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1),
                    lineWidth: 1
                )
        )
    }

    @ViewBuilder
    private var actionControls: some View {
        switch state {
        case .notDownloaded:
            HStack(spacing: 8) {
                Text("\(descriptor.approximateSizeMB) MB")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Download", action: onDownload)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }

        case .downloading(let progress, let phase):
            HStack(spacing: 8) {
                ProgressView(value: progress)
                    .frame(width: 90)
                Text("\(Int(progress * 100))% \(phase)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

        case .downloaded(let sizeBytes):
            HStack(spacing: 10) {
                Text(ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(role: .destructive, action: onDelete) {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .failed(let message):
            HStack(spacing: 8) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(1)
                Button("Retry", action: onDownload)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }
}

private struct BadgePill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.16))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

private struct ScoreBar: View {
    let label: String
    let value: Double

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.1))
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: geo.size.width * min(max(value, 0), 1))
                }
            }
            .frame(width: 56, height: 5)
        }
    }
}

private struct ShortcutRecorderButton: View {
    @Binding var shortcut: HotkeyShortcut
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopCapturing()
            } else {
                startCapturing()
            }
        } label: {
            Text(isRecording ? "Press shortcut (Esc to cancel)..." : shortcut.displayString)
                .font(.body.monospaced())
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .frame(minWidth: 110)
        }
        .buttonStyle(.bordered)
        .tint(isRecording ? .accentColor : nil)
        .onDisappear {
            stopCapturing()
        }
    }

    private func startCapturing() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Escape cancels recording
                stopCapturing()
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var carbonMods: UInt32 = 0
            if flags.contains(.command) { carbonMods |= HotkeyShortcut.cmdKeyMask }
            if flags.contains(.shift) { carbonMods |= HotkeyShortcut.shiftKeyMask }
            if flags.contains(.option) { carbonMods |= HotkeyShortcut.optionKeyMask }
            if flags.contains(.control) { carbonMods |= HotkeyShortcut.controlKeyMask }

            // Require at least one modifier key so normal typing cannot be hijacked.
            guard carbonMods != 0 else { return nil }
            shortcut = HotkeyShortcut(keyCode: UInt32(event.keyCode), carbonModifiers: carbonMods)
            stopCapturing()
            return nil
        }
    }

    private func stopCapturing() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}
