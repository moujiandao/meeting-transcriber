import Foundation

public struct HistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public let filePath: String
    public let createdAt: Date
    public let durationSeconds: TimeInterval
    public let inputModel: String
    public let outputModel: String
    public var folder: String?

    public init(
        id: UUID = UUID(),
        title: String,
        filePath: String,
        createdAt: Date = Date(),
        durationSeconds: TimeInterval,
        inputModel: String,
        outputModel: String,
        folder: String? = nil
    ) {
        self.id = id
        self.title = title
        self.filePath = filePath
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
        self.inputModel = inputModel
        self.outputModel = outputModel
        self.folder = folder
    }
}

public final class HistoryStore: @unchecked Sendable {
    public let fileURL: URL
    public let foldersFileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.foldersFileURL = fileURL.deletingLastPathComponent().appendingPathComponent("folders.json")
        self.fileManager = fileManager
    }

    public func load() -> [HistoryEntry] {
        lock.lock(); defer { lock.unlock() }
        return (try? loadUnlocked()) ?? []
    }

    public func loadFolders() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return loadFoldersUnlocked()
    }

    public func append(_ entry: HistoryEntry) throws {
        lock.lock(); defer { lock.unlock() }
        var entries = (try? loadUnlocked()) ?? []
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        try saveUnlocked(entries)
    }

    public func delete(id: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        var entries = (try? loadUnlocked()) ?? []
        entries.removeAll { $0.id == id }
        try saveUnlocked(entries)
    }

    @discardableResult
    public func rename(id: UUID, newTitle: String) throws -> HistoryEntry? {
        let cleaned = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        lock.lock(); defer { lock.unlock() }
        var entries = (try? loadUnlocked()) ?? []
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return nil }

        entries[idx].title = cleaned
        let updated = entries[idx]
        try saveUnlocked(entries)

        updateMarkdownTitle(atPath: updated.filePath, newTitle: cleaned)
        return updated
    }

    public func createFolder(_ name: String) throws {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        lock.lock(); defer { lock.unlock() }
        var folders = loadFoldersUnlocked()
        if !folders.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            folders.append(cleaned)
            folders.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            try saveFoldersUnlocked(folders)
        }
    }

    public func deleteFolder(_ name: String) throws {
        lock.lock(); defer { lock.unlock() }
        var folders = loadFoldersUnlocked()
        folders.removeAll { $0 == name }
        try saveFoldersUnlocked(folders)

        var entries = (try? loadUnlocked()) ?? []
        var changed = false
        for i in entries.indices where entries[i].folder == name {
            entries[i].folder = nil
            changed = true
        }
        if changed {
            try saveUnlocked(entries)
        }
    }

    public func move(id: UUID, toFolder folder: String?) throws {
        let cleaned = folder?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetFolder = (cleaned?.isEmpty == false) ? cleaned : nil

        lock.lock(); defer { lock.unlock() }
        var entries = (try? loadUnlocked()) ?? []
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].folder = targetFolder
        try saveUnlocked(entries)

        if let targetFolder {
            var folders = loadFoldersUnlocked()
            if !folders.contains(targetFolder) {
                folders.append(targetFolder)
                folders.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                try saveFoldersUnlocked(folders)
            }
        }
    }

    private func updateMarkdownTitle(atPath path: String, newTitle: String) {
        guard fileManager.fileExists(atPath: path),
              let content = try? String(contentsOfFile: path, encoding: .utf8)
        else { return }

        let escaped = newTitle
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        var lines = content.components(separatedBy: "\n")
        var updatedFrontmatter = false
        var updatedHeading = false

        for i in lines.indices {
            if !updatedFrontmatter && lines[i].hasPrefix("title: ") {
                lines[i] = "title: \"\(escaped)\""
                updatedFrontmatter = true
            } else if !updatedHeading && lines[i].hasPrefix("# ") {
                lines[i] = "# \(newTitle)"
                updatedHeading = true
                break
            }
        }

        if updatedFrontmatter || updatedHeading {
            let newContent = lines.joined(separator: "\n")
            try? Data(newContent.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }

    private func loadUnlocked() throws -> [HistoryEntry] {
        guard fileManager.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([HistoryEntry].self, from: data).sorted { $0.createdAt > $1.createdAt }
    }

    private func saveUnlocked(_ entries: [HistoryEntry]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(entries)
        try data.write(to: fileURL, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private func loadFoldersUnlocked() -> [String] {
        var set = Set<String>()
        if let data = try? Data(contentsOf: foldersFileURL),
           let decoded = try? JSONDecoder().decode([String].self, from: data)
        {
            set.formUnion(decoded)
        }
        if let entries = try? loadUnlocked() {
            for entry in entries {
                if let folder = entry.folder, !folder.isEmpty {
                    set.insert(folder)
                }
            }
        }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private func saveFoldersUnlocked(_ folders: [String]) throws {
        let dir = foldersFileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(folders)
        try data.write(to: foldersFileURL, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: foldersFileURL.path)
    }
}

public enum TranscriptSaver {
    public static func saveMarkdown(
        _ markdown: String,
        toDirectory directory: URL,
        template: String,
        sequence: Int,
        metadata: TranscriptMetadata,
        historyStore: HistoryStore,
        fileManager: FileManager = .default
    ) throws -> (url: URL, entry: HistoryEntry) {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let renderedName = FilenameTemplate.render(
            template: template,
            sequence: sequence,
            date: metadata.date,
            title: metadata.title
        )
        let destination = FilenameTemplate.resolveUniqueURL(
            in: directory,
            filename: renderedName,
            fileManager: fileManager
        )
        let data = Data(markdown.utf8)
        try data.write(to: destination, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)

        let entry = HistoryEntry(
            title: metadata.title,
            filePath: destination.path,
            createdAt: metadata.date,
            durationSeconds: metadata.durationSeconds,
            inputModel: metadata.inputModel,
            outputModel: metadata.outputModel
        )
        try historyStore.append(entry)
        return (destination, entry)
    }
}
