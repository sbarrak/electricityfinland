import SwiftUI

struct PriceRow: Identifiable {
    let id: Date
    let end: Date
    let spot: Double?, total: Double?, wind: Double?, temp: Double?, windMS: Double?, weather: String
    let status: String   // past / fixed / estimate
}

struct GridTableView: View {
    @EnvironmentObject var store: PriceStore
    let range: ClosedRange<Date>
    @State private var zoom = 2   // index into steps
    @State private var selection = Set<Date>()
    @State private var exportURL: URL?
    @State private var done: String?

    static let steps: [(String, TimeInterval)] = [("15 min", 900), ("30 min", 1800), ("1 h", 3600), ("2 h", 7200), ("3 h", 10800),
                                                  ("6 h", 21600), ("12 h", 43200), ("1 day", 86400), ("1 week", 604800)]
    var step: TimeInterval { Self.steps[zoom].1 }

    var rows: [PriceRow] {
        let pts = store.points(from: range.lowerBound, to: range.upperBound)
        var groups: [Int: [PricePoint]] = [:]
        let cal = Finland.calendar
        for p in pts {
            let key: Int
            if step >= 86400 { let day = cal.startOfDay(for: p.date); key = Int((step == 604800 ? cal.dateInterval(of: .weekOfYear, for: p.date)!.start : day).timeIntervalSince1970) }
            else { key = Int(floor(p.date.timeIntervalSince1970 / step) * step) }
            groups[key, default: []].append(p)
        }
        var s = store.settings
        s.totalCost = false; s.includeVAT = false
        return groups.keys.sorted().map { k in
            let g = groups[k]!, d = Date(timeIntervalSince1970: Double(k))
            func avg(_ f: (PricePoint) -> Double) -> Double { g.map(f).reduce(0, +) / Double(g.count) }
            let hrs = Set(g.map { WeatherAPI.hourFloor($0.date) })
            let wx = hrs.compactMap { store.weatherAt($0) }, mw = hrs.compactMap { store.windMWAt($0) }
            let kinds = Set(g.map { $0.isForecast ? "estimate" : ($0.date > Date() ? "fixed" : "past") })
            return PriceRow(id: d, end: d.addingTimeInterval(step), spot: avg { s.value($0.date, spot: $0.spot) }, total: avg { store.price($0) },
                           wind: mw.isEmpty ? nil : mw.reduce(0, +) / Double(mw.count),
                           temp: wx.isEmpty ? nil : wx.map(\.temp).reduce(0, +) / Double(wx.count),
                           windMS: wx.isEmpty ? nil : wx.map(\.wind).reduce(0, +) / Double(wx.count),
                           weather: wx.first?.words ?? "", status: kinds.contains("estimate") ? "estimate" : kinds.contains("fixed") ? "fixed" : "past")
        }
    }

    static let header = ["Date and time", "Spot c/kWh", "Total c/kWh", "Wind MW", "Temp °C", "Wind m/s", "Weather", "Status"]
    func cells(_ r: PriceRow) -> [String] {
        [dayTime(r.id), r.spot.map(fmt) ?? "", r.total.map(fmt) ?? "", r.wind.map { String(format: "%.0f", $0) } ?? "",
         r.temp.map { String(format: "%.1f", $0) } ?? "", r.windMS.map { String(format: "%.1f", $0) } ?? "", r.weather, r.status]
    }
    func chosen(_ all: [PriceRow]) -> [PriceRow] { selection.isEmpty ? all : all.filter { selection.contains($0.id) } }

    func export(_ all: [PriceRow], xlsx: Bool) {
        let tbl = chosen(all).map(cells)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(xlsx ? "electricity-prices.xlsx" : "electricity-prices.csv")
        do {
            if xlsx { try TableExport.xlsx(Self.header, tbl).write(to: url) }
            else { try TableExport.csv(Self.header, tbl).write(to: url, atomically: true, encoding: .utf8) }
            exportURL = url
        } catch { done = "Export failed: \(error.localizedDescription)" }
    }

    func copy(_ all: [PriceRow]) {
        let text = TableExport.tsv(Self.header, chosen(all).map(cells))
        #if os(macOS)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        done = "Copied \(chosen(all).count) rows"
    }

    func rowColor(_ r: PriceRow) -> Color {
        r.status == "fixed" ? Palette.fixedFuture.opacity(0.14) : r.status == "estimate" ? Color.gray.opacity(0.14) : .clear
    }
    func limitColor(_ v: Double?) -> Color {
        guard let v else { return .primary }
        return v >= store.settings.highLimit ? .red : v <= store.settings.lowLimit ? .green : .primary
    }

    var body: some View {
        let all = rows
        VStack(spacing: 6) {
            HStack {
                Picker("Row", selection: $zoom) { ForEach(0..<Self.steps.count, id: \.self) { Text(Self.steps[$0].0).tag($0) } }
                Spacer()
                Button("Copy") { copy(all) }
                Menu("Export") {
                    Button("CSV") { export(all, xlsx: false) }
                    Button("Excel (.xlsx)") { export(all, xlsx: true) }
                }
                if !selection.isEmpty { Button("Deselect") { selection = [] } }
            }.padding(.horizontal).font(.footnote)
            if let u = exportURL { ShareLink(item: u) { Label("Share \(u.lastPathComponent)", systemImage: "square.and.arrow.up") }.font(.footnote) }
            if let d = done { Text(d).font(.caption).foregroundStyle(.secondary) }
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(all) { r in
                            HStack(spacing: 8) {
                                ForEach(Array(cells(r).enumerated()), id: \.offset) { i, c in
                                    Text(c).frame(width: Self.widths[i], alignment: i == 0 || i >= 6 ? .leading : .trailing)
                                        .foregroundStyle(i == 2 ? limitColor(r.total) : i == 1 ? limitColor(r.spot) : (i == 4 && (r.temp ?? 1) <= 0 ? Color.blue : .primary))
                                        .italic(r.status == "estimate")
                                }
                            }
                            .font(.system(.caption, design: .monospaced)).padding(.vertical, 3).padding(.horizontal, 6)
                            .background(selection.contains(r.id) ? Color.accentColor.opacity(0.25) : rowColor(r))
                            .onTapGesture { if selection.contains(r.id) { selection.remove(r.id) } else { selection.insert(r.id) } }
                        }
                    } header: {
                        HStack(spacing: 8) {
                            ForEach(Array(Self.header.enumerated()), id: \.offset) { i, h in
                                Text(h).frame(width: Self.widths[i], alignment: i == 0 || i >= 6 ? .leading : .trailing)
                            }
                        }.font(.caption.bold()).padding(6).background(.bar)
                    }
                }
            }
            Text("Tap rows to select, then Copy or Export (the whole period when nothing is selected). Violet rows = fixed future price, grey italic = estimate.")
                .font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
        }
    }
    static let widths: [CGFloat] = [110, 80, 80, 68, 66, 66, 100, 70]
}
