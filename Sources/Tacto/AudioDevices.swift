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
    var isActive: Bool {
        switch self {
        case .always: true
        case .off: false
        case .automatic: AudioDevices.defaultOutput().map(AudioDevices.isHeadphones) ?? false
        }
    }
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

    private static func uint32(_ object: AudioObjectID, _ address: inout AudioObjectPropertyAddress) -> UInt32? {
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
