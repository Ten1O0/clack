import AVFAudio
import Foundation

struct RecordedSoundLibrary {
    private struct SampleKey: Hashable {
        let profile: SwitchProfile
        let key: SoundKey
        let stroke: Stroke
    }

    private var samples: [SampleKey: [AVAudioPCMBuffer]] = [:]

    init(format: AVAudioFormat) {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let root = bundle.resourceURL?.appendingPathComponent("Recordings", isDirectory: true) else { return }

        for profile in SwitchProfile.allCases where profile.isRecorded {
            let folder = root.appendingPathComponent(profile.rawValue, isDirectory: true)
            guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            var pack: [String: AVAudioPCMBuffer] = [:]
            for url in files where url.pathExtension == "wav" {
                if let buffer = Self.readSample(url, format: format) {
                    pack[url.deletingPathExtension().lastPathComponent] = buffer
                }
            }
            for stroke in Stroke.allCases {
                let side = stroke == .down ? "down" : "up"
                let standard = Self.variants(in: pack, prefix: "\(side)-standard")
                for key in SoundKey.allCases where !key.isClick {
                    let variants = Self.variants(in: pack, prefix: "\(side)-\(key.rawValue)")
                    samples[SampleKey(profile: profile, key: key, stroke: stroke)] =
                        key == .modifier && variants.isEmpty ? standard : variants
                }
            }
        }
    }

    func buffers(_ profile: SwitchProfile, _ key: SoundKey, _ stroke: Stroke) -> [AVAudioPCMBuffer] {
        samples[SampleKey(profile: profile, key: key, stroke: stroke)] ?? []
    }

    private static func variants(in pack: [String: AVAudioPCMBuffer], prefix: String) -> [AVAudioPCMBuffer] {
        (0..<6).compactMap { pack["\(prefix)-\($0)"] }
    }

    private static func readSample(_ url: URL, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              file.length <= Int64(format.sampleRate), file.processingFormat == format,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else { return nil }
        do {
            try file.read(into: buffer)
            return buffer.frameLength > 0 ? buffer : nil
        } catch {
            return nil
        }
    }
}
