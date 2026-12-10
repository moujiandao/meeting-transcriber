import AppKit
import SwiftUI
import TranscriptPipeline
import TranscriptionEngine

struct RecordView: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        VStack(spacing: 22) {
            Spacer()

            VStack(spacing: 8) {
                Text(headerTitle)
                    .font(.title2.weight(.semibold))
                Text(elapsedText)
                    .font(.system(size: 38, weight: .medium, design: .monospaced))
                    .foregroundStyle(coordinator.phase.isRecording ? Color.red : Color.primary)
            }

            TextField("Meeting title (optional)", text: $coordinator.meetingTitle)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 360)
                .disabled(coordinator.phase.isBusy)

            primaryActionButton

            if !hasAnyDownloadedModel && !coordinator.phase.isBusy {
                noModelNotice
            }

            if coordinator.phase.isRecording {
                liveMetersSection
            }

            statusBanner

            Spacer()

            footerSummary
        }
        .padding(24)
        .onAppear {
            coordinator.modelManager.refreshStatuses()
        }
    }

    private var hasAnyDownloadedModel: Bool {
        ModelCatalog.allModels.contains { coordinator.modelManager.isDownloaded($0.id) }
    }

    private var noModelNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Color.accentColor)
            Text("No transcription model downloaded yet. Go to Settings > Models to download a model before recording.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Settings > Models") {
                coordinator.openModelsSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: 460)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
    }

    private var headerTitle: String {
        switch coordinator.phase {
        case .idle:
            return "Ready to Record"
        case .recording:
            return "Recording in Background"
        case .transcribing(let status):
            return status
        case .completed:
            return "Transcript Saved"
        case .failed:
            return "Action Needed"
        }
    }

    private var elapsedText: String {
        if coordinator.phase.isRecording {
            return MarkdownFormatter.formatTimestamp(coordinator.telemetry.elapsedSeconds)
        }
        return "00:00:00"
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        switch coordinator.phase {
        case .recording:
            Button(action: { coordinator.stopRecording() }) {
                Label("Stop Recording", systemImage: "stop.fill")
                    .font(.headline)
                    .frame(width: 210, height: 36)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)

        case .transcribing:
            ProgressView()
                .controlSize(.large)
                .frame(height: 36)

        case .idle, .completed, .failed:
            Button(action: { coordinator.startRecording() }) {
                Label("Start Recording", systemImage: "record.circle")
                    .font(.headline)
                    .frame(width: 210, height: 36)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var liveMetersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            LevelMeterRow(
                label: "Input (Me)",
                peak: coordinator.telemetry.micPeak,
                isSilent: coordinator.telemetry.micSilent,
                subtitle: coordinator.telemetry.activeInputDeviceName
            )
            if coordinator.telemetry.systemAudioEnabled {
                LevelMeterRow(
                    label: "Output (Them)",
                    peak: coordinator.telemetry.systemPeak,
                    isSilent: coordinator.telemetry.systemSilent,
                    subtitle: coordinator.telemetry.systemSilent
                        ? "Silent - check System Audio Recording permission in System Settings"
                        : "Global System Audio Tap"
                )
                if coordinator.telemetry.systemSilent {
                    HStack {
                        Spacer()
                        Button("Restart System Audio") {
                            coordinator.restartSystemAudio()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .frame(maxWidth: 420)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    @ViewBuilder
    private var statusBanner: some View {
        switch coordinator.phase {
        case .completed(let savedURL):
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Saved \(savedURL.lastPathComponent)")
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("View in History") {
                    coordinator.selectedTab = .history
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Reveal") {
                    NSWorkspace.shared.activateFileViewerSelecting([savedURL])
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.1)))

        case .failed(let message):
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.primary)
                if message.contains("Settings") {
                    Button("Settings > Models") {
                        coordinator.openModelsSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))

        default:
            EmptyView()
        }
    }

    private var footerSummary: some View {
        let inName = ModelCatalog.descriptor(for: coordinator.settingsStore.settings.inputModel).name
        let outName = coordinator.settingsStore.settings.captureSystemAudio
            ? ModelCatalog.descriptor(for: coordinator.settingsStore.settings.outputModel).name
            : "Off"
        return HStack(spacing: 16) {
            Text("Input: \(inName)")
            Text("Output: \(outName)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

private struct LevelMeterRow: View {
    let label: String
    let peak: Float
    let isSilent: Bool
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(label)
                    .font(.caption.weight(.medium))
                    .frame(width: 96, alignment: .leading)
                GeometryReader { geo in
                    let normalized = min(max(Double(peak) * 3.0, 0), 1)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.1))
                        Capsule()
                            .fill(isSilent ? Color.orange : Color.accentColor)
                            .frame(width: geo.size.width * normalized)
                    }
                }
                .frame(height: 8)
                Image(systemName: isSilent ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isSilent ? .orange : .green)
                    .font(.caption)
            }
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(isSilent ? Color.orange : Color.secondary)
                .padding(.leading, 106)
        }
    }
}
