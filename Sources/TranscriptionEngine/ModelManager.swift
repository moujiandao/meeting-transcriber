import FluidAudio
import Foundation
import Observation

public enum ModelInstallState: Equatable, Sendable {
    case notDownloaded
    case downloading(progress: Double, phase: String)
    case downloaded(sizeBytes: Int64)
    case failed(String)

    public var isDownloaded: Bool {
        if case .downloaded = self { return true }
        return false
    }

    public var isDownloading: Bool {
        if case .downloading = self { return true }
        return false
    }
}

@MainActor
@Observable
public final class ModelManager {
    public private(set) var states: [ASRModelID: ModelInstallState] = [:]
    private let modelsRoot: URL
    private let fileManager: FileManager
    private var downloadTasks: [ASRModelID: (token: UUID, task: Task<Void, Never>)] = [:]

    public init(
        modelsRoot: URL = ModelCatalog.defaultModelsRootDirectory(),
        fileManager: FileManager = .default
    ) {
        self.modelsRoot = modelsRoot
        self.fileManager = fileManager
        refreshStatuses()
    }

    public func state(for id: ASRModelID) -> ModelInstallState {
        states[id] ?? .notDownloaded
    }

    public func isDownloaded(_ id: ASRModelID) -> Bool {
        state(for: id).isDownloaded
    }

    public func modelDirectory(for id: ASRModelID) -> URL {
        let desc = ModelCatalog.descriptor(for: id)
        return modelsRoot.appendingPathComponent(desc.repoFolderName, isDirectory: true)
    }

    public func refreshStatuses() {
        for desc in ModelCatalog.allModels {
            if downloadTasks[desc.id] != nil {
                continue
            }
            let dir = modelDirectory(for: desc.id)
            if Self.hasCompiledModelArtifacts(at: dir, fileManager: fileManager) {
                let bytes = Self.directorySize(at: dir, fileManager: fileManager)
                states[desc.id] = .downloaded(sizeBytes: bytes)
            } else {
                states[desc.id] = .notDownloaded
            }
        }
    }

    public func download(_ id: ASRModelID) {
        guard downloadTasks[id] == nil else { return }
        let token = UUID()
        states[id] = .downloading(progress: 0.0, phase: "Starting download...")

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let progressHandler: ProgressHandler = { [weak self] progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.downloadTasks[id]?.token == token else { return }
                        let label: String
                        switch progress.phase {
                        case .listing:
                            label = "Checking model files..."
                        case .downloading:
                            label = "Downloading..."
                        case .compiling:
                            label = "Compiling CoreML..."
                        @unknown default:
                            label = "Preparing..."
                        }
                        self.states[id] = .downloading(
                            progress: min(max(progress.fractionCompleted, 0), 1),
                            phase: label
                        )
                    }
                }

                switch id {
                case .parakeetUnifiedEN:
                    let manager = UnifiedAsrManager()
                    try await manager.loadModels(to: modelsRoot, progressHandler: progressHandler)
                case .parakeetTDTv3:
                    try await AsrModels.download(
                        to: modelDirectory(for: .parakeetTDTv3),
                        version: .v3,
                        progressHandler: progressHandler
                    )
                case .parakeetTDTv2:
                    try await AsrModels.download(
                        to: modelDirectory(for: .parakeetTDTv2),
                        version: .v2,
                        progressHandler: progressHandler
                    )
                case .canary1Bv2:
                    // FluidAudio's CanaryModels.download always writes to defaultModelsRootDirectory().
                    _ = try await CanaryModels.download(
                        precision: .int4,
                        progressHandler: progressHandler
                    )
                }

                guard self.downloadTasks[id]?.token == token else { return }
                downloadTasks[id] = nil
                refreshStatuses()
            } catch is CancellationError {
                guard self.downloadTasks[id]?.token == token else { return }
                downloadTasks[id] = nil
                refreshStatuses()
            } catch {
                guard self.downloadTasks[id]?.token == token else { return }
                downloadTasks[id] = nil
                states[id] = .failed(error.localizedDescription)
            }
        }

        downloadTasks[id] = (token, task)
    }

    public func cancelDownload(_ id: ASRModelID) {
        downloadTasks[id]?.task.cancel()
        downloadTasks[id] = nil
        refreshStatuses()
    }

    public func delete(_ id: ASRModelID) {
        cancelDownload(id)
        let dir = modelDirectory(for: id)
        try? fileManager.removeItem(at: dir)
        refreshStatuses()
    }

    nonisolated static func hasCompiledModelArtifacts(at directory: URL, fileManager: FileManager = .default) -> Bool {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            return false
        }
        for case let url as URL in enumerator {
            if url.pathExtension == "mlmodelc" {
                return true
            }
        }
        return false
    }

    nonisolated static func directorySize(at directory: URL, fileManager: FileManager = .default) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize
            {
                total += Int64(size)
            }
        }
        return total
    }
}
