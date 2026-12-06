import WidgetKit
import SwiftUI
import Charts

struct PriceEntry: TimelineEntry {
    let date: Date
    let now: Double?
    let bars: [(date: Date, value: Double)]
    let high: Double, low: Double
    let cheapest: Date?
}

enum WidgetData {
    static let group = "group.fi.electricityfinland"

    /// The app's cost settings, shared through an App Group when the app has that capability; otherwise the standard costs.
    static var settings: CostSettings {
        if let d = UserDefaults(suiteName: group)?.data(forKey: "settings"), let s = try? JSONDecoder().decode(CostSettings.self, from: d) { return s }
        return CostSettings()
    }

    static func fetch() async -> [(Date, Double)] {
        guard let url = URL(string: "https://api.spot-hinta.fi/TodayAndDayForward?priceResolution=15"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        return arr.compactMap { x in
            guard let t = (x["DateTime"] as? String).flatMap(iso.date(from:)), let p = x["PriceNoTax"] as? Double else { return nil }
            return (t, p * 100)
        }.sorted { $0.0 < $1.0 }
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> PriceEntry {
        let now = Date()
        return PriceEntry(date: now, now: 8.4, bars: (0..<24).map { (now.addingTimeInterval(Double($0) * 3600), 4 + 6 * abs(sin(Double($0) / 4))) }, high: 20, low: 2, cheapest: now.addingTimeInterval(7200))
    }
    func getSnapshot(in context: Context, completion: @escaping (PriceEntry) -> Void) { completion(placeholder(in: context)) }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PriceEntry>) -> Void) {
        Task {
            let s = WidgetData.settings
            let rows = await WidgetData.fetch().map { ($0.0, s.value($0.0, spot: $0.1)) }
            let now = Date()
            let step: TimeInterval = 900
            var entries: [PriceEntry] = []
            let future = rows.filter { $0.0 >= now.addingTimeInterval(-3600) }
            let slots = rows.filter { $0.0 > now.addingTimeInterval(-step) }.prefix(96)
            for (t, _) in slots {
                let ahead = future.filter { $0.0 >= t }
                let current = rows.last { $0.0 <= t }?.1
                let cheap = ahead.dropFirst().min { $0.1 < $1.1 }?.0
                entries.append(PriceEntry(date: max(t, now), now: current, bars: Array(ahead.prefix(48)).map { ($0.0, $0.1) }, high: s.highLimit, low: s.lowLimit, cheapest: cheap))
            }
            if entries.isEmpty { entries = [PriceEntry(date: now, now: nil, bars: [], high: s.highLimit, low: s.lowLimit, cheapest: nil)] }
            // new prices are out at 14:15: look again soon after, otherwise in an hour
            completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(entries.count < 8 ? 900 : 3600))))
        }
    }
}

func color(_ v: Double, _ e: PriceEntry) -> Color { v >= e.high ? .red : v <= e.low ? .green : .primary }
func shortTime(_ d: Date) -> String { let f = DateFormatter(); f.timeZone = Finland.tz; f.dateFormat = "HH:mm"; return f.string(from: d) }

struct PriceWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: PriceEntry
    var body: some View {
        switch family {
        #if os(iOS)
        case .accessoryInline: Text(entry.now.map { String(format: "⚡ %.2f c/kWh", $0) } ?? "⚡ –")
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text(entry.now.map { String(format: "%.2f c/kWh", $0) } ?? "–").font(.headline)
                if let c = entry.cheapest { Text("Cheapest ahead \(shortTime(c))").font(.caption) }
            }
        case .accessoryCircular: Text(entry.now.map { String(format: "%.1f", $0) } ?? "–").font(.headline)
        #endif
        case .systemMedium:
            HStack {
                small
                Chart(entry.bars, id: \.date) { b in
                    BarMark(x: .value("t", b.date, unit: .minute), y: .value("c", b.value)).foregroundStyle(color(b.value, entry) == .primary ? Color.accentColor : color(b.value, entry))
                }.chartXAxis(.hidden)
            }
        default: small
        }
    }
    var small: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Price now").font(.caption).foregroundStyle(.secondary)
            Text(entry.now.map { String(format: "%.2f", $0) } ?? "–").font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(entry.now.map { color($0, entry) } ?? .primary)
            Text("c/kWh").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 2)
            if let c = entry.cheapest { Text("Cheapest ahead").font(.caption2).foregroundStyle(.secondary); Text(shortTime(c)).font(.callout.bold()) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PriceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PriceWidget", provider: Provider()) { entry in
            if #available(iOS 17.0, macOS 14.0, *) { PriceWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget) }
            else { PriceWidgetView(entry: entry).padding() }
        }
        .configurationDisplayName("Electricity price")
        .description("The price now and the cheapest hour ahead.")
        #if os(iOS)
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryRectangular, .accessoryCircular])
        #else
        .supportedFamilies([.systemSmall, .systemMedium])
        #endif
    }
}

@main
struct PriceWidgets: WidgetBundle { var body: some Widget { PriceWidget() } }
