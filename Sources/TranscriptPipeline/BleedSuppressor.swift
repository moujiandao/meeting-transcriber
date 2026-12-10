import Foundation

public enum BleedSuppressor {
    private static let overlapTolerance: TimeInterval = 0.8
    private static let minEchoRunWords = 4
    private static let dropEchoRatio = 0.60
    private static let faintOverlapRatio: Float = 0.50
    private static let outputDominanceRatio: Float = 0.35

    /// Filters non-speech noise markers and removes Input segments/runs that echo overlapping Output speech.
    public static func suppressBleed(
        inputSegments: [TranscriptSegment],
        outputSegments: [TranscriptSegment]
    ) -> (input: [TranscriptSegment], output: [TranscriptSegment]) {
        let cleanOutput = outputSegments.filter { !isNoiseOrEmpty($0.text) }
        let cleanInput = inputSegments.filter { !isNoiseOrEmpty($0.text) }

        let medianInputRMS = medianRMS(of: cleanInput)

        var filteredInput: [TranscriptSegment] = []
        filteredInput.reserveCapacity(cleanInput.count)

        for seg in cleanInput {
            let overlappingOutput = cleanOutput.filter { outSeg in
                outSeg.endTime >= (seg.startTime - overlapTolerance)
                    && outSeg.startTime <= (seg.endTime + overlapTolerance)
            }

            if overlappingOutput.isEmpty {
                filteredInput.append(seg)
                continue
            }

            // Drop faint mic segments overlapping active system output (speaker bleed).
            if let segRMS = seg.rms, let median = medianInputRMS, median > 0, segRMS < median * faintOverlapRatio {
                continue
            }

            // Drop acoustic bleed when overlapping system output is much louder than the mic capture.
            let maxOverlapOutRMS = overlappingOutput.compactMap(\.rms).max()
            if let segRMS = seg.rms, let outRMS = maxOverlapOutRMS, outRMS > 0.01, segRMS < outRMS * outputDominanceRatio {
                continue
            }

            let outputText = overlappingOutput.map(\.text).joined(separator: " ")
            let cleanedText = removeEchoRuns(from: seg.text, reference: outputText)
            if let cleanedText, !isNoiseOrEmpty(cleanedText) {
                filteredInput.append(
                    TranscriptSegment(
                        startTime: seg.startTime,
                        endTime: seg.endTime,
                        text: cleanedText,
                        track: seg.track,
                        rms: seg.rms
                    )
                )
            }
        }

        return (filteredInput, cleanOutput)
    }

    public static func isNoiseOrEmpty(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lower = trimmed.lowercased()
        let noiseMarkers: Set<String> = [
            "[music]", "[blank_audio]", "[silence]", "(music)", "[applause]", "[inaudible]"
        ]
        return noiseMarkers.contains(lower)
    }

    private static func medianRMS(of segments: [TranscriptSegment]) -> Float? {
        let values = segments.compactMap(\.rms).filter { $0 > 0 }.sorted()
        guard !values.isEmpty else { return nil }
        return values[values.count / 2]
    }

    private static func removeEchoRuns(from inputText: String, reference: String) -> String? {
        let rawWords = inputText.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !rawWords.isEmpty else { return nil }

        let inputNorm = rawWords.map(normalizeWord).filter { !$0.isEmpty }
        let refNorm = reference.split(whereSeparator: \.isWhitespace).map { normalizeWord(String($0)) }
            .filter { !$0.isEmpty }
        guard !inputNorm.isEmpty, !refNorm.isEmpty else { return inputText }

        // For short overlapping echoes (1-3 words), drop if >= 60% of words appear in the overlapping Output text.
        if inputNorm.count < minEchoRunWords {
            let refSet = Set(refNorm)
            let hitCount = inputNorm.filter { refSet.contains($0) }.count
            if Double(hitCount) / Double(inputNorm.count) >= dropEchoRatio {
                return nil
            }
            return inputText
        }

        guard refNorm.count >= minEchoRunWords else { return inputText }

        let allInputNorm = rawWords.map(normalizeWord)
        // Build set of 4-word shingles from reference Output speech.
        var refShingles: Set<[String]> = []
        for i in 0...(refNorm.count - minEchoRunWords) {
            refShingles.insert(Array(refNorm[i..<(i + minEchoRunWords)]))
        }

        var matched = Array(repeating: false, count: rawWords.count)
        if allInputNorm.count >= minEchoRunWords {
            for i in 0...(allInputNorm.count - minEchoRunWords) {
                let slice = Array(allInputNorm[i..<(i + minEchoRunWords)])
                if slice.contains(where: \.isEmpty) { continue }
                if refShingles.contains(slice) {
                    for j in i..<(i + minEchoRunWords) {
                        matched[j] = true
                    }
                }
            }
        }

        let matchedCount = matched.filter { $0 }.count
        if matchedCount == 0 {
            return inputText
        }

        let ratio = Double(matchedCount) / Double(rawWords.count)
        if ratio >= dropEchoRatio {
            return nil
        }

        let kept = zip(rawWords, matched).compactMap { word, isEcho in
            isEcho ? nil : word
        }
        return kept.isEmpty ? nil : kept.joined(separator: " ")
    }

    private static func normalizeWord(_ word: String) -> String {
        let scalars = word.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }
}
