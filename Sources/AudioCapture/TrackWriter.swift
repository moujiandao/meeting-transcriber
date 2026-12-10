@preconcurrency import AVFoundation
import Foundation
import os

/// Lock-protected pre-allocated byte ring buffer so the Core Audio RT callback never allocates on the heap.
private final class AudioRingBuffer: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private let buffer: UnsafeMutableRawPointer
    private let capacity: Int
    private var head: Int = 0
    private var tail: Int = 0
    private var available: Int = 0

    init(capacity: Int = 2 * 1024 * 1024) {
        self.capacity = capacity
        self.buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
    }

    deinit {
        buffer.deallocate()
    }

    func pushPacket(
        hostTime: UInt64,
        frameCount: UInt32,
        bufferList: UnsafePointer<AudioBufferList>
    ) -> Bool {
        let srcBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        let numBuffers = UInt32(srcBuffers.count)
        var payloadSize = 16 // hostTime (8) + frameCount (4) + numBuffers (4)
        for i in 0..<Int(numBuffers) {
            payloadSize += 4 + Int(srcBuffers[i].mDataByteSize)
        }

        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        guard payloadSize <= (capacity - available) else {
            return false
        }

        writeScalar(hostTime)
        writeScalar(frameCount)
        writeScalar(numBuffers)
        for i in 0..<Int(numBuffers) {
            let size = srcBuffers[i].mDataByteSize
            writeScalar(size)
            if let ptr = srcBuffers[i].mData, size > 0 {
                writeBytes(ptr, count: Int(size))
            }
        }
        return true
    }

    func popPacket(into scratch: inout [UInt8]) -> (hostTime: UInt64, frameCount: UInt32, numBuffers: Int, byteOffsets: [(offset: Int, size: Int)])? {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }

        guard available >= 16 else { return nil }
        let hostTime: UInt64 = readScalar()
        let frameCount: UInt32 = readScalar()
        let numBuffers = Int(readScalar() as UInt32)

        scratch.removeAll(keepingCapacity: true)
        var offsets: [(Int, Int)] = []
        offsets.reserveCapacity(numBuffers)

        for _ in 0..<numBuffers {
            let size = Int(readScalar() as UInt32)
            let start = scratch.count
            if size > 0 {
                scratch.append(contentsOf: repeatElement(0, count: size))
                scratch.withUnsafeMutableBytes { raw in
                    if let base = raw.baseAddress {
                        readBytes(into: base.advanced(by: start), count: size)
                    }
                }
            }
            offsets.append((start, size))
        }
        return (hostTime, frameCount, numBuffers, offsets)
    }

    private func writeScalar<T>(_ value: T) {
        var v = value
        withUnsafeBytes(of: &v) { raw in
            if let base = raw.baseAddress {
                writeBytes(base, count: MemoryLayout<T>.size)
            }
        }
    }

    private func readScalar<T>() -> T {
        var value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        readBytes(into: UnsafeMutableRawPointer(value), count: MemoryLayout<T>.size)
        return value.pointee
    }

    private func writeBytes(_ src: UnsafeRawPointer, count: Int) {
        let firstPart = min(count, capacity - tail)
        memcpy(buffer.advanced(by: tail), src, firstPart)
        if firstPart < count {
            memcpy(buffer, src.advanced(by: firstPart), count - firstPart)
        }
        tail = (tail + count) % capacity
        available += count
    }

    private func readBytes(into dst: UnsafeMutableRawPointer, count: Int) {
        let firstPart = min(count, capacity - head)
        memcpy(dst, buffer.advanced(by: head), firstPart)
        if firstPart < count {
            memcpy(dst.advanced(by: firstPart), buffer, count - firstPart)
        }
        head = (head + count) % capacity
        available -= count
    }
}

/// Writes 16 kHz mono 16-bit PCM WAV on a dedicated serial queue, padding gaps from hostTime.
public final class TrackWriter: @unchecked Sendable {
    public static let targetSampleRate: Double = 16_000.0

