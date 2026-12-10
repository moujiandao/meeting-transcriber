import Foundation

public enum MarkdownFormatter {
    private static let mergeGapSeconds: TimeInterval = 2.0
    private static let timestampIntervalSeconds: TimeInterval = 30.0

    public static func render(
        inputSegments: [TranscriptSegment],
        outputSegments: [TranscriptSegment],
        metadata: TranscriptMetadata
    ) -> String {
        let (cleanInput, cleanOutput) = BleedSuppressor.suppressBleed(
            inputSegments: inputSegments,
            outputSegments: outputSegments
        )

        let combined = (cleanInput + cleanOutput).sorted { lhs, rhs in
            if lhs.startTime != rhs.startTime {
                return lhs.startTime < rhs.startTime
            }
            if lhs.track != rhs.track {
                return lhs.track == .output
            }
            return lhs.endTime < rhs.endTime
        }

        let merged = mergeConsecutiveTurns(combined)
        let frontmatter = renderFrontmatter(metadata: metadata)
        let heading = sanitizeHeading(metadata.title)

        var lines: [String] = [frontmatter, "", "# \(heading)", ""]

        if merged.isEmpty {
            lines.append("_No speech detected._")
            lines.append("")
            return lines.joined(separator: "\n")
        }

        var lastTimestampMarker: TimeInterval = -timestampIntervalSeconds

        for turn in merged {
            if turn.startTime - lastTimestampMarker >= timestampIntervalSeconds {
                lines.append("**[\(formatTimestamp(turn.startTime))]**")
                lines.append("")
                lastTimestampMarker = turn.startTime
            }
            let speaker = turn.track == .input ? metadata.inputSpeakerLabel : metadata.outputSpeakerLabel
            lines.append("**\(speaker):** \(turn.text)")
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }

    private static func mergeConsecutiveTurns(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
        var result: [TranscriptSegment] = []
        for seg in segments {
            let trimmed = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if let last = result.last,
               last.track == seg.track,
               (seg.startTime - last.endTime) <= mergeGapSeconds
            {
                let joined = last.text + " " + trimmed
                result[result.count - 1] = TranscriptSegment(
                    startTime: last.startTime,
                    endTime: max(last.endTime, seg.endTime),
                    text: joined,
                    track: last.track,
                    rms: last.rms
                )
            } else {
                result.append(
                    TranscriptSegment(
                        startTime: seg.startTime,
                        endTime: seg.endTime,
                        text: trimmed,
                        track: seg.track,
                        rms: seg.rms
                    )
                )
            }
        }
        return result
    }

    private static func renderFrontmatter(metadata: TranscriptMetadata) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = .current

        let durationFormatted = formatTimestamp(metadata.durationSeconds)
        return [
            "---",
            "title: \(yamlQuoted(metadata.title))",
            "date: \(iso.string(from: metadata.date))",
            "duration: \(yamlQuoted(durationFormatted))",
            "input_model: \(yamlQuoted(metadata.inputModel))",
            "output_model: \(yamlQuoted(metadata.outputModel))",
            "input_device: \(yamlQuoted(metadata.inputDevice))",
            "---"
        ].joined(separator: "\n")
    }

    public static func formatTimestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    private static func yamlQuoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"\(escaped)\""
    }

    private static func sanitizeHeading(_ title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "#^[]|\n\r")
        let parts = title.components(separatedBy: forbidden).joined(separator: " ")
        let collapsed = parts.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? "Meeting" : collapsed
    }
}
