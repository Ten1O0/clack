import AVFAudio
import Foundation

/// Metadata of a sound pack, read from `Recordings/<id>/pack.json`.
struct PackInfo: Codable, Hashable, Identifiable, Sendable {
    let id, title, detail, color, credit: String
    let order: Int
    let releases: Bool
}

enum PackCatalog {
    static let fallback = "cream"

    /// Format of every bundled sample once loaded: mono, 48 kHz, 32-bit float.
    static var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)! }

    /// Folder that holds one subfolder per bundled pack.
    static let root: URL = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        return (bundle.resourceURL ?? bundle.bundleURL).appendingPathComponent("Recordings", isDirectory: true)
    }()

    /// Bundled packs sorted by `order`.
    static let bundled: [PackInfo] = {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        return folders
            .compactMap { folder in readInfo(in: folder) }
            .sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }()

    private static let legacy = ["linear": "cream", "tactile": "mxbrown", "clicky": "boxnavy", "deep": "blackink"]

    static func info(_ id: String) -> PackInfo? {
        bundled.first { $0.id == id }
    }

    /// Turns a saved profile into a pack that exists: synthetic profiles map to their recorded
    /// counterpart, and unknown or missing ids fall back to `cream`.
    static func migrate(_ saved: String?) -> String {
        guard let saved else { return fallback }
        let id = legacy[saved] ?? saved
        return info(id) != nil ? id : fallback
    }

    /// `pack.json` of `folder`, only when its id matches the folder name.
    static func readInfo(in folder: URL) -> PackInfo? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("pack.json")),
              let info = try? JSONDecoder().decode(PackInfo.self, from: data),
              info.id == folder.lastPathComponent else { return nil }
        return info
    }
}

/// Recorded samples of one pack, resolved per key.
///
/// Files are named `<down|up>-<name>-<n>.wav`, where `name` is a `KeyPosition.code`, a
/// category (`space`, `enter`, `delete`, `modifier`), a physical row (`row0`…`row5`) or
/// `standard`, and `n` numbers the variants. A pack names its Space, Return and Delete keys
/// either by code or by category, never both: on a case-insensitive volume `down-Space-0.wav`
/// and `down-space-0.wav` are the same file.
///
/// Every file is held in the pitches of `SampleVariants.cents`, original first.
struct SoundPack {
    let info: PackInfo
    private let samples: [Stroke: [String: [AVAudioPCMBuffer]]]
    private let rows: [Stroke: [Int]]

    init?(folder: URL, format: AVAudioFormat) {
        guard let info = PackCatalog.readInfo(in: folder),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return nil }

        var indexed: [Stroke: [String: [(Int, AVAudioPCMBuffer)]]] = [:]
        for url in files where url.pathExtension == "wav" {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
            guard parts.count >= 3, let variant = Int(parts[parts.count - 1]) else { continue }
            guard let stroke = Stroke(name: String(parts[0])) else { continue }
            let name = parts[1..<(parts.count - 1)].joined(separator: "-")
            guard let buffer = readSample(url, format: format) else { continue }
            indexed[stroke, default: [:]][name, default: []].append((variant, buffer))
        }
        let samples = indexed.mapValues { names in
            names.mapValues { variants in
                variants.sorted { $0.0 < $1.0 }.flatMap { SampleVariants.expand($0.1) }
            }
        }
        guard !samples.isEmpty else { return nil }

        self.info = info
        self.samples = samples
        rows = samples.mapValues { names in
            names.keys.compactMap { name in
                name.hasPrefix("row") ? Int(name.dropFirst(3)) : nil
            }.sorted()
        }
    }

    /// Variants for a key (each file followed by its pitch variants), from the most specific
    /// sample available: exact key → category →
    /// physical row (nearest one present) → `standard`. Keys without a known position (system
    /// keys such as Mission Control) are treated as row 0. Empty when the pack has none.
    func buffers(keyCode: UInt16, stroke: Stroke) -> [AVAudioPCMBuffer] {
        guard let names = samples[stroke] else { return [] }
        let position = KeyLayout.position(for: keyCode)
        if let code = position?.code, let exact = names[code] { return exact }
        let category = SoundKey(keyCode: keyCode)
        if category != .standard, let shared = names[category.rawValue] { return shared }
        if let nearest = nearestRow(to: position?.row ?? 0, stroke: stroke),
           let buffers = names["row\(nearest)"] {
            return buffers
        }
        return names["standard"] ?? []
    }

    /// Closest available row; on a tie the upper row (lower number) wins.
    private func nearestRow(to row: Int, stroke: Stroke) -> Int? {
        rows[stroke]?.min { (abs($0 - row), $0) < (abs($1 - row), $1) }
    }
}

