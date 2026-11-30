import Charts
import SwiftUI

struct StatsView: View {
    let store: StatsStore

    var body: some View {
        TimelineView(.everyMinute) { _ in
            Form {
                Section("Actividad") {
                    summary("Hoy", stats: store.today)
                    summary("Total", stats: store.total)
                        .help("Actividad de los últimos 90 días.")
                    LabeledContent("Switch favorito", value: favoriteTitle)
                }

                Section("Pulsaciones de los últimos 7 días") {
                    Chart {
                        ForEach(store.lastDays(7), id: \.day) { entry in
                            BarMark(x: .value("Día", entry.day, unit: .day),
                                    y: .value("Pulsaciones", entry.stats.keys))
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                        }
                    }
                    .frame(height: 150)
                    .padding(.vertical, 8)
                }
            }
            .formStyle(.grouped)
        }
    }

    private var favoriteTitle: String {
        guard let pack = store.favoritePack else { return "—" }
        return PackCatalog.info(pack)?.title ?? pack
    }

    private func summary(_ title: String, stats: DayStats) -> some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(stats.keys.formatted()) pulsaciones")
                Text("\(stats.clicks.formatted()) clics · \(stats.dings.formatted()) campanillas · \(stats.scrolls.formatted()) ticks de scroll")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } label: {
            Text(title)
        }
    }
}
