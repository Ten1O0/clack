import CoreAudio

/// Where keyboard sounds are placed: plain stereo, or 3D (HRTF) around the listener.
enum SpatialMode: String, CaseIterable {
    /// 3D only while the default output is headphones.
    case automatic
    case always
    case off

    var title: String {
        switch self {
        case .automatic: "Automático"
        case .always: "Siempre"
        case .off: "Nunca"
        }
    }

    /// Whether the audio graph should be spatial with the current default output.
    var isActive: Bool { isActive(output: AudioDevices.defaultOutput()) }

    /// Whether the audio graph should be spatial when it plays through `output`.
    func isActive(output: AudioDeviceID?) -> Bool {
        switch self {
        case .always: true
        case .off: false
        case .automatic: output.map(AudioDevices.isHeadphones) ?? false
        }
    }
}

/// An audio device with output channels.
struct OutputDevice: Identifiable, Hashable, Sendable {
    let id: AudioDeviceID
    /// Persistent identifier: unlike `id`, it survives reconnections and restarts.
    let uid: String
    let name: String
}

/// Output I/O buffer size: smaller buffers mean less delay between a key press and its sound.
enum LatencyBuffer {
    /// 256 frames is about 5 ms at 48 kHz.
    static let preferred: UInt32 = 256

    /// `frames` limited to what the device accepts; unchanged when the range is unknown.
    static func clamp(_ frames: UInt32, to range: ClosedRange<UInt32>?) -> UInt32 {
        guard let range else { return frames }
        return min(max(frames, range.lowerBound), range.upperBound)
    }
}

/// Calls back on the main actor whenever an audio device is connected or removed.
@MainActor
final class DeviceListObserver {
    private var listener: AudioObjectPropertyListenerBlock?
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    func start(_ onChange: @escaping @MainActor () -> Void) {
        guard listener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { onChange() }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block) == noErr {
            listener = block
        }
    }

    func stop() {
        guard let listener else { return }
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        self.listener = nil
    }
}

enum AudioDevices {
    static func defaultOutput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard let id = uint32(AudioObjectID(kAudioObjectSystemObject), &address),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// Bluetooth (classic or LE) outputs, and outputs whose current data source is
    /// headphones (`'hdpn'`, the built-in jack).
    static func isHeadphones(_ id: AudioDeviceID) -> Bool {
        var transport = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if let type = uint32(id, &transport),
           type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE {
            return true
        }
        var source = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        return uint32(id, &source) == headphonesDataSource
    }

    /// Connected devices that can play sound, sorted by name.
    static func outputs() -> [OutputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard outputChannels(id) > 0,
                  let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.isEmpty,
                  let name = string(id, kAudioObjectPropertyName), !name.isEmpty else { return nil }
            return OutputDevice(id: id, uid: uid, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The device saved as `uid` if it is connected; `nil` means "use the system output".
    static func resolve(uid: String?, in devices: [OutputDevice]) -> OutputDevice? {
        guard let uid else { return nil }
        return devices.first { $0.uid == uid }
    }

    /// I/O buffer sizes, in frames, that the device accepts.
    static func bufferFrameRange(_ id: AudioDeviceID) -> ClosedRange<UInt32>? {
        for scope in [kAudioDevicePropertyScopeOutput, kAudioObjectPropertyScopeGlobal] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyBufferFrameSizeRange,
                mScope: scope,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectHasProperty(id, &address) else { continue }
            var range = AudioValueRange()
            var size = UInt32(MemoryLayout<AudioValueRange>.size)
            guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &range) == noErr,
                  range.mMinimum.isFinite, range.mMaximum.isFinite,
                  range.mMinimum >= 1, range.mMaximum <= Double(UInt32.max) else { return nil }
            let lower = UInt32(range.mMinimum.rounded(.up)), upper = UInt32(range.mMaximum.rounded(.down))
            return lower <= upper ? lower...upper : nil
        }
        return nil
    }

    /// `'hdpn'` as a four-character code.
    private static let headphonesDataSource: UInt32 = 0x6864_706E

    private static func outputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, list) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(list).reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func uint32(_ object: AudioObjectID, _ address: inout AudioObjectPropertyAddress) -> UInt32? {
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