/// Recorded mouse clicks, scroll ticks and the typewriter bell, from `Recordings/extras/`
/// (no `pack.json`, so it is never listed as a pack).
///
/// Files are named `click-<primary|secondary>-<down|up>-<n>.wav`, `scroll-<n>.wav` and
/// `ding-0.wav`. Clicks and scroll ticks are held in the pitches of `SampleVariants.cents`;
/// the bell is kept as recorded.
struct ExtrasPack {
    let scroll: [AVAudioPCMBuffer]
    let ding: AVAudioPCMBuffer?
    private let clickSamples: [ClickKey: [AVAudioPCMBuffer]]

    init?(folder: URL, format: AVAudioFormat) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return nil }

        var clicks: [ClickKey: [(Int, AVAudioPCMBuffer)]] = [:]
        var scroll: [(Int, AVAudioPCMBuffer)] = []
        var ding: AVAudioPCMBuffer?
        for url in files where url.pathExtension == "wav" {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-").map(String.init)
            guard let variant = parts.last.flatMap({ Int($0) }) else { continue }
            let name = parts.dropLast()
            if name.count == 3, name.first == "click", let stroke = Stroke(name: name.last ?? "") {
                let button = name[name.startIndex + 1]
                guard button == "primary" || button == "secondary",
                      let buffer = readSample(url, format: format) else { continue }
                clicks[ClickKey(primary: button == "primary", stroke: stroke), default: []].append((variant, buffer))
            } else if name == ["scroll"] {
                if let buffer = readSample(url, format: format) { scroll.append((variant, buffer)) }
            } else if name == ["ding"], variant == 0 {
                ding = readSample(url, format: format)
            }
        }
        let expand = { (variants: [(Int, AVAudioPCMBuffer)]) in
            variants.sorted { $0.0 < $1.0 }.flatMap { SampleVariants.expand($0.1) }
        }
        clickSamples = clicks.mapValues(expand)
        self.scroll = expand(scroll)
        self.ding = ding
        guard !clickSamples.isEmpty || !self.scroll.isEmpty || ding != nil else { return nil }
    }

    /// Variants of one mouse button and stroke (each file followed by its pitch variants).
    /// Empty when the folder has none.
    func clicks(primary: Bool, stroke: Stroke) -> [AVAudioPCMBuffer] {
        clickSamples[ClickKey(primary: primary, stroke: stroke)] ?? []
    }

    private struct ClickKey: Hashable {
        let primary: Bool
        let stroke: Stroke
    }
}

/// A mono sample in `format`, at most one second long.
private func readSample(_ url: URL, format: AVAudioFormat) -> AVAudioPCMBuffer? {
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

/// Loads packs on demand. Keeps the selected pack and at most one other (the last one
/// previewed) in memory.
@MainActor
final class SoundBank {
    let format: AVAudioFormat
    /// Clicks, scroll ticks and bell, loaded once. `nil` without an `extras` folder: clicks
    /// are then silent.
    let extras: ExtrasPack?
    var selected: String = PackCatalog.fallback {
        didSet { prune() }
    }

    private var loaded: [String: SoundPack] = [:]
    private var failed: Set<String> = []
    private var recent: String?

    init(format: AVAudioFormat) {
        self.format = format
        extras = ExtrasPack(folder: PackCatalog.root.appendingPathComponent("extras", isDirectory: true), format: format)
    }

    func pack(_ id: String) -> SoundPack? {
        if id != selected { recent = id }
        if let pack = loaded[id] { return pack }
        guard !failed.contains(id) else { return nil }
        guard PackCatalog.info(id) != nil,
              let pack = SoundPack(folder: PackCatalog.root.appendingPathComponent(id, isDirectory: true), format: format)
        else {
            failed.insert(id)
            return nil
        }
        loaded[id] = pack
        prune()
        return pack
    }

    private func prune() {
        loaded = loaded.filter { $0.key == selected || $0.key == recent }
    }
}
