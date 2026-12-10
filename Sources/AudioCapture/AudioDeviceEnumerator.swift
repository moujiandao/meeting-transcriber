import AppKit
import CoreAudio
import Foundation

public struct AudioInputDevice: Identifiable, Hashable, Sendable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let isDefault: Bool
    public let isBluetooth: Bool

    public init(id: AudioDeviceID, uid: String, name: String, isDefault: Bool, isBluetooth: Bool = false) {
        self.id = id
        self.uid = uid
        self.name = name
        self.isDefault = isDefault
        self.isBluetooth = isBluetooth
    }
}

public struct RunningAudioApp: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }
    public let pid: pid_t
    public let processObjectID: AudioObjectID
    public let bundleID: String
    public let name: String
    public let isPlayingOutput: Bool

    public init(
        pid: pid_t,
        processObjectID: AudioObjectID,
        bundleID: String,
        name: String,
        isPlayingOutput: Bool
    ) {
        self.pid = pid
        self.processObjectID = processObjectID
        self.bundleID = bundleID
        self.name = name
        self.isPlayingOutput = isPlayingOutput
    }
}

public enum AudioDeviceEnumerator {
    public static func inputDevices() -> [AudioInputDevice] {
        let defaultID = defaultInputDeviceID()
        let allIDs = allDeviceIDs()

        var devices: [AudioInputDevice] = []
        for id in allIDs {
            guard hasInputStreams(deviceID: id),
                  let uid = stringProperty(id, selector: kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(id, selector: kAudioObjectPropertyName)
            else { continue }

            devices.append(
                AudioInputDevice(
                    id: id,
                    uid: uid,
                    name: name,
                    isDefault: id == defaultID,
                    isBluetooth: isBluetoothDevice(deviceID: id)
                )
            )
        }
        return devices.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public static func defaultInputDeviceID() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return deviceID
    }

    public static func resolveInputDevice(
        uidOrName: String?,
        avoidBluetoothWhenDefault: Bool = true
    ) -> (id: AudioDeviceID, name: String)? {
        let devices = inputDevices()
        return pickInputDevice(
            from: devices,
            uidOrName: uidOrName,
            avoidBluetoothWhenDefault: avoidBluetoothWhenDefault
        )
    }

    /// Pure device-selection logic (unit-testable): when using System Default and the default mic
    /// is Bluetooth (e.g. AirPods), prefer a non-Bluetooth mic so macOS does not switch headphones
    /// into low-quality HFP mono mode.
    public static func pickInputDevice(
        from devices: [AudioInputDevice],
        uidOrName: String?,
        avoidBluetoothWhenDefault: Bool = true
    ) -> (id: AudioDeviceID, name: String)? {
        if let query = uidOrName?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
            if let exactUID = devices.first(where: { $0.uid == query }) {
                return (exactUID.id, exactUID.name)
            }
            if let nameMatch = devices.first(where: { $0.name.localizedCaseInsensitiveContains(query) }) {
                return (nameMatch.id, nameMatch.name)
            }
        }
        let defaultDev = devices.first(where: \.isDefault) ?? devices.first
        if avoidBluetoothWhenDefault, let defaultDev, defaultDev.isBluetooth {
            if let nonBluetooth = devices.first(where: { !$0.isBluetooth }) {
                return (nonBluetooth.id, nonBluetooth.name)
            }
        }
        if let defaultDev {
            return (defaultDev.id, defaultDev.name)
        }
        return nil
    }

    public static func runningAudioApps(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [RunningAudioApp] {
        let processObjects = processObjectIDs()
        var byBundle: [String: RunningAudioApp] = [:]

        for objID in processObjects {
            guard let pid = pidProperty(objID), pid != excludingPID else { continue }
            let bundleID = stringProperty(objID, selector: kAudioProcessPropertyBundleID) ?? ""
            guard !bundleID.isEmpty else { continue }
            let playing = boolProperty(objID, selector: kAudioProcessPropertyIsRunningOutput)
            let appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? bundleID

            if let existing = byBundle[bundleID] {
                if playing && !existing.isPlayingOutput {
                    byBundle[bundleID] = RunningAudioApp(
                        pid: pid,
                        processObjectID: objID,
                        bundleID: bundleID,
                        name: appName,
                        isPlayingOutput: true
                    )
                }
            } else {
                byBundle[bundleID] = RunningAudioApp(
                    pid: pid,
                    processObjectID: objID,
                    bundleID: bundleID,
                    name: appName,
                    isPlayingOutput: playing
                )
            }
        }

        return byBundle.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public static func processObjectIDs(forBundleIDs bundleIDs: Set<String>, excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [AudioObjectID] {
        guard !bundleIDs.isEmpty else { return [] }
        return processObjectIDs().filter { objID in
            guard let pid = pidProperty(objID), pid != excludingPID else { return false }
            guard let bundleID = stringProperty(objID, selector: kAudioProcessPropertyBundleID) else { return false }
            return bundleIDs.contains(bundleID)
        }
    }

    public static func isOtherProcessPlayingOutput(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> Bool {
        for objID in processObjectIDs() {
            guard let pid = pidProperty(objID), pid != excludingPID else { continue }
            if boolProperty(objID, selector: kAudioProcessPropertyIsRunningOutput) {
                return true
            }
        }
        return false
    }

    // MARK: - Core Audio Property Helpers

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0
        else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = Array(repeating: AudioDeviceID(0), count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids
    }

    private static func processObjectIDs() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0
        else { return [] }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = Array(repeating: AudioObjectID(0), count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids
    }

    private static func isBluetoothDevice(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport) == noErr else {
            return false
        }
        return transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private static func hasInputStreams(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr else {
            return false
        }
        return size > 0
    }

    static func stringProperty(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &cfStr) == noErr,
              let str = cfStr?.takeRetainedValue()
        else { return nil }
        return str as String
    }

    private static func pidProperty(_ objectID: AudioObjectID) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &pid) == noErr else {
            return nil
        }
        return pid
    }

    private static func boolProperty(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value) == noErr else {
            return false
        }
        return value != 0
    }
}