    public let name: String
    public let fileURL: URL

    private let queue = DispatchQueue(label: "local.meetingtranscriber.trackwriter", qos: .utility)
    private let wakeSource: DispatchSourceUserDataAdd
    private let ringBuffer = AudioRingBuffer()
    private var scratchBytes: [UInt8] = []
    private let targetFormat: AVAudioFormat
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?

    private let formatLock = NSLock()
    private var currentInputFormat: AVAudioFormat?

    private let stateLock = NSLock()
    private var firstHostSeconds: Double?
    private var framesWritten: Int64 = 0
    private var inputFramesRecent: UInt64 = 0
    private var activeExpectedRate: Double = 0
    private var peakRecent: Float = 0
    private var peakMax: Float = 0
    private var filledRecent: Int64 = 0
    private var writtenRecent: Int64 = 0
    private var lastDataHostSeconds: Double?
    private var isClosed = false

    public init(name: String, url: URL, originHostSeconds: Double? = nil) throws {
        self.name = name
        self.fileURL = url
        self.firstHostSeconds = originHostSeconds
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: false
        )!

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Self.targetSampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        self.file = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )

        self.wakeSource = DispatchSource.makeUserDataAddSource(queue: queue)
        self.wakeSource.setEventHandler { [weak self] in
            self?.drainRingBuffer()
        }
        self.wakeSource.resume()
    }

    deinit {
        wakeSource.cancel()
    }

    func setCurrentInputFormat(_ format: AVAudioFormat) {
        formatLock.lock()
        currentInputFormat = format
        formatLock.unlock()
        stateLock.lock()
        activeExpectedRate = format.sampleRate
        stateLock.unlock()
    }

    /// Called from the Core Audio RT IOProc: copies raw bytes into the pre-allocated ring buffer with zero heap allocations.
    public func enqueueAudioBufferList(
        _ bufferList: UnsafePointer<AudioBufferList>,
        frameCount: UInt32,
        hostTime: UInt64
    ) {
        guard frameCount > 0 else { return }
        if ringBuffer.pushPacket(hostTime: hostTime, frameCount: frameCount, bufferList: bufferList) {
            wakeSource.add(data: 1)
        }
    }

    private func drainRingBuffer() {
        formatLock.lock()
        let fmt = currentInputFormat
        formatLock.unlock()
        guard let fmt else { return }

        while let packet = ringBuffer.popPacket(into: &scratchBytes) {
            guard let pcm = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: packet.frameCount) else { continue }
            pcm.frameLength = packet.frameCount
            let dstBuffers = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
            let count = min(packet.numBuffers, dstBuffers.count)
            scratchBytes.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                for i in 0..<count {
                    let (offset, size) = packet.byteOffsets[i]
                    if let dst = dstBuffers[i].mData, size > 0 {
                        let toCopy = min(size, Int(dstBuffers[i].mDataByteSize))
                        memcpy(dst, base.advanced(by: offset), toCopy)
                        dstBuffers[i].mDataByteSize = UInt32(toCopy)
                    }
                }
            }
            processBuffer(pcm, inputFrames: packet.frameCount, expectedRate: fmt.sampleRate, hostTime: packet.hostTime)
        }
    }

    private func processBuffer(_ buffer: AVAudioPCMBuffer, inputFrames: UInt32, expectedRate: Double, hostTime: UInt64) {
        stateLock.lock()
        let closed = isClosed
        stateLock.unlock()
        guard !closed, let file, buffer.frameLength > 0 else { return }

        let now = Self.hostNowSeconds()
        if converter == nil || converterInputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: targetFormat)
            converter?.downmix = true
            converterInputFormat = buffer.format
        }
        guard let converter else { return }

        if hostTime != 0 {
            let t = AVAudioTime.seconds(forHostTime: hostTime)
            stateLock.lock()
            if let first = firstHostSeconds {
                let expectedFrames = Int64((t - first) * Self.targetSampleRate)
                let gap = expectedFrames - framesWritten
                if gap > Int64(Self.targetSampleRate / 10.0) {
                    stateLock.unlock()
                    writeSilence(frames: gap, to: file)
                } else {
                    stateLock.unlock()
                }
            } else {
                firstHostSeconds = t
                stateLock.unlock()
            }
        }

        let ratio = Self.targetSampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0 else { return }

        do {
            try file.write(from: out)
            let peak = computePeak(out)
            stateLock.lock()
            framesWritten += Int64(out.frameLength)
            writtenRecent += Int64(out.frameLength)
            inputFramesRecent += UInt64(inputFrames)
            activeExpectedRate = expectedRate
            peakRecent = max(peakRecent, peak)
            peakMax = max(peakMax, peak)
            lastDataHostSeconds = now
            stateLock.unlock()
        } catch {
            // Best-effort recording; keep capture alive.
        }
    }

    private func writeSilence(frames: Int64, to file: AVAudioFile) {
        let chunkFrames: AVAudioFrameCount = 16_000
        guard let zeroBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: chunkFrames) else { return }
        zeroBuf.frameLength = chunkFrames
        if let channel = zeroBuf.floatChannelData?[0] {
            memset(channel, 0, Int(chunkFrames) * MemoryLayout<Float>.size)
        }

        var remaining = frames
        while remaining > 0 {
            let toWrite = AVAudioFrameCount(min(remaining, Int64(chunkFrames)))
            zeroBuf.frameLength = toWrite
            do {
                try file.write(from: zeroBuf)
                stateLock.lock()
                framesWritten += Int64(toWrite)
                filledRecent += Int64(toWrite)
                stateLock.unlock()
            } catch {
                break
            }
            remaining -= Int64(toWrite)
        }
    }

    private func computePeak(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let ptr = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        var peak: Float = 0
        for i in 0..<count {
            let v = abs(ptr[i])
            if v > peak { peak = v }
        }
        return peak
    }

    public struct Snapshot: Sendable {
        public let peakRecent: Float
        public let peakMax: Float
        public let lastDataAt: Double?
        public let durationSeconds: TimeInterval
        public let filledRatio: Double
        public let inputFramesRecent: UInt64
        public let expectedSampleRate: Double
    }

    public func consumeSnapshot() -> Snapshot {
        stateLock.lock(); defer { stateLock.unlock() }
        let totalRecent = writtenRecent + filledRecent
        let ratio = totalRecent > 0 ? Double(filledRecent) / Double(totalRecent) : 0
        let snap = Snapshot(
            peakRecent: peakRecent,
            peakMax: peakMax,
            lastDataAt: lastDataHostSeconds,
            durationSeconds: Double(framesWritten) / Self.targetSampleRate,
            filledRatio: ratio,
            inputFramesRecent: inputFramesRecent,
            expectedSampleRate: activeExpectedRate
        )
        peakRecent = 0
        writtenRecent = 0
        filledRecent = 0
        inputFramesRecent = 0
        return snap
    }

    public func padAndClose(minimumDurationSeconds: TimeInterval) -> TimeInterval {
        queue.sync {
            drainRingBuffer()
            stateLock.lock()
            isClosed = true
            let currentFrames = framesWritten
            stateLock.unlock()

            if let file {
                let targetFrames = Int64(minimumDurationSeconds * Self.targetSampleRate)
                if targetFrames > currentFrames {
                    writeSilence(frames: targetFrames - currentFrames, to: file)
                }
            }
            self.file = nil
        }
        stateLock.lock(); defer { stateLock.unlock() }
        return Double(framesWritten) / Self.targetSampleRate
    }

    public static func hostNowSeconds() -> Double {
        AVAudioTime.seconds(forHostTime: mach_absolute_time())
    }
}
