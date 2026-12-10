import AVFoundation
import FluidAudio
import Foundation
import TranscriptPipeline

public enum TranscriptionError: LocalizedError, Equatable, Sendable {
    case modelNotDownloaded(ASRModelID)
    case audioLoadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotDownloaded(let id):
            let name = ModelCatalog.descriptor(for: id).name
            return "\(name) is not downloaded. Download it in Settings before transcribing."
        case .audioLoadFailed(let detail):
            return "Could not read recorded audio: \(detail)"
        }
    }
}

public enum TranscriptionStage: Equatable, Sendable {
    case loadingModel(String)
    case transcribingInput
    case transcribingOutput
    case finalizing
}

public protocol ASRRunner: Sendable {
    func transcribe(wavURL: URL, track: SpeakerTrack) async throws -> [TranscriptSegment]
}

public final class DualTrackTranscriber: @unchecked Sendable {
    public typealias RunnerFactory = @Sendable (ASRModelID) async throws -> any ASRRunner

    private let isModelAvailable: @Sendable (ASRModelID) -> Bool
    private let makeRunner: RunnerFactory

    public init(
        modelsRoot: URL = ModelCatalog.defaultModelsRootDirectory(),
        isModelAvailable: (@Sendable (ASRModelID) -> Bool)? = nil,
        makeRunner: RunnerFactory? = nil
    ) {
        self.isModelAvailable = isModelAvailable ?? { id in
            let folder = ModelCatalog.descriptor(for: id).repoFolderName
            let dir = modelsRoot.appendingPathComponent(folder, isDirectory: true)
            return ModelManager.hasCompiledModelArtifacts(at: dir)
        }
        self.makeRunner = makeRunner ?? { id in
            try await FluidAudioRunner.load(modelID: id, modelsRoot: modelsRoot)
        }
    }

    public func transcribe(
        micWAVURL: URL,
        systemWAVURL: URL?,
        inputModel: ASRModelID,
        outputModel: ASRModelID,
        onStage: @escaping @Sendable (TranscriptionStage) -> Void
    ) async throws -> (input: [TranscriptSegment], output: [TranscriptSegment]) {
        guard isModelAvailable(inputModel) else {
            throw TranscriptionError.modelNotDownloaded(inputModel)
        }
        if systemWAVURL != nil && !isModelAvailable(outputModel) {
            throw TranscriptionError.modelNotDownloaded(outputModel)
        }

        let inputDesc = ModelCatalog.descriptor(for: inputModel)
        onStage(.loadingModel(inputDesc.name))
        let inputRunner = try await makeRunner(inputModel)

        onStage(.transcribingInput)
        let inputSegments = try await inputRunner.transcribe(wavURL: micWAVURL, track: .input)

        guard let systemWAVURL else {
            onStage(.finalizing)
            return (inputSegments, [])
        }

        let outputRunner: any ASRRunner
        if outputModel == inputModel {
            outputRunner = inputRunner
        } else {
            let outputDesc = ModelCatalog.descriptor(for: outputModel)
            onStage(.loadingModel(outputDesc.name))
            outputRunner = try await makeRunner(outputModel)
        }

        onStage(.transcribingOutput)
        let outputSegments = try await outputRunner.transcribe(wavURL: systemWAVURL, track: .output)

        onStage(.finalizing)
        return (inputSegments, outputSegments)
    }
}

// MARK: - FluidAudio Concrete Runner

enum FluidAudioRunner {
    static func load(modelID: ASRModelID, modelsRoot: URL) async throws -> any ASRRunner {
        let modelDir = modelsRoot.appendingPathComponent(
            ModelCatalog.descriptor(for: modelID).repoFolderName,
            isDirectory: true
        )

        switch modelID {
        case .parakeetUnifiedEN:
            let manager = UnifiedAsrManager()
            try await manager.loadModels(from: modelDir)
            return UnifiedRunner(manager: manager)

        case .parakeetTDTv3:
            let models = try await AsrModels.load(from: modelDir, version: .v3)
            let manager = AsrManager(models: models)
            return TDTRunner(manager: manager, version: .v3)

        case .parakeetTDTv2:
            let models = try await AsrModels.load(from: modelDir, version: .v2)
            let manager = AsrManager(models: models)
            return TDTRunner(manager: manager, version: .v2)

        case .canary1Bv2:
            let models = try CanaryModels.load(from: modelDir, precision: .int4)
            let manager = CanaryManager(models: models)
            return CanaryRunner(manager: manager)
        }
    }

