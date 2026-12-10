import Foundation
import Observation
import TranscriptPipeline

public struct HotkeyShortcut: Codable, Equatable, Sendable {
    // Carbon modifier flags (from HIToolbox/Events.h) so Transcript/Settings stays framework-light.
    public static let cmdKeyMask: UInt32 = 256
    public static let shiftKeyMask: UInt32 = 512
    public static let optionKeyMask: UInt32 = 2048
    public static let controlKeyMask: UInt32 = 4096

    // Default: Control + Option + R (avoids browser Cmd+Shift+R reload conflicts)
    public static let defaultStartStop = HotkeyShortcut(
        keyCode: 15, // kVK_ANSI_R
        carbonModifiers: controlKeyMask | optionKeyMask
    )

    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public var displayString: String {
        var parts = ""
        if (carbonModifiers & Self.controlKeyMask) != 0 { parts += "⌃" }
        if (carbonModifiers & Self.optionKeyMask) != 0 { parts += "⌥" }
        if (carbonModifiers & Self.shiftKeyMask) != 0 { parts += "⇧" }
        if (carbonModifiers & Self.cmdKeyMask) != 0 { parts += "⌘" }
        parts += Self.keyLabel(for: keyCode)
        return parts
    }

    public static func keyLabel(for keyCode: UInt32) -> String {
        let map: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
            8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
            23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L",
            38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
            45: "N", 46: "M", 47: ".", 49: "Space", 36: "Return", 48: "Tab",
            51: "Delete", 53: "Esc", 122: "F1", 120: "F2", 99: "F3", 118: "F4",
            96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
            103: "F11", 111: "F12"
        ]
        return map[keyCode] ?? "Key(\(keyCode))"
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var inputDeviceUID: String?
    public var captureSystemAudio: Bool
    public var excludedAppBundleIDs: [String]
    public var inputModel: ASRModelID
    public var outputModel: ASRModelID
    public var saveDirectoryPath: String
    public var filenameTemplate: String
    public var inputSpeakerLabel: String
    public var outputSpeakerLabel: String
    public var nextSequenceNumber: Int
    public var startStopHotkeyEnabled: Bool
    public var startStopHotkey: HotkeyShortcut

    public init(
        inputDeviceUID: String? = nil,
        captureSystemAudio: Bool = true,
        excludedAppBundleIDs: [String] = [],
        inputModel: ASRModelID = ModelCatalog.defaultModelID,
        outputModel: ASRModelID = ModelCatalog.defaultModelID,
        saveDirectoryPath: String = AppSettings.defaultSaveDirectory().path,
        filenameTemplate: String = FilenameTemplate.defaultTemplate,
        inputSpeakerLabel: String = "Me",
        outputSpeakerLabel: String = "Them",
        nextSequenceNumber: Int = 1,
        startStopHotkeyEnabled: Bool = true,
        startStopHotkey: HotkeyShortcut = .defaultStartStop
    ) {
        self.inputDeviceUID = inputDeviceUID
        self.captureSystemAudio = captureSystemAudio
        self.excludedAppBundleIDs = excludedAppBundleIDs
        self.inputModel = inputModel
        self.outputModel = outputModel
        self.saveDirectoryPath = saveDirectoryPath
        self.filenameTemplate = filenameTemplate
        self.inputSpeakerLabel = inputSpeakerLabel
        self.outputSpeakerLabel = outputSpeakerLabel
        self.nextSequenceNumber = max(1, nextSequenceNumber)
        self.startStopHotkeyEnabled = startStopHotkeyEnabled
        self.startStopHotkey = startStopHotkey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputDeviceUID = try c.decodeIfPresent(String.self, forKey: .inputDeviceUID)
        captureSystemAudio = try c.decodeIfPresent(Bool.self, forKey: .captureSystemAudio) ?? true
        excludedAppBundleIDs = try c.decodeIfPresent([String].self, forKey: .excludedAppBundleIDs) ?? []
        inputModel = try c.decodeIfPresent(ASRModelID.self, forKey: .inputModel) ?? ModelCatalog.defaultModelID
        outputModel = try c.decodeIfPresent(ASRModelID.self, forKey: .outputModel) ?? ModelCatalog.defaultModelID
        saveDirectoryPath = try c.decodeIfPresent(String.self, forKey: .saveDirectoryPath)
            ?? AppSettings.defaultSaveDirectory().path
        filenameTemplate = try c.decodeIfPresent(String.self, forKey: .filenameTemplate)
            ?? FilenameTemplate.defaultTemplate
        inputSpeakerLabel = try c.decodeIfPresent(String.self, forKey: .inputSpeakerLabel) ?? "Me"
        outputSpeakerLabel = try c.decodeIfPresent(String.self, forKey: .outputSpeakerLabel) ?? "Them"
        nextSequenceNumber = max(1, try c.decodeIfPresent(Int.self, forKey: .nextSequenceNumber) ?? 1)
        startStopHotkeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .startStopHotkeyEnabled) ?? true
        startStopHotkey = try c.decodeIfPresent(HotkeyShortcut.self, forKey: .startStopHotkey) ?? .defaultStartStop
    }

    public static func defaultSaveDirectory(fileManager: FileManager = .default) -> URL {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
        return docs.appendingPathComponent("Transcripts", isDirectory: true)
    }

    public static func defaultAppSupportDirectory(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("MeetingTranscriber", isDirectory: true)
    }
}

@MainActor
@Observable
public final class SettingsStore {
    public var settings: AppSettings {
        didSet {
            if settings != oldValue {
                save()
                onSettingsChanged?(settings)
            }
        }
    }

    public let fileURL: URL
    private let fileManager: FileManager
    public var onSettingsChanged: ((AppSettings) -> Void)?

    public init(
        fileURL: URL = AppSettings.defaultAppSupportDirectory().appendingPathComponent("settings.json"),
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        self.settings = Self.load(from: fileURL)
    }

    public var saveDirectoryURL: URL {
        let path = settings.saveDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? AppSettings.defaultSaveDirectory(fileManager: fileManager) : URL(fileURLWithPath: path, isDirectory: true)
    }

    public func consumeNextSequence() -> Int {
        let current = max(1, settings.nextSequenceNumber)
        settings.nextSequenceNumber = current + 1
        return current
    }

    public func toggleExcludedApp(bundleID: String) {
        if let idx = settings.excludedAppBundleIDs.firstIndex(of: bundleID) {
            settings.excludedAppBundleIDs.remove(at: idx)
        } else {
            settings.excludedAppBundleIDs.append(bundleID)
            settings.excludedAppBundleIDs.sort()
        }
    }

    public func save() {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(settings)
            try data.write(to: fileURL, options: .atomic)
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // Best-effort persistence.
        }
    }

    private static func load(from url: URL) -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            return AppSettings()
        }
        return decoded
    }
}
