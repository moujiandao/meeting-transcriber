import AudioCapture
import Foundation
import Observation
import TranscriptPipeline
import TranscriptionEngine

public enum AppTab: String, CaseIterable, Hashable {
    case record = "Record"
    case history = "History"
    case settings = "Settings"
}

public enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case audio = "Audio"
    case models = "Models"
    case storage = "Storage"
    case hotkeys = "Hotkeys"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .audio: return "mic"
        case .models: return "cpu"
        case .storage: return "folder"
        case .hotkeys: return "command"
        }
    }
}

public enum RecordingPhase: Equatable {
    case idle
    case recording
    case transcribing(status: String)
    case completed(savedURL: URL)
    case failed(message: String)

    public var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .recording, .transcribing:
            return true
        case .idle, .completed, .failed:
            return false
        }
    }
}

@MainActor
@Observable
public final class AppCoordinator {
    public let settingsStore: SettingsStore
    public let modelManager: ModelManager
    public let historyStore: HistoryStore
    private let recorder: DualTrackRecorder
    private let transcriber: DualTrackTranscriber

    public var selectedTab: AppTab = .record
    public var selectedSettingsSection: SettingsSection = .audio
    public var meetingTitle: String = ""
    public var phase: RecordingPhase = .idle
    public var telemetry: CaptureTelemetry = CaptureTelemetry(
        elapsedSeconds: 0,
        micPeak: 0,
        systemPeak: 0,
        micSilent: false,
        systemSilent: false,
        activeInputDeviceName: "System Default",
        systemAudioEnabled: true
    )
    public var historyEntries: [HistoryEntry] = []
    public var historyFolders: [String] = []

    private var activeRecordingDir: URL?
    private var activeRecordingTitle: String = "Meeting"
    public var onStateChange: (() -> Void)?

    public init(
        settingsStore: SettingsStore = SettingsStore(),
        modelManager: ModelManager = ModelManager(),
        historyStore: HistoryStore = HistoryStore(
            fileURL: AppSettings.defaultAppSupportDirectory().appendingPathComponent("history.json")
        ),
        recorder: DualTrackRecorder = DualTrackRecorder(),
        transcriber: DualTrackTranscriber = DualTrackTranscriber()
    ) {
        self.settingsStore = settingsStore
        self.modelManager = modelManager
        self.historyStore = historyStore
        self.recorder = recorder
        self.transcriber = transcriber
        self.historyEntries = historyStore.load()
        self.historyFolders = historyStore.loadFolders()

        self.recorder.onTelemetry = { [weak self] snap in
            Task { @MainActor [weak self] in
                guard let self, self.phase.isRecording else { return }
                self.telemetry = snap
                self.onStateChange?()
            }
        }
    }

    public func openModelsSettings() {
        selectedSettingsSection = .models
        selectedTab = .settings
    }

    public func reloadHistory() {
        historyEntries = historyStore.load()
        historyFolders = historyStore.loadFolders()
    }

    public func renameHistoryEntry(_ entry: HistoryEntry, newTitle: String) {
        _ = try? historyStore.rename(id: entry.id, newTitle: newTitle)
        reloadHistory()
    }

    public func createHistoryFolder(_ name: String) {
        try? historyStore.createFolder(name)
        reloadHistory()
    }

    public func deleteHistoryFolder(_ name: String) {
        try? historyStore.deleteFolder(name)
        reloadHistory()
    }

    public func moveHistoryEntry(_ entry: HistoryEntry, toFolder folder: String?) {
        try? historyStore.move(id: entry.id, toFolder: folder)
        reloadHistory()
    }

    public func deleteHistoryEntry(_ entry: HistoryEntry, deleteFile: Bool) {
        try? historyStore.delete(id: entry.id)
        if deleteFile {
            try? FileManager.default.removeItem(atPath: entry.filePath)
        }
        reloadHistory()
    }

