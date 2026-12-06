import SwiftUI
import Charts

func fmt(_ v: Double) -> String { String(format: "%.2f", v) }
func hhmm(_ d: Date) -> String {
    let f = DateFormatter(); f.timeZone = Finland.tz; f.dateFormat = "HH:mm"; return f.string(from: d)
}
func dayTime(_ d: Date) -> String {
    let f = DateFormatter(); f.timeZone = Finland.tz; f.dateFormat = "EEE d.M. HH:mm"; return f.string(from: d)
}

struct ContentView: View {
    @EnvironmentObject var store: PriceStore
    var body: some View {
        TabView {
            NowView().tabItem { Label("Now", systemImage: "bolt.fill") }
            ChartView().tabItem { Label("Prices", systemImage: "chart.bar.fill") }
            AlertsView().tabItem { Label("Alerts", systemImage: "bell.fill") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

func barColor(_ v: Double, _ s: CostSettings, forecast: Bool) -> Color {
    if v >= s.highLimit { return .red }
    if v <= s.lowLimit { return .green }
    return forecast ? .orange.opacity(0.6) : .accentColor
}

struct NowView: View {
    @EnvironmentObject var store: PriceStore
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let e = store.error { Text(e).font(.footnote).foregroundStyle(.red) }
                    if let c = store.current {
                        let v = store.price(c)
                        VStack(alignment: .leading) {
                            Text("Price now").font(.subheadline).foregroundStyle(.secondary)
                            Text("\(fmt(v)) c/kWh").font(.system(size: 52, weight: .bold, design: .rounded))
                                .foregroundStyle(barColor(v, store.settings, forecast: false))
                            Text(v >= store.settings.highLimit ? "Expensive right now" :
                                 v <= store.settings.lowLimit ? "Cheap right now" : "Normal price")
                                .foregroundStyle(.secondary)
                        }
                    } else if store.loading { ProgressView() }
                    stats(title: "Today", points: store.day(0))
                    stats(title: "Tomorrow", points: store.day(1))
                    weatherCard
                    NavigationLink { CostCalculatorView() } label: {
                        HStack { Label("What would it cost?", systemImage: "washer"); Spacer(); Image(systemName: "chevron.right") }
                            .padding().background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cheapest windows ahead").font(.headline)
                        ForEach([1, 3, 6], id: \.self) { h in
                            if let w = store.cheapestWindow(hours: h) {
                                HStack { Text("\(h) h"); Spacer(); Text(dayTime(w.start)); Text("\(fmt(w.avg)) c").bold() }
                            }
                        }
                    }
                    .padding().background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                    if let u = store.updated { Text("Updated \(hhmm(u))").font(.caption).foregroundStyle(.secondary) }
                }
                .padding()
            }
            .navigationTitle("Electricity Finland")
            .refreshable { await store.refresh() }
            .toolbar { ToolbarItem { Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") } } }
        }
    }

    @ViewBuilder var weatherCard: some View {
        if let w = store.weatherAt(Date()) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Weather · \(store.place.name)").font(.headline)
                HStack(spacing: 14) {
                    Image(systemName: w.symbol).font(.largeTitle).symbolRenderingMode(.multicolor)
                    VStack(alignment: .leading) {
                        Text("\(Int(w.temp.rounded())) °C · \(w.words)").font(.title3.bold())
                        Text(String(format: "Wind %.1f m/s", w.wind) + (store.windMWAt(Date()).map { String(format: " · wind power %.0f MW", $0) } ?? ""))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(0..<24, id: \.self) { i in
                            let t = WeatherAPI.hourFloor(Date()).addingTimeInterval(Double(i + 1) * 3600)
                            if let h = store.weatherAt(t) {
                                VStack(spacing: 4) {
                                    Text(hhmm(t)).font(.caption2).foregroundStyle(.secondary)
                                    Image(systemName: h.symbol).symbolRenderingMode(.multicolor)
                                    Text("\(Int(h.temp.rounded()))°").font(.caption.bold())
                                    Text(String(format: "%.0f m/s", h.wind)).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding().frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder func stats(title: String, points: [PricePoint]) -> some View {
        let vs = points.map(store.price)
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title).font(.headline); if points.first?.isForecast == true { Text("estimate").font(.caption).foregroundStyle(.orange) } }
            if vs.isEmpty { Text("Not published yet").foregroundStyle(.secondary) } else {
                HStack {
                    stat("Average", vs.reduce(0, +) / Double(vs.count))
                    stat("Lowest", vs.min()!); stat("Highest", vs.max()!)
                }
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }
    func stat(_ n: String, _ v: Double) -> some View {
        VStack(alignment: .leading) { Text(n).font(.caption).foregroundStyle(.secondary); Text(fmt(v)).font(.title3.bold()) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChartView: View {
    @EnvironmentObject var store: PriceStore
    @State private var span = 1   // 0 today, 1 today+tomorrow, 2 all
    @AppStorage("showWind") private var showWind = true
    @AppStorage("showTemp") private var showTemp = true
    @State private var selected: Date?

    var shown: [PricePoint] {
        switch span {
        case 0: return store.day(0)
        case 1: return store.day(0) + store.day(1)
        default: return store.points.filter { $0.date >= Calendar.current.startOfDay(for: Date()) }
        }
    }
    var domain: ClosedRange<Date> {
        (shown.first?.date ?? Date())...((shown.last?.date ?? Date()).addingTimeInterval(store.stepSeconds))
    }
    /// One weather sample per hour in view.
    var hours: [Date] {
        guard let a = shown.first?.date, let b = shown.last?.date else { return [] }
        var out: [Date] = [], t = WeatherAPI.hourFloor(a)
        while t <= b { out.append(t); t = t.addingTimeInterval(3600) }
        return out
    }
    var selectedPoint: PricePoint? {
        guard let t = selected else { return nil }
        return shown.min(by: { abs($0.date.timeIntervalSince(t)) < abs($1.date.timeIntervalSince(t)) })
    }
    var readout: String {
        let t = selected ?? Date()
        guard let p = shown.min(by: { abs($0.date.timeIntervalSince(t)) < abs($1.date.timeIntervalSince(t)) }) else { return " " }
        var parts = [dayTime(p.date), "\(fmt(store.price(p))) c/kWh" + (p.isForecast ? " (estimate)" : "")]
        if let w = store.windMWAt(p.date) { parts.append(String(format: "wind %.0f MW", w)) }
        if let h = store.weatherAt(p.date) { parts.append("\(Int(h.temp.rounded())) °C \(h.words), \(String(format: "%.0f", h.wind)) m/s") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Span", selection: $span) {
                    Text("Today").tag(0); Text("+ Tomorrow").tag(1); Text("Week").tag(2)
                }.pickerStyle(.segmented).padding(.horizontal)
                Text(readout).font(.footnote).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                if let p = selectedPoint { BreakdownView(point: p).padding(.horizontal) }
                Chart {
                    ForEach(shown) { p in
                        let v = store.price(p)
                        BarMark(x: .value("Time", p.date, unit: .minute, calendar: Finland.calendar),
                                y: .value("c/kWh", v), width: .automatic)
                            .foregroundStyle(barColor(v, store.settings, forecast: p.isForecast))
                    }
                    RuleMark(y: .value("High", store.settings.highLimit)).foregroundStyle(.red.opacity(0.6)).lineStyle(StrokeStyle(dash: [4]))
                    RuleMark(y: .value("Low", store.settings.lowLimit)).foregroundStyle(.green.opacity(0.6)).lineStyle(StrokeStyle(dash: [4]))
                    RuleMark(x: .value("Now", Date())).foregroundStyle(.secondary)
                    if let s = selected { RuleMark(x: .value("Selected", s)).foregroundStyle(.primary.opacity(0.4)) }
                }
                .chartXScale(domain: domain)
                .chartXSelection(value: $selected)
                .chartYAxisLabel("c/kWh")
                .padding(.horizontal)
                if showWind {
                    Chart(hours, id: \.self) { t in
                        if let mw = store.windMWAt(t) {
                            AreaMark(x: .value("Time", t), y: .value("MW", mw)).foregroundStyle(.yellow.opacity(0.5))
                            LineMark(x: .value("Time", t), y: .value("MW", mw)).foregroundStyle(.yellow)
                        }
                    }
                    .chartXScale(domain: domain).chartXAxis(.hidden).chartYAxisLabel("Wind MW").frame(height: 90).padding(.horizontal)
                }
                if showTemp {
                    Chart(hours, id: \.self) { t in
                        if let h = store.weatherAt(t) {
                            BarMark(x: .value("Time", t, unit: .hour), y: .value("°C", h.temp))
                                .foregroundStyle(h.temp > 0 ? Color.red : Color.blue)
                        }
                    }
                    .chartXScale(domain: domain).chartXAxis(.hidden).chartYAxisLabel("°C").frame(height: 90).padding(.horizontal)
                }
                HStack { Toggle("Wind power", isOn: $showWind); Toggle("Temperature", isOn: $showTemp) }
                    .toggleStyle(.switch).font(.footnote).padding(.horizontal)
            }
            .navigationTitle("Prices")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: PriceStore
    var body: some View {
        NavigationStack {
            Form {
                Section("Price basis") {
                    Picker("Show", selection: $store.settings.totalCost) { Text("Total cost").tag(true); Text("Spot only").tag(false) }
                    Toggle("Include VAT", isOn: $store.settings.includeVAT)
                    num("VAT %", $store.settings.vat)
                }
                Section("Costs (c/kWh incl. VAT)") {
                    num("Margin", $store.settings.margin)
                    num("Transfer, day", $store.settings.transferDay)
                    num("Transfer, night", $store.settings.transferNight)
                    Stepper("Night starts \(store.settings.nightStart):00", value: $store.settings.nightStart, in: 0...23)
                    Stepper("Night ends \(store.settings.nightEnd):00", value: $store.settings.nightEnd, in: 0...23)
                    num("Electricity tax", $store.settings.tax)
                    num("Other", $store.settings.other)
                }
                Section("Weather place") { PlacePicker() }
                Section("Limits (c/kWh)") {
                    num("High (red)", $store.settings.highLimit)
                    num("Low (green)", $store.settings.lowLimit)
                }
                Section { Text("Prices: spot-hinta.fi / porssisahko.net. Estimates: nordpool-predict-fi. Prices are fetched when the app opens or you pull to refresh.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Settings")
        }
    }
    func num(_ label: String, _ b: Binding<Double>) -> some View {
        HStack { Text(label); Spacer()
            TextField("", value: b, format: .number).multilineTextAlignment(.trailing).frame(maxWidth: 90)
            #if os(iOS)
                .keyboardType(.decimalPad)
            #endif
        }
    }
}

struct AlertsView: View {
    @EnvironmentObject var store: PriceStore
    @State private var denied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Notifications", isOn: Binding(
                        get: { store.alarms.notificationsOn },
                        set: { on in
                            if on { Task { let ok = await Notifier.shared.requestPermission(); denied = !ok; store.alarms.notificationsOn = ok } }
                            else { store.alarms.notificationsOn = false }
                        }))
                    if denied { Text("Notifications are turned off for this app in system settings.").font(.footnote).foregroundStyle(.red) }
                }
                Section("WhatsApp and email") {
                    NavigationLink("Messages, recipients, send times") { MessagesView() }
                }
                Section("Alarms") {
                    Toggle("Above high limit (\(fmt(store.settings.highLimit)) c/kWh)", isOn: $store.alarms.highOn)
                    Toggle("Below low limit (\(fmt(store.settings.lowLimit)) c/kWh)", isOn: $store.alarms.lowOn)
                    Picker("Notify", selection: $store.alarms.leadMinutes) {
                        Text("At the start").tag(0); Text("15 min before").tag(15)
                        Text("30 min before").tag(30); Text("1 h before").tag(60)
                    }
                    Picker("Compare on", selection: $store.alarms.basisTotal) { Text("Total cost").tag(true); Text("Spot").tag(false) }
                    Toggle("Incl. VAT", isOn: $store.alarms.basisVAT)
                }
                Section("Daily summary") {
                    Toggle("Tomorrow's prices", isOn: $store.alarms.summaryOn)
                    DatePicker("Not before", selection: Binding(
                        get: { Finland.calendar.date(bySettingHour: store.alarms.summaryMinutes / 60, minute: store.alarms.summaryMinutes % 60, second: 0, of: Date())! },
                        set: { let c = Finland.calendar.dateComponents([.hour, .minute], from: $0); store.alarms.summaryMinutes = (c.hour ?? 14) * 60 + (c.minute ?? 25) }),
                        displayedComponents: .hourAndMinute)
                }
                Section {
                    Text("Alarms for published prices are scheduled with the system and fire even when the app is closed. Tomorrow's prices (out at 14:15) are fetched when the app opens, every 5 minutes while it is open, and on iPhone by a background refresh that iOS runs around the send time but not at an exact moment. On a Mac, keep the app open (e.g. add it to Login Items) for new prices.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Alerts")
        }
    }
}

struct PlacePicker: View {
    @EnvironmentObject var store: PriceStore
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var failed = false
    var body: some View {
        Text(store.place.name)
        HStack {
            TextField("Search a place in Finland", text: $query).onSubmit { search() }
            Button("Search") { search() }.disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        if failed { Text("No places found").font(.footnote).foregroundStyle(.secondary) }
        ForEach(results, id: \.name) { p in
            Button(p.name) { store.place = p; results = []; query = "" }
        }
    }
    func search() {
        Task {
            results = (try? await WeatherAPI.search(query)) ?? []
            failed = results.isEmpty
        }
    }
}

/// Price breakdown of one point: spot, VAT, margin, transfer, tax (c/kWh incl. VAT unless VAT is off).
struct BreakdownView: View {
    @EnvironmentObject var store: PriceStore
    let point: PricePoint
    var body: some View {
        let s = store.settings, p = s.parts(point.date, spot: point.spot), f = s.includeVAT ? 1 : 1 / p.k
        VStack(alignment: .leading, spacing: 2) {
            Text("\(dayTime(point.date)) · \(fmt(store.price(point))) c/kWh" + (point.isForecast ? " (estimate)" : "")).font(.subheadline.bold())
            row("Spot price", p.spotEx)
            if s.includeVAT { row("VAT \(String(format: "%g", s.vat)) % on spot", p.vatOnSpot) }
            if s.totalCost {
                row("Margin", p.margin * f); if p.other != 0 { row("Other", p.other * f) }
                row(p.night ? "Transfer (night)" : "Transfer (day)", p.transferFee * f)
                row("Electricity tax", p.tax * f)
            }
        }
        .font(.footnote).padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }
    func row(_ n: String, _ v: Double) -> some View { HStack { Text(n); Spacer(); Text(fmt(v)) } }
}

struct CostCalculatorView: View {
    @EnvironmentObject var store: PriceStore
    @State private var kwh = 1.5
    @State private var hours = 2.0
    private let presets: [(String, Double, Double)] = [
        ("Sauna", 8, 1.5), ("Dishwasher", 1.2, 2.5), ("Washing machine", 1, 2), ("Car charging", 30, 5), ("Dryer", 3, 2),
    ]
    private func eur(_ avg: Double) -> String { String(format: "%.2f €", avg * kwh / 100) }

    var body: some View {
        let ws = store.windows(hours: hours)
        Form {
            Section("Device") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(presets, id: \.0) { p in Button(p.0) { kwh = p.1; hours = p.2 }.buttonStyle(.bordered) } }
                }
                HStack { Text("Energy (kWh)"); Spacer(); TextField("", value: $kwh, format: .number).multilineTextAlignment(.trailing).frame(maxWidth: 90) }
                HStack { Text("Run time (h)"); Spacer(); TextField("", value: $hours, format: .number).multilineTextAlignment(.trailing).frame(maxWidth: 90) }
            }
            if let now = ws.first, let cheap = ws.min(by: { $0.avg < $1.avg }), let dear = ws.max(by: { $0.avg < $1.avg }) {
                Section("Cost of starting") {
                    line("Now", now.start, now.avg)
                    line("Cheapest start", cheap.start, cheap.avg)
                    line("Most expensive start", dear.start, dear.avg)
                }
                Section {
                    Text("Waiting for the cheapest start saves \(String(format: "%.2f €", (now.avg - cheap.avg) * kwh / 100)) compared with starting now.")
                    Text("Uses the price basis in Settings and the published and estimated prices ahead.").font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("Not enough prices ahead for this run time.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("What would it cost?")
    }
    func line(_ n: String, _ d: Date, _ avg: Double) -> some View {
        HStack { VStack(alignment: .leading) { Text(n); Text(dayTime(d)).font(.caption).foregroundStyle(.secondary) }
            Spacer(); VStack(alignment: .trailing) { Text(eur(avg)).bold(); Text("\(fmt(avg)) c/kWh").font(.caption).foregroundStyle(.secondary) } }
    }
}
