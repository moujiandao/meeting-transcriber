import Foundation

public enum FilenameTemplate {
    public static let defaultTemplate = "transcript{seq}_{YYYY-MM-DD}.md"

    private static let slugMaxLength = 60

    public static func render(
        template: String,
        sequence: Int,
        date: Date = Date(),
        title: String = "Meeting"
    ) -> String {
        let rawTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeTemplate = rawTemplate.isEmpty ? defaultTemplate : rawTemplate

        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let dateStr = String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
        let timeStr = String(format: "%02d%02d", comps.hour ?? 0, comps.minute ?? 0)
        let slug = slugify(title)

        var rendered = activeTemplate
            .replacingOccurrences(of: "{seq}", with: String(max(1, sequence)))
            .replacingOccurrences(of: "{YYYY-MM-DD}", with: dateStr)
            .replacingOccurrences(of: "{HHmm}", with: timeStr)
            .replacingOccurrences(of: "{title}", with: slug)

        rendered = sanitizeFilename(rendered)
        if !rendered.lowercased().hasSuffix(".md") {
            rendered += ".md"
        }
        return rendered
    }

    public static func resolveUniqueURL(
        in directory: URL,
        filename: String,
        fileManager: FileManager = .default
    ) -> URL {
        let sanitized = sanitizeFilename(filename)
        let ns = sanitized as NSString
        let ext = ns.pathExtension.isEmpty ? "md" : ns.pathExtension
        let stem = ns.deletingPathExtension.isEmpty ? "transcript" : ns.deletingPathExtension

        var candidate = directory.appendingPathComponent("\(stem).\(ext)")
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem)-\(suffix).\(ext)")
            suffix += 1
        }
        return candidate
    }

    public static func slugify(_ input: String) -> String {
        let folded = input
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
            .lowercased()

        var out = ""
        var lastWasDash = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                out.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash && !out.isEmpty {
                out.append("-")
                lastWasDash = true
            }
        }

        while out.hasSuffix("-") {
            out.removeLast()
        }

        if out.count > slugMaxLength {
            let prefix = String(out.prefix(slugMaxLength))
            if let lastDash = prefix.lastIndex(of: "-"), prefix.distance(from: prefix.startIndex, to: lastDash) >= 20 {
                out = String(prefix[..<lastDash])
            } else {
                out = prefix
            }
        }

        return out.isEmpty ? "meeting" : out
    }

    public static func sanitizeFilename(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:#^[]|\0\n\r\t")
        let replaced = name.components(separatedBy: forbidden).joined(separator: "-")
        let trimmed = replaced.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
        return trimmed.isEmpty ? "transcript.md" : trimmed
    }
}
