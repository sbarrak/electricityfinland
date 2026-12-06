import Foundation
import SwiftUI
import WidgetKit

struct PricePoint: Identifiable, Hashable {
    let date: Date
    let spot: Double        // c/kWh excl. VAT
    let isForecast: Bool
    var id: Date { date }
}

/// Everything that is kept on the device between runs.
struct Snapshot: Codable {
    var actual: [Int: Double] = [:]      // published spot prices, c/kWh excl. VAT, by Unix time
    var forecast: [Int: Double] = [:]    // estimates; an estimate is never replaced once the real price is published
    var wind: [Int: Double] = [:]        // wind power forecast, MW
    var windActual: [Int: Double] = [:]  // measured wind power (Fingrid), MW
    var consumption: [Int: Double] = [:] // imported kWh per metering interval
    var historyFrom: Int = 0             // oldest time already asked for from the history source
}

/// Fetches the same public sources as the web app's standalone mode (web/local.js).
@MainActor
final class PriceStore: ObservableObject {
    static let shared = PriceStore()
    @Published var points: [PricePoint] = []
    @Published var weather: [Date: WeatherHour] = [:]
    @Published var windMW: [Date: Double] = [:]
    @Published var windActualMW: [Date: Double] = [:]
    @Published var consumption: [Int: Double] = [:]
    @Published var loading = false
    @Published var error: String?
    @Published var updated: Date?
    @Published var historyStatus: String?

    @Published var place: Place {
        didSet {
            if let d = try? JSONEncoder().encode(place) { UserDefaults.standard.set(d, forKey: "place") }
            if place != oldValue { Task { await refreshWeather() } }
        }
    }
    @Published var alarms: AlarmSettings {
        didSet {
            if let d = try? JSONEncoder().encode(alarms) { UserDefaults.standard.set(d, forKey: "alarms") }
            Task { await applyAlarms() }
        }
    }
    @Published var settings: CostSettings {
        didSet {
            if let d = try? JSONEncoder().encode(settings) {
                UserDefaults.standard.set(d, forKey: "settings")
                UserDefaults(suiteName: "group.fi.electricityfinland")?.set(d, forKey: "settings")   // for the widget (needs the App Groups capability)
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }
    @Published var messages: MessageSettings {
        didSet { if let d = try? JSONEncoder().encode(messages) { UserDefaults.standard.set(d, forKey: "messages") } }
    }

    var fingridKey: String {
        get { UserDefaults.standard.string(forKey: "fingridKey") ?? "" }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "fingridKey") }
    }

    var snap = Snapshot()
    private var weatherLoadedFrom: Date?

