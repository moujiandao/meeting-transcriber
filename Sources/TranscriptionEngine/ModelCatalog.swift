import FluidAudio
import Foundation

public enum ASRModelID: String, Codable, CaseIterable, Identifiable, Sendable {
    case parakeetUnifiedEN = "parakeet-unified-en-0.6b"
    case parakeetTDTv3 = "parakeet-tdt-0.6b-v3"
    case parakeetTDTv2 = "parakeet-tdt-0.6b-v2"
    case canary1Bv2 = "canary-1b-v2"

    public var id: String { rawValue }
}

public struct ASRModelDescriptor: Identifiable, Equatable, Sendable {
    public let id: ASRModelID
    public let name: String
    public let description: String
    public let languagesLabel: String
    public let approximateSizeMB: Int
    public let supportsStreaming: Bool
    public let supportsTranslation: Bool
    public let accuracyScore: Double
    public let speedScore: Double
    public let repoFolderName: String

    public init(
        id: ASRModelID,
        name: String,
        description: String,
        languagesLabel: String,
        approximateSizeMB: Int,
        supportsStreaming: Bool,
        supportsTranslation: Bool,
        accuracyScore: Double,
        speedScore: Double,
        repoFolderName: String
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.languagesLabel = languagesLabel
        self.approximateSizeMB = approximateSizeMB
        self.supportsStreaming = supportsStreaming
        self.supportsTranslation = supportsTranslation
        self.accuracyScore = accuracyScore
        self.speedScore = speedScore
        self.repoFolderName = repoFolderName
    }
}

public enum ModelCatalog {
    public static let defaultModelID: ASRModelID = .parakeetUnifiedEN

    public static let allModels: [ASRModelDescriptor] = [
        ASRModelDescriptor(
            id: .parakeetUnifiedEN,
            name: "Parakeet Unified EN 0.6B",
            description: "Fast, accurate English transcription (CoreML ANE)",
            languagesLabel: "English only",
            approximateSizeMB: 697,
            supportsStreaming: true,
            supportsTranslation: false,
            accuracyScore: 0.90,
            speedScore: 0.85,
            repoFolderName: Repo.parakeetUnified.folderName
        ),
        ASRModelDescriptor(
            id: .canary1Bv2,
            name: "Canary 1B v2",
            description: "Multilingual ASR and speech translation (CoreML ANE)",
            languagesLabel: "25 languages",
            approximateSizeMB: 720,
            supportsStreaming: false,
            supportsTranslation: true,
            accuracyScore: 0.92,
            speedScore: 0.78,
            repoFolderName: Repo.canary1bV2.folderName
        ),
        ASRModelDescriptor(
            id: .parakeetTDTv3,
            name: "Parakeet TDT 0.6B v3",
            description: "Fast and accurate. Supports 25 European languages",
            languagesLabel: "25 languages",
            approximateSizeMB: 705,
            supportsStreaming: false,
            supportsTranslation: false,
            accuracyScore: 0.89,
            speedScore: 0.92,
            repoFolderName: Repo.parakeetV3.folderName
        ),
        ASRModelDescriptor(
            id: .parakeetTDTv2,
            name: "Parakeet TDT 0.6B v2",
            description: "English only. High accuracy for English speakers",
            languagesLabel: "English only",
            approximateSizeMB: 695,
            supportsStreaming: false,
            supportsTranslation: false,
            accuracyScore: 0.93,
            speedScore: 0.92,
            repoFolderName: Repo.parakeetV2.folderName
        )
    ]

    public static func descriptor(for id: ASRModelID) -> ASRModelDescriptor {
        allModels.first { $0.id == id } ?? allModels[0]
    }

    public static func defaultModelsRootDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport
            .appendingPathComponent("FluidAudio", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }
}
