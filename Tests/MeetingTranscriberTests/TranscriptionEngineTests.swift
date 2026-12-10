import FluidAudio
import Foundation
import Testing
@testable import TranscriptPipeline
@testable import TranscriptionEngine

private final class StubRunner: ASRRunner, @unchecked Sendable {
    let modelID: ASRModelID

    init(modelID: ASRModelID) {
        self.modelID = modelID
    }

    func transcribe(wavURL: URL, track: SpeakerTrack) async throws -> [TranscriptSegment] {
        [
            TranscriptSegment(
                startTime: track == .input ? 0.5 : 2.0,
                endTime: track == .input ? 1.5 : 3.5,
                text: "\(track.rawValue) via \(modelID.rawValue)",
                track: track
            )
        ]
    }
}

private actor RunnerCounter {
    var loadCount = 0
    var loadedModels: [ASRModelID] = []

    func record(_ id: ASRModelID) {
        loadCount += 1
        loadedModels.append(id)
    }
}

@Suite("TranscriptionEngine Tests")
struct TranscriptionEngineTests {
    @Test("ModelCatalog exposes all 4 required CoreML models")
    func catalogContainsFourModels() {
        let ids = Set(ModelCatalog.allModels.map(\.id))
        #expect(ids == [.parakeetUnifiedEN, .parakeetTDTv3, .parakeetTDTv2, .canary1Bv2])
        #expect(ModelCatalog.allModels.allSatisfy { !$0.name.isEmpty && $0.approximateSizeMB > 0 })
    }

    @MainActor
    @Test("ModelManager detects compiled .mlmodelc artifacts and deletes models")
    func modelManagerDiskDetectionAndDelete() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-models-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let manager = ModelManager(modelsRoot: root)
        #expect(manager.isDownloaded(.parakeetUnifiedEN) == false)

        // Simulate a downloaded .mlmodelc bundle
        let modelDir = manager.modelDirectory(for: .parakeetUnifiedEN)
        let compiled = modelDir.appendingPathComponent("encoder.mlmodelc", isDirectory: true)
        try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 1024).write(to: compiled.appendingPathComponent("model.mil"))

        manager.refreshStatuses()
        #expect(manager.isDownloaded(.parakeetUnifiedEN) == true)
        if case .downloaded(let bytes) = manager.state(for: .parakeetUnifiedEN) {
            #expect(bytes == 1024)
        } else {
            Issue.record("Expected downloaded state")
        }

        manager.delete(.parakeetUnifiedEN)
        #expect(manager.isDownloaded(.parakeetUnifiedEN) == false)
    }

    @Test("DualTrackTranscriber throws modelNotDownloaded when selected model is missing")
    func missingModelError() async {
        let transcriber = DualTrackTranscriber(
            isModelAvailable: { _ in false },
            makeRunner: { id in StubRunner(modelID: id) }
        )

        let dummyURL = URL(fileURLWithPath: "/tmp/dummy.wav")
        await #expect(throws: TranscriptionError.modelNotDownloaded(.parakeetTDTv2)) {
            _ = try await transcriber.transcribe(
                micWAVURL: dummyURL,
                systemWAVURL: nil,
                inputModel: .parakeetTDTv2,
                outputModel: .parakeetTDTv3,
                onStage: { _ in }
            )
        }
    }

    @Test("DualTrackTranscriber routes independent Input and Output models and reuses when identical")
    func independentAndReusedRouting() async throws {
        let micURL = URL(fileURLWithPath: "/tmp/mic.wav")
        let sysURL = URL(fileURLWithPath: "/tmp/sys.wav")

        // Case 1: Different models -> loads both
        let diffCounter = RunnerCounter()
        let diffTranscriber = DualTrackTranscriber(
            isModelAvailable: { _ in true },
            makeRunner: { id in
                await diffCounter.record(id)
                return StubRunner(modelID: id)
            }
        )
        let diffResult = try await diffTranscriber.transcribe(
            micWAVURL: micURL,
            systemWAVURL: sysURL,
            inputModel: .parakeetUnifiedEN,
            outputModel: .parakeetTDTv3,
            onStage: { _ in }
        )
        #expect(await diffCounter.loadCount == 2)
        #expect(diffResult.input.first?.text == "input via parakeet-unified-en-0.6b")
        #expect(diffResult.output.first?.text == "output via parakeet-tdt-0.6b-v3")

        // Case 2: Same model -> loads once and reuses
        let sameCounter = RunnerCounter()
        let sameTranscriber = DualTrackTranscriber(
            isModelAvailable: { _ in true },
            makeRunner: { id in
                await sameCounter.record(id)
                return StubRunner(modelID: id)
            }
        )
        _ = try await sameTranscriber.transcribe(
            micWAVURL: micURL,
            systemWAVURL: sysURL,
            inputModel: .parakeetTDTv2,
            outputModel: .parakeetTDTv2,
            onStage: { _ in }
        )
        #expect(await sameCounter.loadCount == 1)
    }

    @Test("FluidAudioRunner.buildSegments groups TokenTiming into utterance segments")
    func tokenTimingGrouping() {
        let timings = [
            TokenTiming(token: "▁Hello", tokenId: 1, startTime: 0.0, endTime: 0.4, confidence: 0.9),
            TokenTiming(token: "▁world.", tokenId: 2, startTime: 0.45, endTime: 0.9, confidence: 0.9),
            TokenTiming(token: "▁Next", tokenId: 3, startTime: 2.2, endTime: 2.5, confidence: 0.9),
            TokenTiming(token: "▁turn.", tokenId: 4, startTime: 2.55, endTime: 3.0, confidence: 0.9)
        ]
        let asrResult = ASRResult(text: "Hello world. Next turn.", confidence: 0.9, duration: 3.0, processingTime: 0.1, tokenTimings: timings)
        let segments = FluidAudioRunner.buildSegments(
            from: asrResult,
            wavURL: URL(fileURLWithPath: "/tmp/nonexistent.wav"),
            track: .output
        )
        #expect(segments.count == 2)
        #expect(segments[0].text == "Hello world.")
        #expect(segments[1].text == "Next turn.")
    }
}