    init() {
        if let d = UserDefaults.standard.data(forKey: "messages"), let m = try? JSONDecoder().decode(MessageSettings.self, from: d) {
            messages = m
        } else { messages = MessageSettings() }
        if let d = UserDefaults.standard.data(forKey: "place"), let p = try? JSONDecoder().decode(Place.self, from: d) { place = p } else { place = Place() }
        if let d = UserDefaults.standard.data(forKey: "alarms"), let a = try? JSONDecoder().decode(AlarmSettings.self, from: d) { alarms = a } else { alarms = AlarmSettings() }
        if let d = UserDefaults.standard.data(forKey: "settings"), let s = try? JSONDecoder().decode(CostSettings.self, from: d) { settings = s } else { settings = CostSettings() }
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Snapshot.self, from: d) { snap = s }
        applySnapshot()
    }

    // MARK: storage
    static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ElectricityFinland")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("data.json")
    }

    func save() {
        let s = snap, url = Self.file
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) } }
    }

    private func date(_ t: Int) -> Date { Date(timeIntervalSince1970: Double(t)) }

    /// Rebuild what the screens show from the stored data.
    func applySnapshot() {
        let last = snap.actual.keys.max() ?? 0
        var pts = snap.actual.map { PricePoint(date: date($0.key), spot: $0.value, isForecast: false) }
        pts += snap.forecast.filter { $0.key > last }.map { PricePoint(date: date($0.key), spot: $0.value, isForecast: true) }
        points = pts.sorted { $0.date < $1.date }
        windMW = Dictionary(uniqueKeysWithValues: snap.wind.map { (date($0.key), $0.value) })
        windActualMW = Dictionary(uniqueKeysWithValues: snap.windActual.map { (date($0.key), $0.value) })
        consumption = snap.consumption
    }

    /// Add rows from any source (public feeds or the self-hosted server). Estimates after the last published price only.
    func merge(actual: [Int: Double] = [:], forecast: [Int: Double] = [:], wind: [Int: Double] = [:], windActual: [Int: Double] = [:], allForecast: Bool = false) {
        snap.actual.merge(actual) { $1 }
        let last = snap.actual.keys.max() ?? 0
        for (t, v) in forecast where allForecast || t > last { snap.forecast[t] = v }
        snap.wind.merge(wind) { $1 }
        snap.windActual.merge(windActual) { $1 }
        prune()
        applySnapshot(); save()
    }

    private func prune() {   // estimates and wind are kept a year; published prices for good
        let cutoff = Int(Date().timeIntervalSince1970) - 372 * 86400
        snap.forecast = snap.forecast.filter { $0.key >= cutoff }
        snap.wind = snap.wind.filter { $0.key >= cutoff }
        snap.windActual = snap.windActual.filter { $0.key >= cutoff }
    }

    // MARK: network
    private let npf = "https://raw.githubusercontent.com/vividfog/nordpool-predict-fi/main/deploy/"
    private let iso = ISO8601DateFormatter()
    private let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private func parse(_ s: String) -> Date? { iso.date(from: s) ?? isoFrac.date(from: s) }
    private func exVat(_ v: Double) -> Double { v > 0 ? v / 1.255 : v }  // public feeds include VAT 25.5 %

    private func getJSON(_ url: String, headers: [String: String] = [:]) async throws -> Any {
        var req = URLRequest(url: URL(string: url)!)
        req.timeoutInterval = 25
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw URLError(.badServerResponse) }
        return try JSONSerialization.jsonObject(with: data)
    }

    func refresh() async {
        if Server.shared.enabled { await refreshFromServer(); return }
        loading = true; defer { loading = false }
        await refreshWeather()
        var actual: [Int: Double] = [:]
        do {
            let arr = try await getJSON("https://api.spot-hinta.fi/TodayAndDayForward?priceResolution=15") as? [[String: Any]] ?? []
            for x in arr { if let t = (x["DateTime"] as? String).flatMap(parse), let p = x["PriceNoTax"] as? Double { actual[Int(t.timeIntervalSince1970)] = p * 100 } }
        } catch {
            do {
                let o = try await getJSON("https://api.porssisahko.net/v2/latest-prices.json") as? [String: Any]
                for x in (o?["prices"] as? [[String: Any]]) ?? [] {
                    if let t = (x["startDate"] as? String).flatMap(parse), let p = x["price"] as? Double { actual[Int(t.timeIntervalSince1970)] = exVat(p) }
                }
            } catch { self.error = "Prices unavailable: \(error.localizedDescription)" }
        }
        var forecast: [Int: Double] = [:], wind: [Int: Double] = [:], windActual: [Int: Double] = [:]
        let lastNow = max(snap.actual.keys.max() ?? 0, actual.keys.max() ?? 0)
        if let arr = try? await getJSON(npf + "prediction.json") as? [[Double]] {
            for x in arr where x.count >= 2 { let t = Int(x[0] / 1000); if t > lastNow { forecast[t] = exVat(x[1]) } }
        }
        if let arr = try? await getJSON(npf + "windpower.json") as? [[Double]] {
            for x in arr where x.count >= 2 { wind[Int(x[0] / 1000)] = x[1] }
        }
        if !fingridKey.isEmpty {
            let f = ISO8601DateFormatter(), n = Date()
            for (ds, isActual, a, b) in [(245, false, n.addingTimeInterval(-2 * 3600), n.addingTimeInterval(3 * 86400)),
                                         (75, true, n.addingTimeInterval(-7 * 86400), n)] {
                let url = "https://data.fingrid.fi/api/datasets/\(ds)/data?startTime=\(f.string(from: a))&endTime=\(f.string(from: b))&pageSize=20000&sortOrder=asc"
                if let o = try? await getJSON(url, headers: ["x-api-key": fingridKey]) as? [String: Any] {
                    for x in (o["data"] as? [[String: Any]]) ?? [] {
                        if let t = (x["startTime"] as? String).flatMap(parse), let v = x["value"] as? Double {
                            if isActual { windActual[Int(t.timeIntervalSince1970)] = v } else { wind[Int(t.timeIntervalSince1970)] = v }
                        }
                    }
                }
            }
        }
        guard !actual.isEmpty || !forecast.isEmpty else { return }
        error = nil
        merge(actual: actual, forecast: forecast, wind: wind, windActual: windActual)
        updated = Date()
        await applyAlarms()
    }

    func refreshWeather() async {
        async let w = try? WeatherAPI.fetch(place)
        if let w = await w, !w.isEmpty { weather.merge(w) { $1 } }
    }

    /// Older prices (and weather) when a period reaches further back than what is stored. Hourly prices from sahkotin.fi.
    func ensureHistory(from start: Date) async {
        let startT = Int(start.timeIntervalSince1970)
        let first = snap.actual.keys.min() ?? Int(Date().timeIntervalSince1970)
        if snap.historyFrom == 0 || startT < snap.historyFrom, first - startT > 2 * 86400 {
            historyStatus = "Loading older prices…"
            var end = first, added = 0
            let f = ISO8601DateFormatter()
            while end - startT > 3600 {
                let a = max(startT, end - 366 * 86400)
                let url = "https://sahkotin.fi/prices?start=\(f.string(from: date(a)))&end=\(f.string(from: date(end)))"
                guard let o = try? await getJSON(url) as? [String: Any] else { historyStatus = "Older prices unavailable"; break }
                var rows: [Int: Double] = [:]
                for x in (o["prices"] as? [[String: Any]]) ?? [] {
                    if let t = (x["date"] as? String).flatMap(parse), let v = (x["value"] as? NSNumber)?.doubleValue {
                        let ts = Int(t.timeIntervalSince1970); if snap.actual[ts] == nil { rows[ts] = v / 10 }
                    }
                }
                added += rows.count
                merge(actual: rows)
                end = a
            }
            if added > 0 { snap.historyFrom = startT; save(); historyStatus = nil } else if historyStatus == "Loading older prices…" { historyStatus = nil }
        }
        let first2 = weatherLoadedFrom ?? date(Int(Date().timeIntervalSince1970) - 3 * 86400)
        if start < first2.addingTimeInterval(-86400) {
            if let w = try? await WeatherAPI.fetchArchive(place, from: start, to: first2) { weather.merge(w) { $1 } }
            weatherLoadedFrom = start
        }
    }

    // MARK: scheduled messages (WhatsApp / email)
    var publishedSlots: [Slot] { points.filter { !$0.isForecast }.map { Slot(t: $0.date.timeIntervalSince1970, v: $0.spot) } }
    var forecastSlots: [Slot] { points.filter { $0.isForecast }.map { Slot(t: $0.date.timeIntervalSince1970, v: $0.spot) } }

    /// The alarm limits, price basis and message texts, for composing a message.
    func msgContext() -> MsgContext {
        var c = MsgContext()
        c.highOn = alarms.highOn; c.lowOn = alarms.lowOn
        c.high = settings.highLimit; c.low = settings.lowLimit
        c.summaryOn = messages.summaryOn
        func text(_ t: String, _ d: String) -> String { t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? d : t }
        c.msgHigh = text(messages.msgHigh, Msg.highDefault)
        c.msgLow = text(messages.msgLow, Msg.lowDefault)
        c.msgSummary = text(messages.msgSummary, Msg.summaryDefault)
        c.basis = alarmBasisText
        let s = settings, total = alarms.basisTotal, vat = alarms.basisVAT
        c.value = { ts, spot in
            var x = s; x.totalCost = total; x.includeVAT = vat
            return x.value(Date(timeIntervalSince1970: ts), spot: spot)
        }
        return c
    }

    // MARK: derived values
    func price(_ p: PricePoint) -> Double { settings.value(p.date, spot: p.spot) }
    func weatherAt(_ d: Date) -> WeatherHour? { weather[WeatherAPI.hourFloor(d)] }
    func windMWAt(_ d: Date) -> Double? { let h = WeatherAPI.hourFloor(d); return windActualMW[h] ?? windMW[h] }

    /// The step of the recent prices (15 min or 1 h).
    var stepSeconds: TimeInterval {
        let recent = points.filter { $0.date > Date().addingTimeInterval(-3 * 86400) }
        let ds = zip(recent, recent.dropFirst()).prefix(40).map { $1.date.timeIntervalSince($0.date) }.filter { $0 > 0 }
        return ds.min() ?? 3600
    }
    var current: PricePoint? { points.last { $0.date <= Date() && !$0.isForecast } ?? points.last { $0.date <= Date() } }

    func day(_ offset: Int) -> [PricePoint] {
        let cal = Finland.calendar, start = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date()))!
        return points(from: start, to: cal.date(byAdding: .day, value: 1, to: start)!)
    }

    func points(from a: Date, to b: Date) -> [PricePoint] {
        guard let i = points.firstIndex(where: { $0.date >= a }) else { return [] }
        var out: [PricePoint] = []
        for p in points[i...] { if p.date >= b { break }; out.append(p) }
        return out
    }

    /// How long each point lasts: until the next point, at most an hour.
    func ends(_ pts: [PricePoint]) -> [Date] {
        pts.enumerated().map { i, p in
            let nextGap = i + 1 < pts.count ? pts[i + 1].date.timeIntervalSince(p.date) : (i > 0 ? p.date.timeIntervalSince(pts[i - 1].date) : stepSeconds)
            return p.date.addingTimeInterval(min(max(nextGap, 60), 3600))
        }
    }

    /// Average price of every window of `hours` hours that starts now or later (published and estimated prices).
    func windows(hours: Double) -> [(start: Date, avg: Double)] {
        let n = max(1, Int((hours * 3600 / stepSeconds).rounded(.up)))
        let future = points.filter { $0.date >= Date().addingTimeInterval(-stepSeconds) }
        guard future.count >= n else { return [] }
        return (0...(future.count - n)).map { i in (future[i].date, future[i..<(i + n)].map(price).reduce(0, +) / Double(n)) }
    }

    func cheapestWindow(hours: Int) -> (start: Date, avg: Double)? {
        windows(hours: Double(hours)).min { $0.avg < $1.avg }
    }

    // MARK: alarms
    func applyAlarms() async {
        await Notifier.shared.reschedule(store: self)
        await Notifier.shared.sendSummaryIfDue(store: self)
        if !Server.shared.enabled { await Messenger.shared.run(store: self) }   // with the server, the server sends the messages
        Notifier.shared.scheduleBackgroundRefresh(summaryMinutes: alarms.summaryMinutes)
    }

    /// Alarm value: its own basis (total / spot, with / without VAT), independent of the display basis.
    func alarmValue(_ p: PricePoint) -> Double {
        var s = settings; s.totalCost = alarms.basisTotal; s.includeVAT = alarms.basisVAT
        return s.value(p.date, spot: p.spot)
    }
    var alarmBasisText: String { "\(alarms.basisTotal ? "total cost" : "spot") \(alarms.basisVAT ? "incl." : "excl.") VAT" }
}
