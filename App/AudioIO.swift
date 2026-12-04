import AVFoundation
import AudioToolbox
#if os(macOS)
import CoreAudio
#endif

/// The interface channel(s) that feed PedalBeat's Side Chain in the standalone app: one channel
/// (sent to both sides) or a stereo pair starting at `first` (0-based).
struct InputChannels: Hashable, Codable {
    var first: Int
    var stereo: Bool

    var name: String { stereo ? "In \(first + 1)+\(first + 2)" : "In \(first + 1)" }

    var channelCount: Int { stereo ? 2 : 1 }

    /// The input unit's channel map: the device channel for each channel delivered.
    var channelMap: [Int32] { stereo ? [Int32(first), Int32(first + 1)] : [Int32(first)] }

    /// Every choice for an interface with `count` input channels: each channel, then the pairs 1+2, 3+4, ….
    static func choices(count: Int) -> [InputChannels] {
        let mono = (0..<count).map { InputChannels(first: $0, stereo: false) }
        let pairs = stride(from: 0, to: count - 1, by: 2).map { InputChannels(first: $0, stereo: true) }
        return mono + pairs
    }
}

/// An audio interface (Core Audio device) on macOS.
struct AudioDevice: Identifiable, Hashable {
    let uid: String
    let name: String
    let inputs: Int
    let outputs: Int
    var id: String { uid }
}

/// The standalone app's audio settings, kept across launches.
struct AudioSettings: Codable, Equatable {
    /// Device UIDs (nil: the system default).
    var inputDevice: String?
    var outputDevice: String?
    /// The Side Chain's channels (nil: no audio input).
    var inputChannels: InputChannels?
    /// Hear the input through PedalBeat (off when the interface monitors directly).
    var monitor = false

    private static let key = "host.audio.v1"

    static func load() -> AudioSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(AudioSettings.self, from: data) else { return AudioSettings() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

enum AudioIO {
    /// Sets which device channels the input unit delivers (input element 1, output scope).
    @discardableResult
    static func setChannelMap(_ map: [Int32], on unit: AudioUnit) -> OSStatus {
        var map = map
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 1,
                                    &map, UInt32(map.count * MemoryLayout<Int32>.size))
    }

    /// Asks for microphone / audio input access (the system asks the user once).
    static func requestInputAccess() async -> Bool {
        #if os(macOS)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
        #else
        return await AVAudioApplication.requestRecordPermission()
        #endif
    }

    #if os(macOS)
    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// Every audio interface with inputs or outputs.
    static func devices() -> [AudioDevice] {
        var addr = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let d = AudioDevice(uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid,
                                inputs: channels(id, input: true), outputs: channels(id, input: false))
            return d.inputs + d.outputs > 0 ? d : nil
        }
    }

    static func deviceID(uid: String) -> AudioDeviceID? {
        var addr = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var cfUID = uid as CFString
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &cfUID) { uidPtr in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
                                       UInt32(MemoryLayout<CFString>.size), uidPtr, &size, &id)
        }
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    /// The system's default input or output device.
    static func defaultDeviceUID(input: Bool) -> String? {
        var addr = address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr
        else { return nil }
        return string(id, kAudioDevicePropertyDeviceUID)
    }

    /// Points an engine I/O unit (input or output node) at a device. The engine must be stopped.
    @discardableResult
    static func setDevice(uid: String, on unit: AudioUnit) -> OSStatus {
        guard var id = deviceID(uid: uid) else { return kAudioHardwareBadDeviceError }
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &id, UInt32(MemoryLayout<AudioDeviceID>.size))
    }

    private static func channels(_ id: AudioDeviceID, input: Bool) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration,
                           input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
    #endif
}

/// An input the user can pick: an interface's UID (macOS) or an iOS input port's UID.
struct InputInterface: Identifiable, Hashable {
    let id: String
    let name: String
}
