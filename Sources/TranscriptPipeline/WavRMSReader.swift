import Foundation

/// Reads 16-bit mono PCM WAV slices to compute segment RMS without Core Audio dependencies.
public enum WavRMSReader {
    public static func rms(ofWAVAt url: URL, from startTime: TimeInterval, to endTime: TimeInterval) -> Float? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let header = try? handle.read(upToCount: 44), header.count >= 44 else { return nil }
        let sampleRate = header.withUnsafeBytes { ptr -> UInt32 in
            ptr.load(fromByteOffset: 24, as: UInt32.self)
        }
        guard sampleRate > 0 else { return nil }

        let startSample = max(0, Int(startTime * Double(sampleRate)))
        let endSample = max(startSample + 1, Int(endTime * Double(sampleRate)))
        let sampleCount = endSample - startSample
        let byteOffset = UInt64(44 + startSample * 2)
        let byteCount = sampleCount * 2

        do {
            try handle.seek(toOffset: byteOffset)
            guard let pcm = try handle.read(upToCount: byteCount), pcm.count >= 2 else { return nil }
            let count = pcm.count / 2
            var sumSq: Double = 0
            pcm.withUnsafeBytes { raw in
                let samples = raw.bindMemory(to: Int16.self)
                for i in 0..<count {
                    let norm = Double(samples[i]) / 32768.0
                    sumSq += norm * norm
                }
            }
            return Float(sqrt(sumSq / Double(count)))
        } catch {
            return nil
        }
    }
}
