import AVFAudio
import Foundation
import Testing
@testable import Tacto

private var recordings: URL { PackCatalog.root }
private var format: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)! }

private func folderSize(_ folder: URL) throws -> Int {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
    guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else {
        throw CocoaError(.fileReadUnknown)
    }
    var total = 0
    for case let url as URL in files {
        let values = try url.resourceValues(forKeys: keys)
        if values.isRegularFile == true { total += values.fileSize ?? 0 }
    }
    return total
}

@Test func mechvibesPacksHavePerKeyPresses() throws {
    for id in ["mxblack", "mxblue", "mxbrownpbt", "mxred", "crystalpurple", "oreo", "toprepurple"] {
        let pack = try #require(SoundPack(folder: recordings.appending(path: id), format: format))
        let a = try #require(pack.buffers(keyCode: 0, stroke: .down).first)
        let l = try #require(pack.buffers(keyCode: 37, stroke: .down).first)
        #expect(a !== l)
        // Packs without real releases ship no release samples at all.
        #expect(pack.buffers(keyCode: 0, stroke: .up).isEmpty == !pack.info.releases)
    }
    #expect(PackCatalog.bundled.count == 15)
    #expect(try folderSize(recordings) <= 40_000_000)
}
