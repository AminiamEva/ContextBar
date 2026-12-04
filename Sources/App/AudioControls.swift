import AudioToolbox
import CoreAudio

enum AudioControls {
    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput,
                                element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static var output: AudioDeviceID? {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        var device = kAudioObjectUnknown
        guard read(AudioObjectID(kAudioObjectSystemObject), &property, &device),
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    static var canChangeVolume: Bool {
        guard let output else { return false }
        return !volumeAddresses(for: output).isEmpty
    }

    static var volume: Float32? {
        guard let output else { return nil }
        let levels = volumeAddresses(for: output).compactMap { address -> Float32? in
            var property = address
            var value: Float32 = 0
            return read(output, &property, &value) ? value : nil
        }
        guard !levels.isEmpty else { return nil }
        return levels.reduce(0, +) / Float32(levels.count)
    }

    static var isMuted: Bool? {
        guard let output else { return nil }
        let addresses = muteAddresses(for: output)
        guard !addresses.isEmpty else { return nil }
        return addresses.allSatisfy { property in
            var value: UInt32 = 0
            var property = property
            return read(output, &property, &value) && value != 0
        }
    }

    static func adjust(by change: Float32) -> Bool {
        guard let output else { return false }
        var changed = false
        for var property in volumeAddresses(for: output) {
            var value: Float32 = 0
            guard read(output, &property, &value) else { continue }
            value = max(0, min(1, value + change))
            if write(output, &property, &value) { changed = true }
        }
        return changed
    }

    static func toggleMute() -> Bool {
        guard let output, let muted = isMuted else { return false }
        var value: UInt32 = muted ? 0 : 1
        var changed = false
        for var property in muteAddresses(for: output) {
            if write(output, &property, &value) { changed = true }
        }
        return changed
    }

    private static func volumeAddresses(for device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        var virtual = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        if settable(device, &virtual) { return [virtual] }
        return writableAddresses(kAudioDevicePropertyVolumeScalar, device: device)
    }

    private static func muteAddresses(for device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        writableAddresses(kAudioDevicePropertyMute, device: device)
    }

    private static func writableAddresses(_ selector: AudioObjectPropertySelector,
                                          device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        var master = address(selector)
        if settable(device, &master) { return [master] }
        return [UInt32(1), UInt32(2)].compactMap { channel in
            var stereo = address(selector, element: channel)
            return settable(device, &stereo) ? stereo : nil
        }
    }

    private static func settable(_ object: AudioObjectID, _ property: inout AudioObjectPropertyAddress) -> Bool {
        var writable = DarwinBoolean(false)
        return AudioObjectHasProperty(object, &property)
            && AudioObjectIsPropertySettable(object, &property, &writable) == noErr
            && writable.boolValue
    }

    private static func read<T>(_ object: AudioObjectID, _ property: inout AudioObjectPropertyAddress, _ value: inout T) -> Bool {
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutableBytes(of: &value) { bytes in
            guard let buffer = bytes.baseAddress else { return false }
            return AudioObjectGetPropertyData(object, &property, 0, nil, &size, buffer) == noErr
        }
    }

    private static func write<T>(_ object: AudioObjectID, _ property: inout AudioObjectPropertyAddress, _ value: inout T) -> Bool {
        withUnsafeBytes(of: &value) { bytes in
            guard let buffer = bytes.baseAddress else { return false }
            return AudioObjectSetPropertyData(object, &property, 0, nil, UInt32(bytes.count), buffer) == noErr
        }
    }
}
