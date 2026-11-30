import Foundation
import Observation

enum StatKind {
    case key, click, ding, scroll
}

struct DayStats: Codable, Equatable {
    var keys = 0
    var clicks = 0
    var dings = 0
    var scrolls = 0
    var byPack: [String: Int] = [:]

    mutating func add(_ day: DayStats) {
        keys += day.keys
        clicks += day.clicks
        dings += day.dings
        scrolls += day.scrolls
        for (pack, count) in day.byPack {
            byPack[pack, default: 0] += count
        }
    }
}

@MainActor
@Observable
final class StatsStore {
    private struct Archive: Codable {
        var days: [String: DayStats]
    }

    private static let retentionDays = 90
    private let url: URL
    private let now: () -> Date
    private let calendar: Calendar
    private let dateFormat: Date.ISO8601FormatStyle
    private var days: [String: DayStats]
    @ObservationIgnored private var needsFlush = false

    init(url: URL, now: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
        self.url = url
        self.now = now
        self.calendar = calendar
        self.dateFormat = Date.ISO8601FormatStyle(timeZone: calendar.timeZone)
            .year().month().day().dateSeparator(.dash)
        let data = try? Data(contentsOf: url)
        days = data.flatMap { try? JSONDecoder().decode(Archive.self, from: $0) }?.days ?? [:]
    }

    func record(_ kind: StatKind, pack: String?) {
        let day = dateFormat.format(now())
        var stats = days[day] ?? DayStats()
        switch kind {
        case .key:
            stats.keys += 1
            if let pack { stats.byPack[pack, default: 0] += 1 }
        case .click:
            stats.clicks += 1
        case .ding:
            stats.dings += 1
        case .scroll:
            stats.scrolls += 1
        }
        days[day] = stats
        needsFlush = true
    }

    var today: DayStats {
        days[dateFormat.format(now())] ?? DayStats()
    }

    func lastDays(_ n: Int) -> [(day: Date, stats: DayStats)] {
        let count = min(max(n, 0), Self.retentionDays)
        let today = calendar.startOfDay(for: now())
        return (0..<count).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return (day: day, stats: days[dateFormat.format(day)] ?? DayStats())
        }
    }

    var total: DayStats {
        let date = now()
        let firstDay = cutoffKey(for: date)
        let lastDay = dateFormat.format(date)
        return days.reduce(into: DayStats()) { total, entry in
            if entry.key >= firstDay, entry.key <= lastDay {
                total.add(entry.value)
            }
        }
    }

    var favoritePack: String? {
        total.byPack.max { lhs, rhs in
            if lhs.value == rhs.value { return lhs.key > rhs.key }
            return lhs.value < rhs.value
        }?.key
    }

    func flush() throws {
        let firstDay = cutoffKey(for: now())
        if days.keys.contains(where: { $0 < firstDay }) {
            days = days.filter { $0.key >= firstDay }
            needsFlush = true
        }
        guard needsFlush else { return }

        let data = try JSONEncoder().encode(Archive(days: days))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        needsFlush = false
    }

    private func cutoffKey(for date: Date) -> String {
        let cutoff = calendar.date(byAdding: .day, value: 1 - Self.retentionDays, to: date) ?? date
        return dateFormat.format(cutoff)
    }
}