    static func resampleTo16kFloat(_ wavURL: URL) throws -> (samples: [Float], duration: TimeInterval) {
        let converter = AudioConverter(sampleRate: 16_000)
        let samples = try converter.resampleAudioFile(wavURL)
        let duration = Double(samples.count) / 16_000.0
        return (samples, duration)
    }

    static func buildSegments(
        from result: ASRResult,
        wavURL: URL,
        track: SpeakerTrack
    ) -> [TranscriptSegment] {
        guard let timings = result.tokenTimings, !timings.isEmpty else {
            let trimmed = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            let rms = WavRMSReader.rms(ofWAVAt: wavURL, from: 0, to: max(0.5, result.duration))
            return [
                TranscriptSegment(
                    startTime: 0,
                    endTime: max(0.1, result.duration),
                    text: trimmed,
                    track: track,
                    rms: rms
                )
            ]
        }

        var segments: [TranscriptSegment] = []
        var currentTokens: [TokenTiming] = []

        func flushCurrent() {
            guard let first = currentTokens.first, let last = currentTokens.last else { return }
            let joined = currentTokens.map(\.token).joined()
                .replacingOccurrences(of: "▁", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            currentTokens.removeAll(keepingCapacity: true)
            guard !joined.isEmpty else { return }

            let start = first.startTime
            let end = max(start + 0.1, last.endTime)
            let rms = WavRMSReader.rms(ofWAVAt: wavURL, from: start, to: end)
            segments.append(
                TranscriptSegment(
                    startTime: start,
                    endTime: end,
                    text: joined,
                    track: track,
                    rms: rms
                )
            )
        }

        for token in timings {
            if let prev = currentTokens.last {
                let pause = token.startTime - prev.endTime
                let span = token.endTime - (currentTokens.first?.startTime ?? token.startTime)
                let endsSentence = prev.token.hasSuffix(".") || prev.token.hasSuffix("?") || prev.token.hasSuffix("!")
                if pause >= 0.8 || (endsSentence && span >= 2.0) || span >= 15.0 {
                    flushCurrent()
                }
            }
            currentTokens.append(token)
        }
        flushCurrent()
        return segments
    }
}

private final class UnifiedRunner: ASRRunner, @unchecked Sendable {
    private let manager: UnifiedAsrManager

    init(manager: UnifiedAsrManager) {
        self.manager = manager
    }

    func transcribe(wavURL: URL, track: SpeakerTrack) async throws -> [TranscriptSegment] {
        let (samples, _) = try FluidAudioRunner.resampleTo16kFloat(wavURL)
        guard !samples.isEmpty else { return [] }
        let result = try await manager.transcribeDetailed(samples)
        return FluidAudioRunner.buildSegments(from: result, wavURL: wavURL, track: track)
    }
}

private final class TDTRunner: ASRRunner, @unchecked Sendable {
    private let manager: AsrManager
    private let version: AsrModelVersion

    init(manager: AsrManager, version: AsrModelVersion) {
        self.manager = manager
        self.version = version
    }

    func transcribe(wavURL: URL, track: SpeakerTrack) async throws -> [TranscriptSegment] {
        var decoderState = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(wavURL, decoderState: &decoderState)
        return FluidAudioRunner.buildSegments(from: result, wavURL: wavURL, track: track)
    }
}

private final class CanaryRunner: ASRRunner, @unchecked Sendable {
    private let manager: CanaryManager

    init(manager: CanaryManager) {
        self.manager = manager
    }

    func transcribe(wavURL: URL, track: SpeakerTrack) async throws -> [TranscriptSegment] {
        let (samples, totalDuration) = try FluidAudioRunner.resampleTo16kFloat(wavURL)
        guard !samples.isEmpty else { return [] }

        let chunkSamples = 15 * 16_000
        var segments: [TranscriptSegment] = []
        var offset = 0
        while offset < samples.count {
            let end = min(samples.count, offset + chunkSamples)
            let chunk = Array(samples[offset..<end])
            let text = try await manager.transcribe(audio: chunk)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let startSec = Double(offset) / 16_000.0
            let endSec = min(totalDuration, Double(end) / 16_000.0)
            if !text.isEmpty {
                let rms = WavRMSReader.rms(ofWAVAt: wavURL, from: startSec, to: endSec)
                segments.append(
                    TranscriptSegment(
                        startTime: startSec,
                        endTime: max(startSec + 0.1, endSec),
                        text: text,
                        track: track,
                        rms: rms
                    )
                )
            }
            offset = end
        }
        return segments
    }
}
