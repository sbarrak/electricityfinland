import Foundation
import SwiftUI

struct PricePoint: Identifiable, Hashable {
    let date: Date
    let spot: Double        // c/kWh excl. VAT
    let isForecast: Bool
    var id: Date { date }
}

/// Fetches the same public sources as the web app's standalone mode (web/local.js).
@MainActor
final class PriceStore: ObservableObject {
    static let shared = PriceStore()
    @Published var points: [PricePoint] = []
    @Published var weather: [Date: WeatherHour] = [:]
    @Published var windMW: [Date: Double] = [:]
    @Published var place: Place {
        didSet {
            if let d = try? JSONEncoder().encode(place) { UserDefaults.standard.set(d, forKey: "place") }
            if place != oldValue { Task { await refreshWeather() } }
        }
    }
    @Published var loading = false
    @Published var error: String?
    @Published var updated: Date?
    @Published var settings: CostSettings {
        didSet { if let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: "settings") } }
    }

    @Published var alarms: AlarmSettings {
        didSet {
            if let d = try? JSONEncoder().encode(alarms) { UserDefaults.standard.set(d, forKey: "alarms") }
            Task { await applyAlarms() }
        }
    }

    @Published var messages: MessageSettings {
        didSet { if let d = try? JSONEncoder().encode(messages) { UserDefaults.standard.set(d, forKey: "messages") } }
    }

    init() {
        if let d = UserDefaults.standard.data(forKey: "messages"), let m = try? JSONDecoder().decode(MessageSettings.self, from: d) {
            messages = m
        } else { messages = MessageSettings() }
        if let d = UserDefaults.standard.data(forKey: "place"), let p = try? JSONDecoder().decode(Place.self, from: d) { place = p } else { place = Place() }
        if let d = UserDefaults.standard.data(forKey: "alarms"), let a = try? JSONDecoder().decode(AlarmSettings.self, from: d) {
            alarms = a
        } else { alarms = AlarmSettings() }
        if let d = UserDefaults.standard.data(forKey: "settings"), let s = try? JSONDecoder().decode(CostSettings.self, from: d) {
            settings = s
        } else { settings = CostSettings() }
    }

    private let npf = "https://raw.githubusercontent.com/vividfog/nordpool-predict-fi/main/deploy/prediction.json"
    private let iso = ISO8601DateFormatter()
    private let isoFrac: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()

    private func parse(_ s: String) -> Date? { iso.date(from: s) ?? isoFrac.date(from: s) }
    private func exVat(_ v: Double) -> Double { v > 0 ? v / 1.255 : v }  // public feeds include VAT 25.5 %

    private func getJSON(_ url: String) async throws -> Any {
        var req = URLRequest(url: URL(string: url)!)
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw URLError(.badServerResponse) }
        return try JSONSerialization.jsonObject(with: data)
    }

    func refreshWeather() async {
        async let w = try? WeatherAPI.fetch(place)
        async let m = try? WeatherAPI.fetchWindPower()
        if let w = await w, !w.isEmpty { weather = w }
        if let m = await m, !m.isEmpty { windMW = m }
    }

    func weatherAt(_ d: Date) -> WeatherHour? { weather[WeatherAPI.hourFloor(d)] }
    func windMWAt(_ d: Date) -> Double? { windMW[WeatherAPI.hourFloor(d)] }

    func refresh() async {
        loading = true; defer { loading = false }
        await refreshWeather()
        var actual: [Date: Double] = [:]
        do {
            let arr = try await getJSON("https://api.spot-hinta.fi/TodayAndDayForward?priceResolution=15") as? [[String: Any]] ?? []
            for x in arr { if let t = (x["DateTime"] as? String).flatMap(parse), let p = x["PriceNoTax"] as? Double { actual[t] = p * 100 } }
        } catch {
            do {
                let o = try await getJSON("https://api.porssisahko.net/v2/latest-prices.json") as? [String: Any]
                for x in (o?["prices"] as? [[String: Any]]) ?? [] {
                    if let t = (x["startDate"] as? String).flatMap(parse), let p = x["price"] as? Double { actual[t] = exVat(p) }
                }
            } catch { self.error = "Prices unavailable: \(error.localizedDescription)" }
        }
        var forecast: [Date: Double] = [:]
        if let arr = try? await getJSON(npf) as? [[Double]] {
            let last = actual.keys.max() ?? .distantPast
            for x in arr where x.count >= 2 {
                let t = Date(timeIntervalSince1970: x[0] / 1000)
                if t > last { forecast[t] = exVat(x[1]) }
            }
        }
        guard !actual.isEmpty || !forecast.isEmpty else { return }
        error = nil
        points = (actual.map { PricePoint(date: $0.key, spot: $0.value, isForecast: false) }
                  + forecast.map { PricePoint(date: $0.key, spot: $0.value, isForecast: true) }).sorted { $0.date < $1.date }
        updated = Date()
        await applyAlarms()
    }

    /// Reschedule the alarms and send today's summary if it is due.
    func applyAlarms() async {
        await Notifier.shared.reschedule(store: self)
        await Notifier.shared.sendSummaryIfDue(store: self)
        await Messenger.shared.run(store: self)
        Notifier.shared.scheduleBackgroundRefresh(summaryMinutes: alarms.summaryMinutes)
    }

    /// Alarm value: its own basis (total / spot, with / without VAT), independent of the display basis.
    func alarmValue(_ p: PricePoint) -> Double {
        var s = settings; s.totalCost = alarms.basisTotal; s.includeVAT = alarms.basisVAT
        return s.value(p.date, spot: p.spot)
    }
    var alarmBasisText: String { "\(alarms.basisTotal ? "total cost" : "spot") \(alarms.basisVAT ? "incl." : "excl.") VAT" }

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

    var stepSeconds: TimeInterval {
        let ds = zip(points, points.dropFirst()).prefix(20).map { $1.date.timeIntervalSince($0.date) }.filter { $0 > 0 }
        return ds.min() ?? 3600
    }
    var current: PricePoint? { points.last { $0.date <= Date() && !$0.isForecast } ?? points.last { $0.date <= Date() } }

    func day(_ offset: Int) -> [PricePoint] {
        let cal = Finland.calendar, start = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date()))!
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        return points.filter { $0.date >= start && $0.date < end }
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
}
