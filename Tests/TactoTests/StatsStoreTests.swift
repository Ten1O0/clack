import Foundation
import Testing
@testable import Tacto

@MainActor
@Test func statsAggregatePerDayAndNeverStoreKeys() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "stats.json")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Madrid"))
    let beforeMidnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 59)))
    var now = beforeMidnight
    let store = StatsStore(url: url, now: { now }, calendar: calendar)

    store.record(.key, pack: "cream")
    store.record(.key, pack: "cream")
    store.record(.click, pack: "topre")
    store.record(.ding, pack: "topre")
    store.record(.scroll, pack: "topre")
    #expect(store.today == DayStats(keys: 2, clicks: 1, dings: 1, scrolls: 1, byPack: ["cream": 2]))

    now = beforeMidnight.addingTimeInterval(120)
    store.record(.key, pack: "topre")
    #expect(store.today == DayStats(keys: 1, byPack: ["topre": 1]))
    #expect(store.total == DayStats(keys: 3, clicks: 1, dings: 1, scrolls: 1, byPack: ["cream": 2, "topre": 1]))
    #expect(store.favoritePack == "cream")
    #expect(store.lastDays(3).map(\.stats.keys) == [0, 2, 1])

    try store.flush()
    let json = try String(contentsOf: url, encoding: .utf8)
    #expect(json.contains("\"2026-11-30\"") && json.contains("\"2026-12-01\""))
    #expect(!json.contains("keyCode"))
    #expect(StatsStore(url: url, now: { now }, calendar: calendar).total == store.total)

    now = try #require(calendar.date(byAdding: .day, value: 90, to: now))
    store.record(.key, pack: "cream")
    #expect(store.lastDays(200).count == 90)
    #expect(store.total == DayStats(keys: 1, byPack: ["cream": 1]))
    try store.flush()
    let prunedJSON = try String(contentsOf: url, encoding: .utf8)
    #expect(!prunedJSON.contains("\"2026-11-30\"") && !prunedJSON.contains("\"2026-12-01\""))
}
