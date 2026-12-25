import CoreAudio
import Foundation

/// Thin wrappers over AudioObjectGetPropertyData so the engine reads like Swift.
enum CA {
    /// Core Audio's times are in ticks.
    static let secondsPerTick: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, default value: T) -> T {
        var addr = address(selector, scope)
        var out = value
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &out)
        return status == noErr ? out : value
    }

    static func getString(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr,
              let str = value?.takeRetainedValue() else { return nil }
        return str as String
    }

    static func getArray(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var addr = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    @discardableResult
    static func set<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T) -> Bool {
        var addr = address(selector)
        return withUnsafePointer(to: value) { AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<T>.size), $0) == noErr }
    }

    /// Hidden devices too.
    static func device(uid: String) -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var uid = uid as CFString, found = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = withUnsafePointer(to: &uid) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<CFString>.size), $0, &size, &found)
        }
        return status == noErr && found != kAudioObjectUnknown ? found : nil
    }

    /// Microphones and other inputs, without Otho's own.
    static var inputDevices: [AudioObjectID] {
        getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).filter {
            guard !getArray($0, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput).isEmpty,
                  get($0, kAudioDevicePropertyIsHidden, default: UInt32(0)) == 0, let uid = getString($0, kAudioDevicePropertyDeviceUID) else { return false }
            return !uid.hasPrefix("tonal.aggregate.") && uid != MicDriver.microphoneUID
        }
    }

    static var defaultOutputDevice: AudioObjectID {
        CA.get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(0))
    }

    /// Makes `device` the system's output, as Sound settings would.
    static func setDefaultOutput(_ device: AudioObjectID) -> Bool {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = device
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &device) == noErr
    }

    /// Devices the system can use as its output. Tonal's own private aggregate can't be the default, but is listed to us.
    static var outputDevices: [AudioObjectID] {
        getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).filter {
            get($0, kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: kAudioObjectPropertyScopeOutput, default: UInt32(0)) != 0
                && get($0, kAudioDevicePropertyIsHidden, default: UInt32(0)) == 0
                && getString($0, kAudioDevicePropertyDeviceUID)?.hasPrefix("tonal.aggregate.") == false
        }
    }

    /// The devices inside an aggregate or Multi-Output Device; nil for a plain device.
    static func composition(of device: AudioObjectID) -> (main: String, devices: [[String: Any]], isStacked: Bool)? {
        guard get(device, kAudioDevicePropertyTransportType, default: UInt32(0)) == kAudioDeviceTransportTypeAggregate else { return nil }
        var addr = address(kAudioAggregateDevicePropertyComposition)
        var size = UInt32(MemoryLayout<CFDictionary?>.size)
        var value: Unmanaged<CFDictionary>?
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr,
              let all = value?.takeRetainedValue() as? [String: Any],
              let devices = all[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]],
              !devices.isEmpty else { return nil }
        // An unplugged member stays in the list, and a route that waits for it never plays.
        func uid(_ d: [String: Any]) -> String? { d[kAudioSubDeviceUIDKey] as? String }
        let active = Set(getArray(device, kAudioAggregateDevicePropertyActiveSubDeviceList).compactMap { getString($0, kAudioDevicePropertyDeviceUID) })
        let present = devices.filter { uid($0).map(active.contains) ?? false }
        let used = present.isEmpty ? devices : present
        guard let first = used.first.flatMap(uid) else { return nil }
        let main = (all[kAudioAggregateDeviceMainSubDeviceKey] as? String).flatMap { m in used.contains { uid($0) == m } ? m : nil }
        return (main ?? first, used, (all[kAudioAggregateDeviceIsStackedKey] as? Int ?? 0) != 0)
    }

    /// The devices an aggregate or Multi-Output Device plays through; empty for any other device.
    static func outputMembers(of device: AudioObjectID) -> [AudioObjectID] {
        guard get(device, kAudioDevicePropertyTransportType, default: UInt32(0)) == kAudioDeviceTransportTypeAggregate else { return [] }
        return getArray(device, kAudioAggregateDevicePropertyActiveSubDeviceList).filter {
            !getArray($0, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).isEmpty
        }
    }

    /// The two channels chosen for stereo in Audio MIDI Setup, zero-based.
    static func stereoChannels(of device: AudioObjectID) -> (left: Int, right: Int) {
        let pair = get(device, kAudioDevicePropertyPreferredChannelsForStereo, scope: kAudioObjectPropertyScopeOutput, default: SIMD2<UInt32>(1, 2))
        return (Int(pair.x) - 1, Int(pair.y) - 1)
    }

    static func processObject(for pid: pid_t) -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &obj)
        return status == noErr && obj != kAudioObjectUnknown ? obj : nil
    }

    /// Returns what ends it.
    @discardableResult
    static func listen(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ block: @escaping () -> Void) -> () -> Void {
        var addr = address(selector, scope)
        let listener: AudioObjectPropertyListenerBlock = { _, _ in block() }
        AudioObjectAddPropertyListenerBlock(id, &addr, DispatchQueue.main, listener)
        return { AudioObjectRemovePropertyListenerBlock(id, &addr, DispatchQueue.main, listener) }
    }
}

/// One audio-producing process as Core Audio sees it.
struct AudioProcess: Hashable {
    let object: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningOutput: Bool
    let isRunningInput: Bool

    static func all() -> [AudioProcess] {
        CA.getArray(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).map { obj in
            AudioProcess(object: obj,
                         pid: CA.get(obj, kAudioProcessPropertyPID, default: pid_t(-1)),
                         bundleID: CA.getString(obj, kAudioProcessPropertyBundleID) ?? "",
                         isRunningOutput: CA.get(obj, kAudioProcessPropertyIsRunningOutput, default: UInt32(0)) != 0,
                         isRunningInput: CA.get(obj, kAudioProcessPropertyIsRunningInput, default: UInt32(0)) != 0)
        }
    }
}
