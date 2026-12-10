import Foundation
import Testing
@testable import TranscriptPipeline

@Suite("TranscriptPipeline Tests")
struct TranscriptPipelineTests {
    @Test("Default filename template renders transcript{seq}_{YYYY-MM-DD}.md")
    func defaultFilenameTemplate() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 9
        comps.hour = 14
        comps.minute = 5
        let date = Calendar.current.date(from: comps)!

        let name = FilenameTemplate.render(
            template: FilenameTemplate.defaultTemplate,
            sequence: 3442,
            date: date,
            title: "Q4 Architecture Review"
        )
        #expect(name == "transcript3442_2026-12-09.md")
    }

    @Test("Custom filename template supports all tokens and sanitizes unsafe characters")
    func customFilenameTemplateAndSanitization() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 9
        comps.hour = 9
        comps.minute = 30
        let date = Calendar.current.date(from: comps)!

        let name = FilenameTemplate.render(
            template: "{YYYY-MM-DD}_{HHmm}_{title}_{seq}",
            sequence: 7,
            date: date,
            title: "Q4 Review [Draft] | Ana #2"
        )
        #expect(name == "2026-12-09_0930_q4-review-draft-ana-2_7.md")
    }

    @Test("Filename collision resolution appends -2 and -3")
    func filenameCollisionResolution() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-collision-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let first = FilenameTemplate.resolveUniqueURL(in: tempDir, filename: "transcript1_2026-12-09.md")
        #expect(first.lastPathComponent == "transcript1_2026-12-09.md")
        try Data("a".utf8).write(to: first)

        let second = FilenameTemplate.resolveUniqueURL(in: tempDir, filename: "transcript1_2026-12-09.md")
        #expect(second.lastPathComponent == "transcript1_2026-12-09-2.md")
        try Data("b".utf8).write(to: second)

        let third = FilenameTemplate.resolveUniqueURL(in: tempDir, filename: "transcript1_2026-12-09.md")
        #expect(third.lastPathComponent == "transcript1_2026-12-09-3.md")
    }

    @Test("Bleed suppression drops echo runs and faint overlapping mic segments")
    func bleedSuppression() {
        let output = [
            TranscriptSegment(
                startTime: 10.0,
                endTime: 14.0,
                text: "Let us review the quarterly roadmap metrics together today",
                track: .output
            )
        ]
        let input = [
            // Pure echo of output -> should drop
            TranscriptSegment(
                startTime: 10.2,
                endTime: 13.8,
                text: "review the quarterly roadmap metrics together",
                track: .input,
                rms: 0.25
            ),
            // Faint overlapping mic segment (< 0.5 * median 0.25) -> should drop
            TranscriptSegment(
                startTime: 11.0,
                endTime: 12.0,
                text: "okay sounds good",
                track: .input,
                rms: 0.05
            ),
            // Real user speech at normal loudness -> should keep
            TranscriptSegment(
                startTime: 15.5,
                endTime: 17.5,
                text: "Yes, let us start with retention numbers.",
                track: .input,
                rms: 0.30
            ),
            // Noise marker -> should drop
            TranscriptSegment(
                startTime: 20.0,
                endTime: 21.0,
                text: "[BLANK_AUDIO]",
                track: .input,
                rms: 0.25
            )
        ]

        let result = BleedSuppressor.suppressBleed(inputSegments: input, outputSegments: output)
        #expect(result.output.count == 1)
        #expect(result.input.count == 1)
        #expect(result.input[0].text == "Yes, let us start with retention numbers.")
    }

    @Test("Bleed suppression drops short 1-3 word echoes and output-dominated acoustic bleed")
    func shortEchoAndOutputDominatedBleed() {
        let output = [
            TranscriptSegment(
                startTime: 6.0,
                endTime: 9.0,
                text: "You guys ready to go? Yeah.",
                track: .output,
                rms: 0.40
            )
        ]
        let input = [
            // Short 3-word echo of output -> should drop
            TranscriptSegment(
                startTime: 6.3,
                endTime: 7.5,
                text: "ready to go",
                track: .input,
                rms: 0.25
            ),
            // Quiet overlapping acoustic bleed (0.08 < 0.40 * 0.35 = 0.14) -> should drop
            TranscriptSegment(
                startTime: 7.8,
                endTime: 8.4,
                text: "all right so",
                track: .input,
                rms: 0.08
            ),
            // Normal user speech after output -> should keep
            TranscriptSegment(
                startTime: 11.0,
                endTime: 12.5,
                text: "Sounds great to me.",
                track: .input,
                rms: 0.28
            )
        ]

        let result = BleedSuppressor.suppressBleed(inputSegments: input, outputSegments: output)
        #expect(result.input.count == 1)
        #expect(result.input[0].text == "Sounds great to me.")
    }

    @Test("MarkdownFormatter merges consecutive turns within 2s and emits periodic timestamps")
    func markdownFormatting() {
        let input = [
            TranscriptSegment(startTime: 1.0, endTime: 2.5, text: "Hi everyone.", track: .input),
            TranscriptSegment(startTime: 3.8, endTime: 5.0, text: "Can you hear me?", track: .input),
            TranscriptSegment(startTime: 35.0, endTime: 37.0, text: "Makes sense.", track: .input)
        ]
        let output = [
            TranscriptSegment(startTime: 6.0, endTime: 8.0, text: "Loud and clear.", track: .output)
        ]
        let meta = TranscriptMetadata(
            title: "Weekly Sync",
            date: Date(timeIntervalSince1970: 1_765_340_000),
            durationSeconds: 40,
            inputModel: "Parakeet Unified EN 0.6B",
            outputModel: "Parakeet TDT 0.6B v3",
            inputDevice: "MacBook Pro Microphone"
        )

        let md = MarkdownFormatter.render(inputSegments: input, outputSegments: output, metadata: meta)
        #expect(md.contains("title: \"Weekly Sync\""))
        #expect(md.contains("input_model: \"Parakeet Unified EN 0.6B\""))
        #expect(md.contains("output_model: \"Parakeet TDT 0.6B v3\""))
        #expect(md.contains("**[00:00:01]**"))
        #expect(md.contains("**Me:** Hi everyone. Can you hear me?"))
        #expect(md.contains("**Them:** Loud and clear."))
        #expect(md.contains("**[00:00:35]**"))
        #expect(md.contains("**Me:** Makes sense."))
    }

    @Test("TranscriptSaver writes atomically and updates HistoryStore reverse-chronologically")
    func atomicSaveAndHistory() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let historyURL = tempDir.appendingPathComponent("history.json")
        let store = HistoryStore(fileURL: historyURL)

        let t1 = Date(timeIntervalSince1970: 1_765_340_000)
        let t2 = Date(timeIntervalSince1970: 1_765_340_600)

        let meta1 = TranscriptMetadata(
            title: "First Call",
            date: t1,
            durationSeconds: 120,
            inputModel: "Parakeet v2",
            outputModel: "Parakeet v3",
            inputDevice: "Built-in Mic"
        )
        let saved1 = try TranscriptSaver.saveMarkdown(
            "# First",
            toDirectory: tempDir,
            template: FilenameTemplate.defaultTemplate,
            sequence: 1,
            metadata: meta1,
            historyStore: store
        )

        let meta2 = TranscriptMetadata(
            title: "Second Call",
            date: t2,
            durationSeconds: 60,
            inputModel: "Parakeet v2",
            outputModel: "Parakeet v3",
            inputDevice: "Built-in Mic"
        )
        let saved2 = try TranscriptSaver.saveMarkdown(
            "# Second",
            toDirectory: tempDir,
            template: FilenameTemplate.defaultTemplate,
            sequence: 2,
            metadata: meta2,
            historyStore: store
        )

        #expect(FileManager.default.fileExists(atPath: saved1.url.path))
        #expect(FileManager.default.fileExists(atPath: saved2.url.path))

        let entries = store.load()
        #expect(entries.count == 2)
        #expect(entries[0].title == "Second Call")
        #expect(entries[1].title == "First Call")

        try store.delete(id: saved1.entry.id)
        #expect(store.load().count == 1)
    }

    @Test("HistoryStore supports renaming recordings and organizing into folders")
    func renameAndFolderOrganization() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-folders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = HistoryStore(fileURL: tempDir.appendingPathComponent("history.json"))
        let meta = TranscriptMetadata(
            title: "Meeting",
            date: Date(timeIntervalSince1970: 1_765_340_000),
            durationSeconds: 45,
            inputModel: "Parakeet Unified EN 0.6B",
            outputModel: "Parakeet Unified EN 0.6B",
            inputDevice: "MacBook Pro Microphone"
        )
        let md = MarkdownFormatter.render(inputSegments: [], outputSegments: [], metadata: meta)
        let saved = try TranscriptSaver.saveMarkdown(
            md,
            toDirectory: tempDir,
            template: FilenameTemplate.defaultTemplate,
            sequence: 1,
            metadata: meta,
            historyStore: store
        )

        // Rename updates both history entry and Markdown title/heading on disk
        let renamed = try store.rename(id: saved.entry.id, newTitle: "Customer Discovery Call")
        #expect(renamed?.title == "Customer Discovery Call")
        let updatedDisk = try String(contentsOf: saved.url, encoding: .utf8)
        #expect(updatedDisk.contains("title: \"Customer Discovery Call\""))
        #expect(updatedDisk.contains("# Customer Discovery Call"))

        // Folder creation, move, and delete (unfiles entries without deleting them)
        try store.createFolder("Sales")
        #expect(store.loadFolders() == ["Sales"])

        try store.move(id: saved.entry.id, toFolder: "Sales")
        #expect(store.load().first?.folder == "Sales")

        try store.deleteFolder("Sales")
        #expect(store.loadFolders().isEmpty)
        #expect(store.load().first?.folder == nil)
    }

    @Test("WavRMSReader computes RMS on a 16-bit mono WAV slice")
    func wavRMSReader() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-wav-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let wavURL = tempDir.appendingPathComponent("test.wav")
        let sampleRate: UInt32 = 16_000
        let sampleCount = 16_000 // 1 second
        let dataSize = UInt32(sampleCount * 2)

        var data = Data()
        data.append("RIFF".data(using: .ascii)!)
        data.append(littleEndianUInt32(36 + dataSize))
        data.append("WAVEfmt ".data(using: .ascii)!)
        data.append(littleEndianUInt32(16))
        data.append(littleEndianUInt16(1)) // PCM
        data.append(littleEndianUInt16(1)) // Mono
        data.append(littleEndianUInt32(sampleRate))
        data.append(littleEndianUInt32(sampleRate * 2))
        data.append(littleEndianUInt16(2))
        data.append(littleEndianUInt16(16))
        data.append("data".data(using: .ascii)!)
        data.append(littleEndianUInt32(dataSize))

        let amplitude: Int16 = 16_384 // ~0.5 full scale
        for _ in 0..<sampleCount {
            var s = amplitude.littleEndian
            data.append(Data(bytes: &s, count: 2))
        }
        try data.write(to: wavURL)

        let rms = WavRMSReader.rms(ofWAVAt: wavURL, from: 0.0, to: 1.0)
        #expect(rms != nil)
        if let rms {
            #expect(abs(rms - 0.5) < 0.01)
        }
    }

    private func littleEndianUInt32(_ value: UInt32) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: 4)
    }

    private func littleEndianUInt16(_ value: UInt16) -> Data {
        var v = value.littleEndian
        return Data(bytes: &v, count: 2)
    }
}
