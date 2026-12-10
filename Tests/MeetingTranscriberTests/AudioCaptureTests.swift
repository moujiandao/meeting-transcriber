import Foundation
import Testing
@testable import AudioCapture

@Suite("AudioCapture Tests")
struct AudioCaptureTests {
    @Test("SilenceWatch triggers stalledIOProc after 10s without data")
    func silenceWatchDetectsStall() {
        var watch = SilenceWatch(stallThreshold: 10.0, silentTapThreshold: 20.0, backoffSchedule: [20, 40])
        let started = 100.0

        #expect(
            watch.evaluate(
                now: 108.0,
                lastDataAt: nil,
                trackStartedAt: started,
                peakRecent: 0,
                othersPlayingOutput: false,
                checkSilentTap: false
            ) == nil
        )

        let reason = watch.evaluate(
            now: 111.0,
            lastDataAt: nil,
            trackStartedAt: started,
            peakRecent: 0,
            othersPlayingOutput: false,
            checkSilentTap: false
        )
        #expect(reason == .stalledIOProc)
        #expect(watch.rebuildCount == 1)

        // Backoff prevents immediate re-trigger before +20s
        #expect(
            watch.evaluate(
                now: 115.0,
                lastDataAt: nil,
                trackStartedAt: started,
                peakRecent: 0,
                othersPlayingOutput: false,
                checkSilentTap: false
            ) == nil
        )
    }

    @Test("SilenceWatch triggers silentSystemTap when others play audio and peak stays quiet for 20s")
    func silenceWatchDetectsSilentTap() {
        var watch = SilenceWatch(stallThreshold: 10.0, silentTapThreshold: 20.0, backoffSchedule: [20, 40])
        let started = 100.0

        // First quiet observation starts the silentSince clock
        #expect(
            watch.evaluate(
                now: 105.0,
                lastDataAt: 104.5,
                trackStartedAt: started,
                peakRecent: 0.0005,
                othersPlayingOutput: true,
                checkSilentTap: true
            ) == nil
        )

        // Still under 20s quiet
        #expect(
            watch.evaluate(
                now: 120.0,
                lastDataAt: 119.5,
                trackStartedAt: started,
                peakRecent: 0.0005,
                othersPlayingOutput: true,
                checkSilentTap: true
            ) == nil
        )

        // Reaches 20s quiet while others play output -> rebuild
        let reason = watch.evaluate(
            now: 125.5,
            lastDataAt: 125.0,
            trackStartedAt: started,
            peakRecent: 0.0005,
            othersPlayingOutput: true,
            checkSilentTap: true
        )
        #expect(reason == .silentSystemTap)
        #expect(watch.rebuildCount == 1)
    }

    @Test("SilenceWatch resets backoff when audio returns")
    func silenceWatchResetsOnAudio() {
        var watch = SilenceWatch(stallThreshold: 10.0, silentTapThreshold: 20.0, backoffSchedule: [20, 40])
        _ = watch.evaluate(
            now: 112.0,
            lastDataAt: nil,
            trackStartedAt: 100.0,
            peakRecent: 0,
            othersPlayingOutput: false,
            checkSilentTap: false
        )
        #expect(watch.backoffIndex == 1)

        // Audio returns above threshold
        _ = watch.evaluate(
            now: 140.0,
            lastDataAt: 139.8,
            trackStartedAt: 100.0,
            peakRecent: 0.12,
            othersPlayingOutput: true,
            checkSilentTap: true
        )
        #expect(watch.backoffIndex == 0)
        #expect(watch.silentSince == nil)
    }

    @Test("AudioDeviceEnumerator enumerates input devices without crashing")
    func enumerateInputs() {
        let devices = AudioDeviceEnumerator.inputDevices()
        // On a MacBook or headless CI, count may be >= 0; simply verify call succeeds cleanly.
        #expect(devices.count >= 0)
    }

    @Test("TrackWriter pads silence to target duration and closes cleanly")
    func trackWriterPadAndClose() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mt-tw-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let wavURL = tempDir.appendingPathComponent("mic.wav")
        let writer = try TrackWriter(name: "mic", url: wavURL)
        let duration = writer.padAndClose(minimumDurationSeconds: 1.0)
        #expect(abs(duration - 1.0) < 0.05)
        #expect(FileManager.default.fileExists(atPath: wavURL.path))
    }

    @Test("Default input selection avoids Bluetooth HFP when a built-in mic exists")
    func defaultInputAvoidsBluetoothHFP() {
        let airpods = AudioInputDevice(id: 10, uid: "bt-airpods", name: "AirPods Pro", isDefault: true, isBluetooth: true)
        let builtin = AudioInputDevice(id: 20, uid: "builtin-mic", name: "MacBook Pro Microphone", isDefault: false, isBluetooth: false)

        let autoPicked = AudioDeviceEnumerator.pickInputDevice(from: [airpods, builtin], uidOrName: nil)
        #expect(autoPicked?.name == "MacBook Pro Microphone")

        let explicitPicked = AudioDeviceEnumerator.pickInputDevice(from: [airpods, builtin], uidOrName: "bt-airpods")
        #expect(explicitPicked?.name == "AirPods Pro")
    }
}
