import AVFoundation
import CoreAudio
import Foundation

struct DeviceSignature: Equatable {
    let deviceID: AudioDeviceID
    let sampleRate: Double
    let channels: UInt32
}

/// Manages a raw Core Audio HAL IOProc on an AudioDeviceID with device/format change listeners.
class HALDeviceRunner: @unchecked Sendable {
    let name: String
    let writer: TrackWriter
    let halQueue = DispatchQueue(label: "local.meetingtranscriber.hal", qos: .userInitiated)
    private let halQueueKey = DispatchSpecificKey<Bool>()

    private var activeDeviceID: AudioDeviceID = AudioDeviceID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var currentSignature: DeviceSignature?
    private var rebuildTimestamps: [Double] = []
    private var isStopped = false
    private var registeredListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    init(name: String, writer: TrackWriter) {
        self.name = name
        self.writer = writer
        halQueue.setSpecific(key: halQueueKey, value: true)
    }

    deinit {
        if DispatchQueue.getSpecific(key: halQueueKey) == true {
            isStopped = true
            teardownTrackUnlocked()
        } else {
            // Safe fallback if stop() was not already called externally.
            teardownTrackUnlocked()
        }
    }

    func start() throws {
        try halQueue.sync {
            isStopped = false
            try startTrackUnlocked()
        }
    }

    func stop() {
        if DispatchQueue.getSpecific(key: halQueueKey) == true {
            isStopped = true
            teardownTrackUnlocked()
        } else {
            halQueue.sync {
                isStopped = true
                teardownTrackUnlocked()
            }
        }
    }

    func scheduleRebuild(reason: String, force: Bool = false) {
        halQueue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            if !force, let liveSig = self.currentLiveSignature(), liveSig == self.currentSignature {
                return
            }
            let now = TrackWriter.hostNowSeconds()
            self.rebuildTimestamps.removeAll { now - $0 > 60.0 }
            if !force && self.rebuildTimestamps.count >= 3 {
                self.halQueue.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                    self?.scheduleRebuild(reason: reason, force: true)
                }
                return
            }
            self.rebuildTimestamps.append(now)
            self.teardownTrackUnlocked()
            try? self.startTrackUnlocked()
        }
    }

    func resolveTargetDeviceID() throws -> AudioDeviceID {
        fatalError("Subclasses must override resolveTargetDeviceID()")
    }

    func resolveStreamFormat(for deviceID: AudioDeviceID) -> AVAudioFormat? {
        readStreamFormat(deviceID: deviceID, scope: inputScope())
    }

    func currentLiveSignature() -> DeviceSignature? {
        guard activeDeviceID != AudioDeviceID(kAudioObjectUnknown),
              let fmt = resolveStreamFormat(for: activeDeviceID)
        else { return nil }
        return DeviceSignature(deviceID: activeDeviceID, sampleRate: fmt.sampleRate, channels: fmt.channelCount)
    }

    func cleanupDeviceResources() {}

    func inputScope() -> AudioObjectPropertyScope {
        kAudioObjectPropertyScopeInput
    }

    private func startTrackUnlocked() throws {
        let deviceID = try resolveTargetDeviceID()
        guard let format = resolveStreamFormat(for: deviceID) else {
            cleanupDeviceResources()
            throw NSError(
                domain: "AudioCapture",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "\(name): unable to read stream format for device \(deviceID)"]
            )
        }

        let sig = DeviceSignature(deviceID: deviceID, sampleRate: format.sampleRate, channels: format.channelCount)
        if sig == currentSignature, ioProcID != nil {
            return
        }

        activeDeviceID = deviceID
        currentSignature = sig
        writer.setCurrentInputFormat(format)

        let bytesPerFrame = max(1, format.streamDescription.pointee.mBytesPerFrame)
        let localWriter = writer

        var procID: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, nil) {
            inNow, inInputData, _, _, _ in
            let frames = inInputData.pointee.mNumberBuffers > 0
                ? inInputData.pointee.mBuffers.mDataByteSize / bytesPerFrame
                : 0
            if frames > 0 {
                localWriter.enqueueAudioBufferList(
                    inInputData,
                    frameCount: frames,
                    hostTime: inNow.pointee.mHostTime
                )
            }
        }
        guard status == noErr, let procID else {
            teardownTrackUnlocked()
            throw NSError(
                domain: "AudioCapture",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "\(name): AudioDeviceCreateIOProcIDWithBlock failed (\(status))"]
            )
        }

        let startStatus = AudioDeviceStart(deviceID, procID)
        if startStatus != noErr {
            AudioDeviceDestroyIOProcID(deviceID, procID)
            teardownTrackUnlocked()
            throw NSError(
                domain: "AudioCapture",
                code: Int(startStatus),
                userInfo: [NSLocalizedDescriptionKey: "\(name): AudioDeviceStart failed (\(startStatus))"]
            )
        }
        ioProcID = procID
        installListenersUnlocked(deviceID: deviceID)
    }

    private func teardownTrackUnlocked() {
        removeListenersUnlocked()
        if activeDeviceID != AudioDeviceID(kAudioObjectUnknown), let procID = ioProcID {
            AudioDeviceStop(activeDeviceID, procID)
            AudioDeviceDestroyIOProcID(activeDeviceID, procID)
        }
        ioProcID = nil
        activeDeviceID = AudioDeviceID(kAudioObjectUnknown)
        currentSignature = nil
        cleanupDeviceResources()
    }

    private func installListenersUnlocked(deviceID: AudioDeviceID) {
        let rateAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let formatAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: inputScope(),
            mElement: kAudioObjectPropertyElementMain
        )
        let devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        addListener(objectID: deviceID, address: rateAddr) { [weak self] in
            self?.scheduleRebuild(reason: "sample rate changed")
        }
        addListener(objectID: deviceID, address: formatAddr) { [weak self] in
            self?.scheduleRebuild(reason: "stream format changed")
        }
        addListener(objectID: AudioObjectID(kAudioObjectSystemObject), address: devicesAddr) { [weak self] in
            self?.scheduleRebuild(reason: "audio devices changed")
        }
    }

    private func addListener(
        objectID: AudioObjectID,
        address: AudioObjectPropertyAddress,
        handler: @escaping @Sendable () -> Void
    ) {
        var addr = address
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        if AudioObjectAddPropertyListenerBlock(objectID, &addr, halQueue, block) == noErr {
            registeredListeners.append((objectID, addr, block))
        }
    }

    private func removeListenersUnlocked() {
        for (objID, var addr, block) in registeredListeners {
            AudioObjectRemovePropertyListenerBlock(objID, &addr, halQueue, block)
        }
        registeredListeners.removeAll()
    }

    private func readStreamFormat(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> AVAudioFormat? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &asbd) == noErr else {
            return nil
        }
        return AVAudioFormat(streamDescription: &asbd)
    }
}

