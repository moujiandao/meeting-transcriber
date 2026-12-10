import Foundation

public struct CaptureTelemetry: Equatable, Sendable {
    public let elapsedSeconds: TimeInterval
    public let micPeak: Float
    public let systemPeak: Float
    public let micSilent: Bool
    public let systemSilent: Bool
    public let activeInputDeviceName: String
    public let systemAudioEnabled: Bool

    public init(
        elapsedSeconds: TimeInterval,
        micPeak: Float,
        systemPeak: Float,
        micSilent: Bool,
        systemSilent: Bool,
        activeInputDeviceName: String,
        systemAudioEnabled: Bool
    ) {
        self.elapsedSeconds = elapsedSeconds
        self.micPeak = micPeak
        self.systemPeak = systemPeak
        self.micSilent = micSilent
        self.systemSilent = systemSilent
        self.activeInputDeviceName = activeInputDeviceName
        self.systemAudioEnabled = systemAudioEnabled
    }
}

public struct RecordingResult: Equatable, Sendable {
    public let micWAVURL: URL
    public let systemWAVURL: URL?
    public let durationSeconds: TimeInterval
    public let inputDeviceName: String
    public let wasSystemSilent: Bool

    public init(
        micWAVURL: URL,
        systemWAVURL: URL?,
        durationSeconds: TimeInterval,
        inputDeviceName: String,
        wasSystemSilent: Bool
    ) {
        self.micWAVURL = micWAVURL
        self.systemWAVURL = systemWAVURL
        self.durationSeconds = durationSeconds
        self.inputDeviceName = inputDeviceName
        self.wasSystemSilent = wasSystemSilent
    }
}

