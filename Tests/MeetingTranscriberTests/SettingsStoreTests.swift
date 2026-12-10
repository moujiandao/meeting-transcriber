import Foundation
import Testing
@testable import TranscriptPipeline
@testable import TranscriptionEngine

@Suite("SettingsStore Tests")
struct SettingsStoreTests {
    @MainActor
    @Test("SettingsStore falls back to defaults when file is missing")
    func defaultFallback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-settings-default-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SettingsStore(fileURL: tempDir.appendingPathComponent("settings.json"))
        #expect(store.settings.captureSystemAudio == true)
        #expect(store.settings.inputModel == .parakeetUnifiedEN)
        #expect(store.settings.outputModel == .parakeetUnifiedEN)
        #expect(store.settings.filenameTemplate == FilenameTemplate.defaultTemplate)
        #expect(store.settings.inputSpeakerLabel == "Me")
        #expect(store.settings.outputSpeakerLabel == "Them")
        #expect(store.settings.nextSequenceNumber == 1)
    }

    @MainActor
    @Test("SettingsStore persists changes across reloads")
    func roundTripPersistence() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-settings-rt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("settings.json")
        let store1 = SettingsStore(fileURL: fileURL)
        store1.settings.inputDeviceUID = "BuiltInMic"
        store1.settings.captureSystemAudio = false
        store1.toggleExcludedApp(bundleID: "com.spotify.client")
        store1.settings.inputModel = .parakeetTDTv2
        store1.settings.outputModel = .parakeetTDTv3
        store1.settings.saveDirectoryPath = "/tmp/MyTranscripts"
        store1.settings.filenameTemplate = "{YYYY-MM-DD}_{title}.md"
        store1.settings.inputSpeakerLabel = "Brian"
        store1.settings.outputSpeakerLabel = "Guest"
        let seq = store1.consumeNextSequence()
        #expect(seq == 1)

        let store2 = SettingsStore(fileURL: fileURL)
        #expect(store2.settings.inputDeviceUID == "BuiltInMic")
        #expect(store2.settings.captureSystemAudio == false)
        #expect(store2.settings.excludedAppBundleIDs == ["com.spotify.client"])
        #expect(store2.settings.inputModel == .parakeetTDTv2)
        #expect(store2.settings.outputModel == .parakeetTDTv3)
        #expect(store2.settings.saveDirectoryPath == "/tmp/MyTranscripts")
        #expect(store2.settings.filenameTemplate == "{YYYY-MM-DD}_{title}.md")
        #expect(store2.settings.inputSpeakerLabel == "Brian")
        #expect(store2.settings.outputSpeakerLabel == "Guest")
        #expect(store2.settings.nextSequenceNumber == 2)
    }

    @MainActor
    @Test("HotkeyShortcut formats glyphs and SettingsStore persists hotkey changes")
    func hotkeyPersistenceAndFormatting() throws {
        #expect(HotkeyShortcut.defaultStartStop.displayString == "⌃⌥R")

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-settings-hk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("settings.json")
        let store1 = SettingsStore(fileURL: fileURL)
        #expect(store1.settings.startStopHotkeyEnabled == true)
        #expect(store1.settings.startStopHotkey == .defaultStartStop)

        let custom = HotkeyShortcut(
            keyCode: 17, // T
            carbonModifiers: HotkeyShortcut.cmdKeyMask | HotkeyShortcut.shiftKeyMask
        )
        #expect(custom.displayString == "⇧⌘T")
        store1.settings.startStopHotkey = custom
        store1.settings.startStopHotkeyEnabled = false

        let store2 = SettingsStore(fileURL: fileURL)
        #expect(store2.settings.startStopHotkeyEnabled == false)
        #expect(store2.settings.startStopHotkey == custom)
    }
}
