import SwiftUI
import Charts

func fmt(_ v: Double) -> String { String(format: "%.2f", v) }
func hhmm(_ d: Date) -> String {
    let f = DateFormatter(); f.timeZone = Finland.tz; f.dateFormat = "HH:mm"; return f.string(from: d)
}
func dayTime(_ d: Date) -> String {
    let f = DateFormatter(); f.timeZone = Finland.tz; f.dateFormat = "EEE d.M. HH:mm"; return f.string(from: d)
}

enum AppLayout: String, CaseIterable, Identifiable {
    case signal = "Signal", studio = "Studio", calm = "Calm"
    var id: String { rawValue }
    var blurb: String {
        switch self {
        case .signal: return "Today as a 24-hour dial, the price now and the cheapest hours."
        case .studio: return "A workspace with a sidebar, key numbers and the chart with its breakdown."
        case .calm: return "The price now in large type, the day's bars and five facts."
        }
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case now = "Now", prices = "Prices", alerts = "Alerts", settings = "Settings"
    var id: String { rawValue }
    var icon: String { ["bolt.fill", "chart.bar.fill", "bell.fill", "gearshape"][AppSection.allCases.firstIndex(of: self)!] }
}

struct ContentView: View {
    @AppStorage("layout") private var layoutRaw = AppLayout.signal.rawValue
    @State private var section: AppSection? = .now
    var body: some View {
        if layoutRaw == AppLayout.studio.rawValue {
            NavigationSplitView {
                List(AppSection.allCases, selection: $section) { Label($0.rawValue, systemImage: $0.icon).tag(Optional($0)) }
                    .navigationTitle("Electricity Finland")
            } detail: {
                switch section ?? .now {
                case .now: NowView()
                case .prices: ChartView()
                case .alerts: AlertsView()
                case .settings: SettingsView()
                }
            }
        } else {
            TabView {
                NowView().tabItem { Label("Now", systemImage: "bolt.fill") }
                ChartView().tabItem { Label("Prices", systemImage: "chart.bar.fill") }
                AlertsView().tabItem { Label("Alerts", systemImage: "bell.fill") }
                SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
            }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: PriceStore
    @AppStorage("priceColor") private var colorHex = ""
    @AppStorage("layout") private var layoutRaw = AppLayout.signal.rawValue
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
                Section("Layout") {
                    Picker("Layout", selection: $layoutRaw) { ForEach(AppLayout.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                    Text((AppLayout(rawValue: layoutRaw) ?? .signal).blurb).font(.footnote).foregroundStyle(.secondary)
                }
                Section("Monthly fees (EUR)") {
                    num("Provider", $store.settings.monthlyProvider)
                    num("Transfer", $store.settings.monthlyTransfer)
                    Toggle("Add them to the price per kWh", isOn: $store.settings.spreadMonthly)
                    num("Use per month (kWh)", $store.settings.monthlyKwh)
                }
                Section("Appearance") {
                    ColorPicker("Published price colour", selection: Binding(
                        get: { Color(hex: colorHex) ?? .accentColor }, set: { colorHex = $0.hexString }), supportsOpacity: false)
                    if !colorHex.isEmpty { Button("Reset colour") { colorHex = "" } }
                }
                Section("Wind data") {
                    SecureField("Fingrid API key (optional)", text: Binding(get: { store.fingridKey }, set: { store.fingridKey = $0 }))
                    Text("With a key from data.fingrid.fi, measured and forecast wind power come from Fingrid.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Server") { NavigationLink("Use my own server (optional)") { ServerView() } }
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
                Section("WhatsApp and email") {
                    NavigationLink("Messages, recipients and send times") { MessagesView() }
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
                if p.monthly != 0 { row("Monthly fees", p.monthly * f) }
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