    public func startRecording() {
        guard !phase.isBusy else { return }

        modelManager.refreshStatuses()
        let inputModel = settingsStore.settings.inputModel
        let outputModel = settingsStore.settings.outputModel
        let captureSystem = settingsStore.settings.captureSystemAudio

        guard modelManager.isDownloaded(inputModel) else {
            let name = ModelCatalog.descriptor(for: inputModel).name
            phase = .failed(message: "Input model \"\(name)\" is not downloaded. Download it in Settings first.")
            onStateChange?()
            return
        }
        if captureSystem && !modelManager.isDownloaded(outputModel) {
            let name = ModelCatalog.descriptor(for: outputModel).name
            phase = .failed(message: "Output model \"\(name)\" is not downloaded. Download it in Settings first.")
            onStateChange?()
            return
        }

        let recDir = AppSettings.defaultAppSupportDirectory()
            .appendingPathComponent("recordings", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)

        do {
            try recorder.start(
                outputDirectory: recDir,
                inputDeviceUID: settingsStore.settings.inputDeviceUID,
                captureSystemAudio: captureSystem,
                excludedBundleIDs: Set(settingsStore.settings.excludedAppBundleIDs)
            )
            let trimmedTitle = meetingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            activeRecordingTitle = trimmedTitle.isEmpty ? "Meeting" : trimmedTitle
            activeRecordingDir = recDir
            telemetry = CaptureTelemetry(
                elapsedSeconds: 0,
                micPeak: 0,
                systemPeak: 0,
                micSilent: false,
                systemSilent: false,
                activeInputDeviceName: "Starting...",
                systemAudioEnabled: captureSystem
            )
            phase = .recording
            onStateChange?()
        } catch {
            try? FileManager.default.removeItem(at: recDir)
            phase = .failed(message: "Could not start recording: \(error.localizedDescription)")
            onStateChange?()
        }
    }

    public func stopRecording() {
        guard phase.isRecording else { return }
        let recDir = activeRecordingDir
        let title = activeRecordingTitle
        let inputModel = settingsStore.settings.inputModel
        let outputModel = settingsStore.settings.outputModel
        let saveDir = settingsStore.saveDirectoryURL
        let template = settingsStore.settings.filenameTemplate
        let inputLabel = settingsStore.settings.inputSpeakerLabel
        let outputLabel = settingsStore.settings.outputSpeakerLabel

        phase = .transcribing(status: "Finalizing audio...")
        onStateChange?()

        guard let result = recorder.stop() else {
            phase = .failed(message: "Recording did not produce audio files.")
            onStateChange?()
            return
        }

        Task { [weak self] in
            guard let self else { return }
            do {
                let (inputSegs, outputSegs) = try await transcriber.transcribe(
                    micWAVURL: result.micWAVURL,
                    systemWAVURL: result.systemWAVURL,
                    inputModel: inputModel,
                    outputModel: outputModel
                ) { stage in
                    Task { @MainActor [weak self] in
                        guard let self, case .transcribing = self.phase else { return }
                        switch stage {
                        case .loadingModel(let name):
                            self.phase = .transcribing(status: "Loading \(name)...")
                        case .transcribingInput:
                            self.phase = .transcribing(status: "Transcribing Input (Me)...")
                        case .transcribingOutput:
                            self.phase = .transcribing(status: "Transcribing Output (Them)...")
                        case .finalizing:
                            self.phase = .transcribing(status: "Formatting & saving Markdown...")
                        }
                        self.onStateChange?()
                    }
                }

                let metadata = TranscriptMetadata(
                    title: title,
                    date: Date(),
                    durationSeconds: result.durationSeconds,
                    inputModel: ModelCatalog.descriptor(for: inputModel).name,
                    outputModel: result.systemWAVURL != nil
                        ? ModelCatalog.descriptor(for: outputModel).name
                        : "Disabled",
                    inputDevice: result.inputDeviceName,
                    inputSpeakerLabel: inputLabel,
                    outputSpeakerLabel: outputLabel
                )

                let markdown = MarkdownFormatter.render(
                    inputSegments: inputSegs,
                    outputSegments: outputSegs,
                    metadata: metadata
                )

                let seq = settingsStore.consumeNextSequence()
                let saved = try TranscriptSaver.saveMarkdown(
                    markdown,
                    toDirectory: saveDir,
                    template: template,
                    sequence: seq,
                    metadata: metadata,
                    historyStore: historyStore
                )

                if let recDir {
                    try? FileManager.default.removeItem(at: recDir)
                }
                activeRecordingDir = nil
                meetingTitle = ""
                reloadHistory()
                phase = .completed(savedURL: saved.url)
                onStateChange?()
            } catch {
                phase = .failed(message: "Transcription failed: \(error.localizedDescription)")
                onStateChange?()
            }
        }
    }

    public func toggleRecording() {
        if phase.isRecording {
            stopRecording()
        } else if !phase.isBusy {
            startRecording()
        }
    }

    public func restartSystemAudio() {
        recorder.restartSystemAudio()
    }
}