final class MicCapture: HALDeviceRunner, @unchecked Sendable {
    var preferredDeviceUID: String?
    private(set) var resolvedDeviceName: String = "System Default"

    init(writer: TrackWriter, preferredDeviceUID: String?) {
        self.preferredDeviceUID = preferredDeviceUID
        super.init(name: "mic", writer: writer)
    }

    override func resolveTargetDeviceID() throws -> AudioDeviceID {
        guard let resolved = AudioDeviceEnumerator.resolveInputDevice(uidOrName: preferredDeviceUID) else {
            throw NSError(
                domain: "AudioCapture",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "No audio input device available"]
            )
        }
        resolvedDeviceName = resolved.name
        return resolved.id
    }
}

@available(macOS 14.2, *)
final class SystemTapCapture: HALDeviceRunner, @unchecked Sendable {
    var excludedBundleIDs: Set<String>
    private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID: AudioDeviceID = AudioObjectID(kAudioObjectUnknown)

    init(writer: TrackWriter, excludedBundleIDs: Set<String>) {
        self.excludedBundleIDs = excludedBundleIDs
        super.init(name: "system", writer: writer)
    }

    override func resolveTargetDeviceID() throws -> AudioDeviceID {
        let excludedObjects = AudioDeviceEnumerator.processObjectIDs(forBundleIDs: excludedBundleIDs)
        let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedObjects)
        tapDesc.uuid = UUID()
        tapDesc.name = "MeetingTranscriberSystemTap"
        tapDesc.muteBehavior = .unmuted
        tapDesc.isPrivate = true

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &createdTapID)
        guard tapStatus == noErr, createdTapID != AudioObjectID(kAudioObjectUnknown) else {
            throw NSError(
                domain: "AudioCapture",
                code: Int(tapStatus),
                userInfo: [NSLocalizedDescriptionKey: "AudioHardwareCreateProcessTap failed (\(tapStatus))"]
            )
        }
        tapID = createdTapID

        let tapUID = tapDesc.uuid.uuidString
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MeetingTranscriberTapAggregate",
            kAudioAggregateDeviceUIDKey: "local.meetingtranscriber.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var createdAggID = AudioDeviceID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &createdAggID)
        guard aggStatus == noErr, createdAggID != AudioDeviceID(kAudioObjectUnknown) else {
            AudioHardwareDestroyProcessTap(createdTapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
            throw NSError(
                domain: "AudioCapture",
                code: Int(aggStatus),
                userInfo: [NSLocalizedDescriptionKey: "AudioHardwareCreateAggregateDevice failed (\(aggStatus))"]
            )
        }
        aggregateDeviceID = createdAggID
        return createdAggID
    }

    override func resolveStreamFormat(for deviceID: AudioDeviceID) -> AVAudioFormat? {
        guard tapID != AudioObjectID(kAudioObjectUnknown) else {
            return super.resolveStreamFormat(for: deviceID)
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &asbd) == noErr,
           let fmt = AVAudioFormat(streamDescription: &asbd)
        {
            return fmt
        }
        return super.resolveStreamFormat(for: deviceID)
    }

    override func cleanupDeviceResources() {
        if aggregateDeviceID != AudioDeviceID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }
}
