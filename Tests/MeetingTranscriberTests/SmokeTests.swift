import Testing
@testable import TranscriptPipeline

@Suite("Smoke Tests")
struct SmokeTests {
    @Test("Pipeline version is defined")
    func versionExists() {
        #expect(TranscriptPipelineVersion.current == "1.0.0")
    }
}
