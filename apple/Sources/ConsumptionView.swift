import SwiftUI
import Charts
import UniformTypeIdentifiers

struct ConsumptionView: View {
    @EnvironmentObject var store: PriceStore
    let range: ClosedRange<Date>
    @State private var importing = false
    @State private var message: String?
    @State private var selected: Date?

    /// The reading interval, from the spacing of the readings.
    var interval: Double {
        let ts = store.consumption.keys.sorted().prefix(200)
        let d = zip(ts, ts.dropFirst()).map { Double($1 - $0) }.filter { $0 > 0 }
        return d.min() ?? 3600
    }

    struct Reading: Identifiable { let id: Date; let end: Date; let kwh: Double; let price: Double }

    var readings: [Reading] {
        let a = Int(range.lowerBound.timeIntervalSince1970), b = Int(range.upperBound.timeIntervalSince1970), iv = interval
        let pts = store.points(from: range.lowerBound.addingTimeInterval(-3600), to: range.upperBound)
        var byTs: [Int: Double] = [:], byHour: [Int: [Double]] = [:]
        for p in pts { let v = store.price(p); byTs[Int(p.date.timeIntervalSince1970)] = v; byHour[Int(WeatherAPI.hourFloor(p.date).timeIntervalSince1970), default: []].append(v) }
        return store.consumption.filter { $0.key >= a && $0.key < b }.sorted { $0.key < $1.key }.compactMap { t, k in
            let hourAvg = byHour[t / 3600 * 3600].map { $0.reduce(0, +) / Double($0.count) }
            guard let price = (iv >= 3600 ? hourAvg : (byTs[t] ?? hourAvg)) else { return nil }   // an hourly reading uses the average of its 15-min prices
            let d = Date(timeIntervalSince1970: Double(t))
            return Reading(id: d, end: d.addingTimeInterval(iv), kwh: k, price: price)
        }
    }

    var body: some View {
        let rs = readings
        let kwh = rs.map(\.kwh).reduce(0, +), cost = rs.map { $0.kwh * $0.price }.reduce(0, +) / 100
        let paid = kwh > 0 ? cost * 100 / kwh : 0
        let plain = rs.isEmpty ? 0 : rs.map(\.price).reduce(0, +) / Double(rs.count)
        let days = range.upperBound.timeIntervalSince(range.lowerBound) / 86400
        let bucket = Bucket.forDays(days)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button { importing = true } label: { Label("Import consumption", systemImage: "square.and.arrow.down") }.buttonStyle(.borderedProminent)
                    if !store.consumption.isEmpty { Button("Delete imported", role: .destructive) { store.clearConsumption(); message = "Imported consumption deleted" } }
                }
                if let m = message { Text(m).font(.footnote).foregroundStyle(.secondary) }
                if store.consumption.isEmpty {
                    Text("Import your hourly or 15-minute consumption. Oomi: OmaOomi → Kulutus → Lataa (.xls), then save it as .xlsx. Any company: download CSV from Fingrid's Oma Datahub (oma.datahub.fi). The data stays on this device.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if rs.isEmpty {
                    Text("No imported readings in this period.").foregroundStyle(.secondary)
                } else {
                    Chart(grouped(rs, bucket: bucket)) { g in
                        BarMark(xStart: .value("Start", g.start), xEnd: .value("End", g.end), y: .value("kWh", g.kwh)).foregroundStyle(.purple)
                    }
                    .chartXScale(domain: range).chartYAxisLabel("kWh").frame(height: 220)
                    Chart(grouped(rs, bucket: bucket)) { g in
                        LineMark(x: .value("Time", g.start), y: .value("c/kWh", g.avgPrice)).foregroundStyle(.blue)
                    }
                    .chartXScale(domain: range).chartYAxisLabel("c/kWh").frame(height: 90)
                    VStack(alignment: .leading, spacing: 4) {
                        stat("Used", String(format: "%.1f kWh", kwh))
                        stat("Cost", String(format: "%.2f €", cost))
                        stat("Average price you paid", "\(fmt(paid)) c/kWh")
                        stat("Plain average price", "\(fmt(plain)) c/kWh")
                        stat(paid <= plain ? "Timing saved" : "Timing cost", String(format: "%.2f €", abs(plain - paid) * kwh / 100))
                    }
                    .padding().frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                    Text("Cost = kWh × the price of each reading, with your Costs settings and the basis above. The saving compares what you paid with the plain average price.").font(.caption).foregroundStyle(.secondary)
                }
            }.padding()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText, .text, UTType(filenameExtension: "xlsx") ?? .data, .data]) { res in
            do {
                let url = try res.get()
                let ok = url.startAccessingSecurityScopedResource(); defer { if ok { url.stopAccessingSecurityScopedResource() } }
                let r = try ConsumptionImport.parse(try Data(contentsOf: url), fileName: url.lastPathComponent)
                store.importConsumption(r)
                message = "Imported \(r.count) readings, \(String(format: "%.0f", r.values.reduce(0, +))) kWh."
            } catch { message = error.localizedDescription }
        }
    }

    func stat(_ n: String, _ v: String) -> some View { HStack { Text(n); Spacer(); Text(v).bold() } }

    struct Group: Identifiable { let start: Date; let end: Date; let kwh: Double; let avgPrice: Double; var id: Date { start } }
    func grouped(_ rs: [Reading], bucket: Bucket) -> [Group] {
        if bucket == .raw { return rs.map { Group(start: $0.id, end: $0.end, kwh: $0.kwh, avgPrice: $0.price) } }
        var g: [Date: [Reading]] = [:], spans: [Date: DateInterval] = [:]
        for r in rs { let iv = bucket.interval(of: r.id); g[iv.start, default: []].append(r); spans[iv.start] = iv }
        return g.keys.sorted().map { k in
            let x = g[k]!, kwh = x.map(\.kwh).reduce(0, +)
            return Group(start: k, end: spans[k]!.end, kwh: kwh, avgPrice: kwh > 0 ? x.map { $0.kwh * $0.price }.reduce(0, +) / kwh : 0)
        }
    }
}
