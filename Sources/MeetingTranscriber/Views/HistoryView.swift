import AppKit
import SwiftUI
import TranscriptPipeline

private enum FolderFilter: Hashable {
    case all
    case unfiled
    case folder(String)
}

struct HistoryView: View {
    @Bindable var coordinator: AppCoordinator
    @State private var selectedFolder: FolderFilter = .all
    @State private var selectedID: UUID?
    @State private var loadedMarkdown: String = ""
    @State private var fileMissing: Bool = false
    @State private var copiedFeedback: Bool = false

    @State private var isCreatingFolder: Bool = false
    @State private var newFolderName: String = ""

    @State private var renamingEntry: HistoryEntry?
    @State private var renameDraft: String = ""

    private var filteredEntries: [HistoryEntry] {
        switch selectedFolder {
        case .all:
            return coordinator.historyEntries
        case .unfiled:
            return coordinator.historyEntries.filter { $0.folder == nil }
        case .folder(let name):
            return coordinator.historyEntries.filter { $0.folder == name }
        }
    }

    var body: some View {
        HSplitView {
            leftSidebar
                .frame(minWidth: 250, idealWidth: 280, maxWidth: 340)
            detailPane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            coordinator.reloadHistory()
            if selectedID == nil {
                selectedID = filteredEntries.first?.id
            }
            loadSelectedContent()
        }
        .onChange(of: selectedID) { _, _ in
            loadSelectedContent()
        }
        .onChange(of: selectedFolder) { _, _ in
            if let current = selectedID, filteredEntries.contains(where: { $0.id == current }) {
                return
            }
            selectedID = filteredEntries.first?.id
            loadSelectedContent()
        }
        .onChange(of: coordinator.historyEntries) { _, _ in
            if let current = selectedID, filteredEntries.contains(where: { $0.id == current }) {
                loadSelectedContent()
            } else {
                selectedID = filteredEntries.first?.id
                loadSelectedContent()
            }
        }
        .sheet(item: $renamingEntry) { entry in
            VStack(alignment: .leading, spacing: 14) {
                Text("Rename Recording")
                    .font(.headline)
                TextField("Recording title", text: $renameDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 300)
                    .onSubmit {
                        commitRename(entry)
                    }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        renamingEntry = nil
                    }
                    Button("Save") {
                        commitRename(entry)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(20)
        }
    }

    // MARK: - Left Sidebar (Folders + Recordings)

    private var leftSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            foldersHeader
            foldersList
            Divider()
            recordingsList
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var foldersHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Folders")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isCreatingFolder.toggle()
                        newFolderName = ""
                    }
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(.plain)
                .help("New folder")
            }

            if isCreatingFolder {
                HStack(spacing: 6) {
                    TextField("Folder name", text: $newFolderName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .onSubmit {
                            submitNewFolder()
                        }
                    Button("Add") {
                        submitNewFolder()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var foldersList: some View {
        VStack(alignment: .leading, spacing: 2) {
            folderRow(
                title: "All Recordings",
                icon: "tray.full",
                count: coordinator.historyEntries.count,
                filter: .all
            )

            ForEach(coordinator.historyFolders, id: \.self) { folder in
                let count = coordinator.historyEntries.filter { $0.folder == folder }.count
                folderRow(
                    title: folder,
                    icon: "folder",
                    count: count,
                    filter: .folder(folder)
                )
                .contextMenu {
                    Button("Delete Folder", role: .destructive) {
                        if selectedFolder == .folder(folder) {
                            selectedFolder = .all
                        }
                        coordinator.deleteHistoryFolder(folder)
                    }
                }
            }

            if !coordinator.historyFolders.isEmpty {
                let unfiledCount = coordinator.historyEntries.filter { $0.folder == nil }.count
                folderRow(
                    title: "Unfiled",
                    icon: "doc.text",
                    count: unfiledCount,
                    filter: .unfiled
                )
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func folderRow(title: String, icon: String, count: Int, filter: FolderFilter) -> some View {
        let isSelected = selectedFolder == filter
        return Button {
            selectedFolder = filter
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                Text(title)
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.clear)
            )
            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var recordingsList: some View {
        Group {
            if filteredEntries.isEmpty {
                ContentUnavailableView(
                    "No Recordings",
                    systemImage: "doc.text",
                    description: Text(selectedFolder == .all
                        ? "Finished recordings will autosave here."
                        : "No recordings in this folder yet.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filteredEntries) { entry in
                            recordingRow(entry)
                        }
                    }
                    .padding(8)
                }
            }
        }
    }

    private func recordingRow(_ entry: HistoryEntry) -> some View {
        let isSelected = selectedID == entry.id
        return Button {
            selectedID = entry.id
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.title.isEmpty ? URL(fileURLWithPath: entry.filePath).lastPathComponent : entry.title)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    if let folder = entry.folder, selectedFolder == .all {
                        Text(folder)
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.14))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                }

                Text(URL(fileURLWithPath: entry.filePath).lastPathComponent)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(entry.createdAt, style: .date)
                    Text(MarkdownFormatter.formatTimestamp(entry.durationSeconds))
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.10) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rename...") {
                beginRename(entry)
            }
            Menu("Move to Folder") {
                Button("Unfiled") {
                    coordinator.moveHistoryEntry(entry, toFolder: nil)
                }
                if !coordinator.historyFolders.isEmpty {
                    Divider()
                    ForEach(coordinator.historyFolders, id: \.self) { folder in
                        Button(folder) {
                            coordinator.moveHistoryEntry(entry, toFolder: folder)
                        }
                    }
                }
            }
            Divider()
            Button("Delete", role: .destructive) {
                let missing = !FileManager.default.fileExists(atPath: entry.filePath)
                coordinator.deleteHistoryEntry(entry, deleteFile: !missing)
            }
        }
    }

    // MARK: - Detail Pane

    @ViewBuilder
    private var detailPane: some View {
        if let entry = selectedEntry {
            VStack(alignment: .leading, spacing: 0) {
                detailToolbar(for: entry)
                Divider()

                if fileMissing {
                    ContentUnavailableView(
                        "Transcript File Not Found",
                        systemImage: "exclamationmark.triangle",
                        description: Text("The file may have been moved or deleted:\n\(entry.filePath)")
                    )
                } else {
                    ScrollView {
                        Text(loadedMarkdown)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }
                }
            }
        } else {
            ContentUnavailableView(
                "Select a Transcript",
                systemImage: "doc.plaintext",
                description: Text("Choose a recording from the list to view its Markdown.")
            )
        }
    }

    private func detailToolbar(for entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.headline)
                    Text("Input: \(entry.inputModel)  |  Output: \(entry.outputModel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button("Rename") {
                        beginRename(entry)
                    }

                    Menu {
                        Button("Unfiled") {
                            coordinator.moveHistoryEntry(entry, toFolder: nil)
                        }
                        if !coordinator.historyFolders.isEmpty {
                            Divider()
                            ForEach(coordinator.historyFolders, id: \.self) { folder in
                                Button(folder) {
                                    coordinator.moveHistoryEntry(entry, toFolder: folder)
                                }
                            }
                        }
                    } label: {
                        Label(entry.folder ?? "Folder", systemImage: "folder")
                    }
                    .fixedSize()

                    Button(copiedFeedback ? "Copied" : "Copy") {
                        copyMarkdown()
                    }
                    .disabled(fileMissing || loadedMarkdown.isEmpty)

                    Button("Reveal") {
                        let url = URL(fileURLWithPath: entry.filePath)
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .disabled(fileMissing)

                    Button("Open") {
                        let url = URL(fileURLWithPath: entry.filePath)
                        NSWorkspace.shared.open(url)
                    }
                    .disabled(fileMissing)

                    Button(role: .destructive) {
                        coordinator.deleteHistoryEntry(entry, deleteFile: !fileMissing)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .help("Delete transcript")
                }
            }
        }
        .padding(12)
    }

    private var selectedEntry: HistoryEntry? {
        guard let selectedID else { return nil }
        return coordinator.historyEntries.first { $0.id == selectedID }
    }

    private func beginRename(_ entry: HistoryEntry) {
        renameDraft = entry.title
        renamingEntry = entry
    }

    private func commitRename(_ entry: HistoryEntry) {
        let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        coordinator.renameHistoryEntry(entry, newTitle: trimmed)
        renamingEntry = nil
        loadSelectedContent()
    }

    private func submitNewFolder() {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        coordinator.createHistoryFolder(trimmed)
        selectedFolder = .folder(trimmed)
        newFolderName = ""
        isCreatingFolder = false
    }

    private func loadSelectedContent() {
        copiedFeedback = false
        guard let entry = selectedEntry else {
            loadedMarkdown = ""
            fileMissing = false
            return
        }
        let url = URL(fileURLWithPath: entry.filePath)
        if FileManager.default.fileExists(atPath: url.path),
           let content = try? String(contentsOf: url, encoding: .utf8)
        {
            loadedMarkdown = content
            fileMissing = false
        } else {
            loadedMarkdown = ""
            fileMissing = true
        }
    }

    private func copyMarkdown() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(loadedMarkdown, forType: .string)
        copiedFeedback = true
    }
}