public final class DualTrackRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var micCapture: MicCapture?
    private var systemCapture: AnyObject?
    private var micWriter: TrackWriter?
    private var systemWriter: TrackWriter?
    private var monitorTimer: DispatchSourceTimer?
    private var startedAtHostSeconds: Double = 0
    private var micWatch = SilenceWatch()
    private var systemWatch = SilenceWatch()
    private var micRateMismatchStreak = 0
    private var systemRateMismatchStreak = 0
    private var lastWatchdogCheckAt: Double = 0
    private var micMaxPeak: Float = 0
    private var systemMaxPeak: Float = 0
    private var systemEnabled = true

    public var onTelemetry: (@Sendable (CaptureTelemetry) -> Void)?

    public init() {}

    public func start(
        outputDirectory: URL,
        inputDeviceUID: String?,
        captureSystemAudio: Bool,
        excludedBundleIDs: Set<String>
    ) throws {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let micURL = outputDirectory.appendingPathComponent("mic.wav")
        let sysURL = outputDirectory.appendingPathComponent("system.wav")

        let originHost = TrackWriter.hostNowSeconds()
        let mWriter = try TrackWriter(name: "mic", url: micURL, originHostSeconds: originHost)
        let mCap = MicCapture(writer: mWriter, preferredDeviceUID: inputDeviceUID)
        try mCap.start()

        var sWriter: TrackWriter?
        var sCap: AnyObject?
        if captureSystemAudio, #available(macOS 14.2, *) {
            let sw = try TrackWriter(name: "system", url: sysURL, originHostSeconds: originHost)
            let sc = SystemTapCapture(writer: sw, excludedBundleIDs: excludedBundleIDs)
            do {
                try sc.start()
            } catch {
                // Keep mic running and allow SilenceWatch / user restart to recover slow coreaudiod tap starts.
            }
            sWriter = sw
            sCap = sc
        }

        lock.lock()
        self.micWriter = mWriter
        self.micCapture = mCap
        self.systemWriter = sWriter
        self.systemCapture = sCap
        self.systemEnabled = captureSystemAudio
        self.startedAtHostSeconds = originHost
        self.micWatch = SilenceWatch()
        self.systemWatch = SilenceWatch()
        self.micRateMismatchStreak = 0
        self.systemRateMismatchStreak = 0
        self.lastWatchdogCheckAt = self.startedAtHostSeconds
        self.micMaxPeak = 0
        self.systemMaxPeak = 0
        lock.unlock()

        startTelemetryTimer()
    }

    public func restartSystemAudio() {
        lock.lock()
        let sysCap = systemCapture as? HALDeviceRunner
        lock.unlock()
        sysCap?.scheduleRebuild(reason: "manual restart", force: true)
    }

    public func stop() -> RecordingResult? {
        lock.lock()
        monitorTimer?.cancel()
        monitorTimer = nil
        let mCap = micCapture
        let sCap = systemCapture as? HALDeviceRunner
        let mWriter = micWriter
        let sWriter = systemWriter
        let sysEnabled = systemEnabled
        let sysMax = systemMaxPeak
        micCapture = nil
        systemCapture = nil
        micWriter = nil
        systemWriter = nil
        lock.unlock()

        mCap?.stop()
        sCap?.stop()

        guard let mWriter else { return nil }
        let mSnap = mWriter.consumeSnapshot()
        let sSnap = sWriter?.consumeSnapshot()
        let targetDuration = max(mSnap.durationSeconds, sSnap?.durationSeconds ?? 0)

        let finalMicDuration = mWriter.padAndClose(minimumDurationSeconds: targetDuration)
        let finalSysDuration = sWriter?.padAndClose(minimumDurationSeconds: targetDuration) ?? 0
        let totalDuration = max(finalMicDuration, finalSysDuration)

        return RecordingResult(
            micWAVURL: mWriter.fileURL,
            systemWAVURL: sysEnabled ? sWriter?.fileURL : nil,
            durationSeconds: totalDuration,
            inputDeviceName: mCap?.resolvedDeviceName ?? "System Default",
            wasSystemSilent: sysEnabled && sysMax < 0.001
        )
    }

    private func startTelemetryTimer() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        var tickCount = 0
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            tickCount += 1
            self.pollTelemetry(runWatchdogs: tickCount % 4 == 0)
        }
        lock.lock()
        monitorTimer?.cancel()
        monitorTimer = timer
        lock.unlock()
        timer.resume()
    }

    private func pollTelemetry(runWatchdogs: Bool) {
        lock.lock()
        guard let mWriter = micWriter else {
            lock.unlock()
            return
        }
        let sWriter = systemWriter
        let mCap = micCapture
        let sCap = systemCapture as? HALDeviceRunner
        let sysEnabled = systemEnabled
        let started = startedAtHostSeconds
        lock.unlock()

        let now = TrackWriter.hostNowSeconds()
        let mSnap = mWriter.consumeSnapshot()
        let sSnap = sWriter?.consumeSnapshot()

        lock.lock()
        micMaxPeak = max(micMaxPeak, mSnap.peakMax)
        if let sSnap {
            systemMaxPeak = max(systemMaxPeak, sSnap.peakMax)
        }
        let elapsed = max(0, now - started)
        let micSilent = elapsed >= 15.0 && micMaxPeak < 0.001
        let sysSilent = sysEnabled && elapsed >= 15.0 && systemMaxPeak < 0.001

        if runWatchdogs {
            let watchdogWindow = max(0.5, now - lastWatchdogCheckAt)
            lastWatchdogCheckAt = now

            if mSnap.expectedSampleRate > 0 && mSnap.inputFramesRecent > 0 {
                let observed = Double(mSnap.inputFramesRecent) / watchdogWindow
                if abs(observed - mSnap.expectedSampleRate) / mSnap.expectedSampleRate > 0.15 {
                    micRateMismatchStreak += 1
                    if micRateMismatchStreak >= 2 {
                        micRateMismatchStreak = 0
                        mCap?.scheduleRebuild(reason: "mic sample rate mismatch")
                    }
                } else {
                    micRateMismatchStreak = 0
                }
            }

            if let reason = micWatch.evaluate(
                now: now,
                lastDataAt: mSnap.lastDataAt,
                trackStartedAt: started,
                peakRecent: mSnap.peakRecent,
                othersPlayingOutput: false,
                checkSilentTap: false
            ) {
                mCap?.scheduleRebuild(reason: reason.rawValue, force: true)
            }
            if sysEnabled, let sSnap {
                if sSnap.expectedSampleRate > 0 && sSnap.inputFramesRecent > 0 {
                    let observed = Double(sSnap.inputFramesRecent) / watchdogWindow
                    if abs(observed - sSnap.expectedSampleRate) / sSnap.expectedSampleRate > 0.15 {
                        systemRateMismatchStreak += 1
                        if systemRateMismatchStreak >= 2 {
                            systemRateMismatchStreak = 0
                            sCap?.scheduleRebuild(reason: "system sample rate mismatch")
                        }
                    } else {
                        systemRateMismatchStreak = 0
                    }
                }

                let othersPlaying = AudioDeviceEnumerator.isOtherProcessPlayingOutput()
                if let reason = systemWatch.evaluate(
                    now: now,
                    lastDataAt: sSnap.lastDataAt,
                    trackStartedAt: started,
                    peakRecent: sSnap.peakRecent,
                    othersPlayingOutput: othersPlaying,
                    checkSilentTap: true
                ) {
                    sCap?.scheduleRebuild(reason: reason.rawValue, force: true)
                }
            }
        }
        lock.unlock()

        let telemetry = CaptureTelemetry(
            elapsedSeconds: elapsed,
            micPeak: mSnap.peakRecent,
            systemPeak: sSnap?.peakRecent ?? 0,
            micSilent: micSilent,
            systemSilent: sysSilent,
            activeInputDeviceName: mCap?.resolvedDeviceName ?? "System Default",
            systemAudioEnabled: sysEnabled
        )
        onTelemetry?(telemetry)
    }
}
