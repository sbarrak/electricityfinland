import SwiftUI
import Charts

enum Period: String, CaseIterable, Identifiable {
    case today = "Today", tomorrow = "+ Tomorrow", week = "Week", month = "Month", months3 = "3 months", year = "Year", custom = "Custom"
    var id: String { rawValue }
}

enum ChartKind: String, CaseIterable, Identifiable {
    case bars = "A · Bars", hourly = "B · Hourly + range", heatmap = "C · Heatmap", cheapest = "D · Cheapest hours",
         typical = "E · Typical day", calendar = "F · Calendar", wind = "G · Price vs wind",
         estimate = "Estimate vs actual", grid = "Grid view", consumption = "Consumption"
    var id: String { rawValue }
}

struct ChartView: View {
    @EnvironmentObject var store: PriceStore
    @AppStorage("chartKind") private var kindRaw = ChartKind.bars.rawValue
    @AppStorage("chartPeriod") private var periodRaw = Period.tomorrow.rawValue
    @AppStorage("priceColor") private var colorHex = ""
    @State private var from = Calendar.current.date(byAdding: .day, value: -7, to: Date())!
    @State private var to = Calendar.current.date(byAdding: .day, value: 2, to: Date())!

    var kind: ChartKind { ChartKind(rawValue: kindRaw) ?? .bars }
    var period: Period { Period(rawValue: periodRaw) ?? .tomorrow }

    var range: ClosedRange<Date> {
        let cal = Finland.calendar, today = cal.startOfDay(for: Date())
        func d(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        switch period {
        case .today: return d(0)...d(1)
        case .tomorrow: return d(0)...d(2)
        case .week: return d(-3)...d(4)
        case .month: return d(-30)...d(3)
        case .months3: return d(-90)...d(3)
        case .year: return d(-365)...d(3)
        case .custom: let a = cal.startOfDay(for: min(from, to)); return a...cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: max(from, to)))!
        }
    }
    var pts: [PricePoint] { store.points(from: range.lowerBound, to: range.upperBound) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                controls
                if let s = store.historyStatus { Text(s).font(.caption).foregroundStyle(.secondary) }
                content
            }
            .navigationTitle("Prices")
            .task(id: range.lowerBound) { await store.ensureHistory(from: range.lowerBound) }
        }
    }

    var controls: some View {
        VStack(spacing: 6) {
            HStack {
                Picker("View", selection: $kindRaw) { ForEach(ChartKind.allCases) { Text($0.rawValue).tag($0.rawValue) } }.labelsHidden()
                Picker("Period", selection: $periodRaw) { ForEach(Period.allCases) { Text($0.rawValue).tag($0.rawValue) } }.labelsHidden()
            }
            if period == .custom {
                HStack { DatePicker("From", selection: $from, displayedComponents: .date); DatePicker("To", selection: $to, displayedComponents: .date) }
                    .font(.footnote)
            }
            HStack {
                Picker("Basis", selection: $store.settings.totalCost) { Text("Total cost").tag(true); Text("Spot").tag(false) }.pickerStyle(.segmented)
                Toggle("VAT", isOn: $store.settings.includeVAT).toggleStyle(.switch).fixedSize()
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder var content: some View {
        switch kind {
        case .bars: BarsChart(pts: pts, range: range, hourly: false, colorHex: colorHex)
        case .hourly: BarsChart(pts: pts, range: range, hourly: true, colorHex: colorHex)
        case .heatmap: HeatmapView(pts: pts)
        case .cheapest: CheapestHoursView()
        case .typical: TypicalDayView(pts: pts)
        case .calendar: CalendarView(pts: pts) { day in
            from = day; to = day; periodRaw = Period.custom.rawValue; kindRaw = ChartKind.bars.rawValue }
        case .wind: WindScatterView(pts: pts)
        case .estimate: EstimateView(range: range)
        case .grid: GridTableView(range: range)
        case .consumption: ConsumptionView(range: range)
        }
    }
}

// MARK: A and B

struct BarsChart: View {
    @EnvironmentObject var store: PriceStore
    let pts: [PricePoint]
    let range: ClosedRange<Date>
    let hourly: Bool
    let colorHex: String
    @AppStorage("showWind") private var showWind = true
    @AppStorage("showTemp") private var showTemp = true
    @AppStorage("showCheap3") private var showCheap3 = true
    @State private var selected: Date?

    var bucket: Bucket {
        let b = Bucket.forDays(range.upperBound.timeIntervalSince(range.lowerBound) / 86400)
        return hourly && b == .raw ? .hour : b
    }
    var bars: [Bar] { store.bars(pts, bucket: bucket) }
    var domain: ClosedRange<Date> { range }
    var hours: [Date] {
        var out: [Date] = [], t = WeatherAPI.hourFloor(range.lowerBound), step = bucket == .raw || bucket == .hour ? 3600.0 : bucket == .hours6 ? 6 * 3600 : 86400
        while t < range.upperBound { out.append(t); t = t.addingTimeInterval(step) }
        return out
    }
    var cheap3: (start: Date, end: Date)? {
        guard showCheap3, bucket == .raw || bucket == .hour else { return nil }
        let published = pts.filter { !$0.isForecast && $0.date >= Date() }
        guard published.count >= 3 else { return nil }
        let w = store.windows(hours: 3).filter { $0.start >= published.first!.date && $0.start <= published.last!.date }
        return w.min { $0.avg < $1.avg }.map { ($0.start, $0.start.addingTimeInterval(3 * 3600)) }
    }
    var selectedBar: Bar? {
        guard let t = selected else { return nil }
        return bars.first { $0.start <= t && t < $0.end }
    }
    var readout: String {
        guard let b = selectedBar ?? bars.last(where: { $0.start <= Date() }) else { return " " }
        var parts = [dayTime(b.start), "\(fmt(b.value)) c/kWh" + (b.kind == .estimate ? " (estimate)" : "")]
        if hourly && b.lo != b.hi { parts.append("\(fmt(b.lo))–\(fmt(b.hi))") }
        if let w = store.windMWAt(b.start) { parts.append(String(format: "wind %.0f MW", w)) }
        if let h = store.weatherAt(b.start) { parts.append("\(Int(h.temp.rounded())) °C \(h.words), \(String(format: "%.0f", h.wind)) m/s") }
        return parts.joined(separator: " · ")
    }
    var averages: String {
        func avg(_ k: Bar.Kind) -> String? {
            let v = pts.filter { k == .estimate ? $0.isForecast : (k == .fixed ? (!$0.isForecast && $0.date > Date()) : (!$0.isForecast && $0.date <= Date())) }.map(store.price)
            return v.isEmpty ? nil : fmt(v.reduce(0, +) / Double(v.count))
        }
        let parts = [avg(.past).map { "past \($0)" }, avg(.fixed).map { "fixed \($0)" }, avg(.estimate).map { "estimate \($0)" }].compactMap { $0 }
        return parts.isEmpty ? "" : "Average c/kWh: " + parts.joined(separator: " · ")
    }

    func tint(_ b: Bar) -> Color { barColor(b.value, store.settings, kind: b.kind, hex: colorHex) }
    func marker(_ b: Bar) -> String { b.value >= store.settings.highLimit ? "▲" : "▼" }
    func markerColor(_ b: Bar) -> Color { b.value >= store.settings.highLimit ? .red : .green }

    // The chart is built from small pieces: one big expression made the compiler give up ("failed to produce diagnostic").
    @ChartContentBuilder func bandMarks() -> some ChartContent {
        if let c = cheap3 {
            RectangleMark(xStart: .value("From", c.start), xEnd: .value("To", c.end)).foregroundStyle(Color.green.opacity(0.18))
        }
    }
    @ChartContentBuilder func rangeMarks(_ all: [Bar]) -> some ChartContent {
        if hourly {
            ForEach(all.filter { $0.lo != $0.hi }) { b in rangeBar(b) }
        }
    }
    @ChartContentBuilder func barMarks(_ all: [Bar]) -> some ChartContent {
        ForEach(all) { b in priceBar(b) }
    }
    // Explicit types: BarMark(xStart:xEnd:yStart:yEnd:) with untyped .value(...) arguments is too ambiguous for the type checker.
    func rangeBar(_ b: Bar) -> some ChartContent {
        let x0: PlottableValue<Date> = .value("Start", b.start), x1: PlottableValue<Date> = .value("End", b.end)
        let y0: PlottableValue<Double> = .value("Low", b.lo), y1: PlottableValue<Double> = .value("High", b.hi)
        let c: Color = tint(b).opacity(0.25)
        return RectangleMark(xStart: x0, xEnd: x1, yStart: y0, yEnd: y1).foregroundStyle(c)
    }
    func priceBar(_ b: Bar) -> some ChartContent {
        let x0: PlottableValue<Date> = .value("Start", b.start), x1: PlottableValue<Date> = .value("End", b.end)
        let y0: PlottableValue<Double> = .value("Zero", 0.0), y1: PlottableValue<Double> = .value("c/kWh", b.value)
        let c: Color = tint(b).opacity(b.end <= Date() ? 0.55 : 1)
        return RectangleMark(xStart: x0, xEnd: x1, yStart: y0, yEnd: y1).foregroundStyle(c)
    }
    func marked(_ all: [Bar]) -> [Bar] {
        guard all.count <= 60 else { return [] }
        return all.filter { $0.value >= store.settings.highLimit || $0.value <= store.settings.lowLimit }
    }
    @ChartContentBuilder func markerMarks(_ all: [Bar]) -> some ChartContent {
        ForEach(marked(all)) { b in
            PointMark(x: .value("Time", b.start), y: .value("c/kWh", b.value)).opacity(0)
                .annotation(position: .top, spacing: 1) { Text(marker(b)).font(.system(size: 8)).foregroundStyle(markerColor(b)) }
        }
    }
    @ChartContentBuilder func ruleMarks() -> some ChartContent {
        RuleMark(y: .value("High", store.settings.highLimit)).foregroundStyle(Color.red.opacity(0.6)).lineStyle(StrokeStyle(dash: [4]))
        RuleMark(y: .value("Low", store.settings.lowLimit)).foregroundStyle(Color.green.opacity(0.6)).lineStyle(StrokeStyle(dash: [4]))
        if range.contains(Date()) { RuleMark(x: .value("Now", Date())).foregroundStyle(Color.secondary) }
        if let s = selected { RuleMark(x: .value("Selected", s)).foregroundStyle(Color.primary.opacity(0.4)) }
    }

    var priceChart: some View {
        let all = bars
        return Chart {
            bandMarks()
            rangeMarks(all)
            barMarks(all)
            markerMarks(all)
            ruleMarks()
        }
        .chartXScale(domain: domain)
        .chartXSelection(value: $selected)
        .chartYAxisLabel("c/kWh")
        .padding(.horizontal)
    }

    var windChart: some View {
        Chart(hours, id: \.self) { t in
            if let mw = store.windMWAt(t) {
                AreaMark(x: .value("Time", t), y: .value("MW", mw)).foregroundStyle(Color.yellow.opacity(0.5))
                LineMark(x: .value("Time", t), y: .value("MW", mw)).foregroundStyle(Color.yellow)
            }
        }
        .chartXScale(domain: domain).chartXAxis(.hidden).chartYAxisLabel("Wind MW").frame(height: 80).padding(.horizontal)
    }

    var tempChart: some View {
        Chart(hours, id: \.self) { t in
            if let h = store.weatherAt(t) {
                BarMark(x: .value("Time", t, unit: .hour), y: .value("°C", h.temp)).foregroundStyle(h.temp > 0 ? Color.red : Color.blue)
            }
        }
        .chartXScale(domain: domain).chartXAxis(.hidden).chartYAxisLabel("°C").frame(height: 80).padding(.horizontal)
    }

    var header: some View {
        Text(readout).font(.footnote).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
    }

    var toggles: some View {
        HStack { Toggle("Wind", isOn: $showWind); Toggle("Temp", isOn: $showTemp); Toggle("Cheapest 3 h", isOn: $showCheap3) }
            .toggleStyle(.switch).font(.footnote).padding(.horizontal)
    }

    var body: some View {
        VStack(spacing: 6) {
            header
            if let b = selectedBar, let p = pts.first(where: { $0.date == b.start }) { BreakdownView(point: p).padding(.horizontal) }
            priceChart
            Text(averages).font(.caption).foregroundStyle(.secondary)
            if showWind { windChart }
            if showTemp { tempChart }
            toggles
        }
    }
}

// MARK: C heatmap

struct HeatmapView: View {
    @EnvironmentObject var store: PriceStore
    let pts: [PricePoint]
    @State private var picked: PricePoint?

    func color(_ v: Double) -> Color {
        let s = store.settings
        if v >= s.highLimit { return Color.red.opacity(min(1, 0.45 + (v - s.highLimit) / max(s.highLimit, 1) * 0.5)) }
        if v <= s.lowLimit { return Color.green.opacity(min(1, 0.45 + (s.lowLimit - v) / 5 * 0.5)) }
        let t = (v - s.lowLimit) / max(s.highLimit - s.lowLimit, 0.01)
        return Color.gray.opacity(0.12 + 0.35 * t)
    }

    var body: some View {
        let cal = Finland.calendar
        var cells: [Date: [Int: PricePoint]] = [:]
        var sums: [Date: [Int: [Double]]] = [:]
        for p in pts {
            let day = cal.startOfDay(for: p.date), h = cal.component(.hour, from: p.date)
            sums[day, default: [:]][h, default: []].append(store.price(p))
            if cells[day]?[h] == nil { cells[day, default: [:]][h] = p }
        }
        let days = cells.keys.sorted()
        return VStack(alignment: .leading, spacing: 4) {
            if let p = picked { BreakdownView(point: p).padding(.horizontal) }
            Text("Average price of each hour, c/kWh. Red / green = past your limits; purple underline = fixed; italic = estimate.")
                .font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
            GeometryReader { geo in
                let cw = max(10, (geo.size.width - 64) / 24)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(days.reversed(), id: \.self) { day in
                            HStack(spacing: 1) {
                                Text(dayShort(day)).font(.caption2).frame(width: 40, alignment: .leading)
                                ForEach(0..<24, id: \.self) { h in
                                    let vs = sums[day]?[h]
                                    let v = vs.map { $0.reduce(0, +) / Double($0.count) }
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 2).fill(v.map(color) ?? .clear)
                                        if let v, cw >= 22 {
                                            Text(String(format: "%.1f", v)).font(.system(size: 8)).italic(cells[day]?[h]?.isForecast == true)
                                        }
                                        if let p = cells[day]?[h], !p.isForecast, p.date > Date() {
                                            VStack { Spacer(); Rectangle().fill(Palette.fixedFuture).frame(height: 2) }
                                        }
                                    }
                                    .frame(width: cw, height: 20)
                                    .onTapGesture { picked = cells[day]?[h] }
                                }
                            }
                        }
                    }.padding(.horizontal)
                }
            }
        }
    }
    func dayShort(_ d: Date) -> String { let f = DateFormatter(); f.timeZone = Finland.tz; f.dateFormat = "EEE d.M."; return f.string(from: d) }
}

// MARK: D cheapest hours

struct CheapestHoursView: View {
    @EnvironmentObject var store: PriceStore
    @State private var picked: PricePoint?
    var rows: [(hour: Date, value: Double, point: PricePoint)] {
        var groups: [Date: [PricePoint]] = [:]
        let from = WeatherAPI.hourFloor(Date())
        for p in store.points where !p.isForecast && p.date >= from { groups[WeatherAPI.hourFloor(p.date), default: []].append(p) }
        return groups.map { h, g in (h, g.map(store.price).reduce(0, +) / Double(g.count), g[0]) }.sorted { $0.value < $1.value }
    }
    var body: some View {
        let r = rows, top = Array(r.prefix(30)), maxV = max(top.map(\.value).max() ?? 1, 0.01)
        return List {
            if let p = picked { BreakdownView(point: p) }
            Section("Cheapest published hours from now") {
                ForEach(top, id: \.hour) { row in
                    Button { picked = row.point } label: {
                        HStack {
                            Text(dayTime(row.hour)).frame(width: 110, alignment: .leading)
                            GeometryReader { g in
                                Capsule().fill(barColor(row.value, store.settings, kind: .fixed, hex: "")).frame(width: max(4, g.size.width * CGFloat(max(row.value, 0) / maxV)))
                            }.frame(height: 10)
                            Text(fmt(row.value)).bold().frame(width: 52, alignment: .trailing)
                        }
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: E typical day

struct TypicalDayView: View {
    @EnvironmentObject var store: PriceStore
    let pts: [PricePoint]
    var rows: [(hour: Int, avg: Double, lo: Double, hi: Double)] {
        var g: [Int: [Double]] = [:]
        for p in pts where !p.isForecast { g[Finland.hour(p.date), default: []].append(store.price(p)) }
        return g.keys.sorted().map { h in let v = g[h]!; return (h, v.reduce(0, +) / Double(v.count), v.min()!, v.max()!) }
    }
    var body: some View {
        let r = rows
        VStack(alignment: .leading) {
            Text("Average published price of each hour of the day over the period, with the lowest to highest behind it.")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            Chart {
                ForEach(r, id: \.hour) { x in
                    AreaMark(x: .value("Hour", x.hour), yStart: .value("Low", x.lo), yEnd: .value("High", x.hi)).foregroundStyle(.gray.opacity(0.25))
                    LineMark(x: .value("Hour", x.hour), y: .value("Average", x.avg)).foregroundStyle(Color.accentColor)
                    PointMark(x: .value("Hour", x.hour), y: .value("Average", x.avg)).foregroundStyle(barColor(x.avg, store.settings, kind: .past, hex: ""))
                }
            }
            .chartXScale(domain: 0...23).chartYAxisLabel("c/kWh").padding(.horizontal)
            if let c = r.min(by: { $0.avg < $1.avg }), let d = r.max(by: { $0.avg < $1.avg }) {
                Text("Usually cheapest at \(c.hour):00 (\(fmt(c.avg))), dearest at \(d.hour):00 (\(fmt(d.avg))).").font(.footnote).padding(.horizontal)
            }
        }
    }
}

// MARK: F calendar

struct CalendarView: View {
    @EnvironmentObject var store: PriceStore
    let pts: [PricePoint]
    let open: (Date) -> Void
    var body: some View {
        let cal = Finland.calendar
        var sums: [Date: [Double]] = [:]
        for p in pts { sums[cal.startOfDay(for: p.date), default: []].append(store.price(p)) }
        let days = sums.keys.sorted()
        let lead = days.first.map { (cal.component(.weekday, from: $0) + 5) % 7 } ?? 0   // Monday first
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { Text($0).font(.caption2).foregroundStyle(.secondary) }
                ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 44) }
                ForEach(days, id: \.self) { day in
                    let v = sums[day]!.reduce(0, +) / Double(sums[day]!.count)
                    Button { open(day) } label: {
                        VStack(spacing: 1) {
                            Text("\(cal.component(.day, from: day))").font(.caption2).foregroundStyle(.secondary)
                            Text(String(format: "%.1f", v)).font(.caption.bold())
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(barColor(v, store.settings, kind: .past, hex: "").opacity(0.28), in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal)
            Text("Daily average, c/kWh, coloured by your limits. Tap a day to open its bars.").font(.caption).foregroundStyle(.secondary).padding()
        }
    }
}

// MARK: G price vs wind

struct WindScatterView: View {
    @EnvironmentObject var store: PriceStore
    let pts: [PricePoint]
    var dots: [(wind: Double, price: Double)] {
        var g: [Date: [Double]] = [:]
        for p in pts where !p.isForecast { g[WeatherAPI.hourFloor(p.date), default: []].append(store.price(p)) }
        return g.compactMap { h, v in store.windMWAt(h).map { ($0, v.reduce(0, +) / Double(v.count)) } }
    }
    static func fit(_ d: [(wind: Double, price: Double)]) -> (slope: Double, icpt: Double, r: Double)? {
        let n = Double(d.count); guard n > 2 else { return nil }
        let mx = d.map(\.wind).reduce(0, +) / n, my = d.map(\.price).reduce(0, +) / n
        let sxx = d.map { ($0.wind - mx) * ($0.wind - mx) }.reduce(0, +), syy = d.map { ($0.price - my) * ($0.price - my) }.reduce(0, +)
        let sxy = d.map { ($0.wind - mx) * ($0.price - my) }.reduce(0, +)
        guard sxx > 0, syy > 0 else { return nil }
        return (sxy / sxx, my - sxy / sxx * mx, sxy / (sxx * syy).squareRoot())
    }
    var body: some View {
        let d = dots, f = Self.fit(d)
        let xs = d.map(\.wind), lo = xs.min() ?? 0, hi = xs.max() ?? 1
        return VStack(alignment: .leading) {
            Chart {
                ForEach(Array(d.enumerated()), id: \.offset) { _, x in
                    PointMark(x: .value("Wind MW", x.wind), y: .value("c/kWh", x.price)).foregroundStyle(.blue.opacity(0.35)).symbolSize(14)
                }
                if let f {
                    LineMark(x: .value("Wind MW", lo), y: .value("Trend", f.slope * lo + f.icpt), series: .value("s", "trend")).foregroundStyle(.red)
                    LineMark(x: .value("Wind MW", hi), y: .value("Trend", f.slope * hi + f.icpt), series: .value("s", "trend")).foregroundStyle(.red)
                }
            }
            .chartXAxisLabel("Wind power, MW").chartYAxisLabel("c/kWh").padding(.horizontal)
            if let f { Text(String(format: "Correlation r = %.2f (%@). One dot per hour.", f.r, abs(f.r) > 0.5 ? "strong" : abs(f.r) > 0.25 ? "moderate" : "weak")).font(.footnote).padding(.horizontal) }
            else { Text("Not enough hours with wind data in this period.").font(.footnote).foregroundStyle(.secondary).padding(.horizontal) }
        }
    }
}

// MARK: Estimate vs actual

struct EstimateView: View {
    @EnvironmentObject var store: PriceStore
    let range: ClosedRange<Date>
    var pairs: [(t: Date, est: Double, act: Double)] {
        let a = Int(range.lowerBound.timeIntervalSince1970), b = Int(range.upperBound.timeIntervalSince1970)
        return store.snap.forecast.compactMap { t, e in
            guard t >= a, t < b, let act = store.snap.actual[t] else { return nil }
            let d = Date(timeIntervalSince1970: Double(t))
            return (d, store.settings.value(d, spot: e), store.settings.value(d, spot: act))
        }.sorted { $0.t < $1.t }
    }
    var body: some View {
        let p = pairs
        VStack(alignment: .leading) {
            if p.isEmpty {
                Text("No estimates made before the prices were published are stored for this period yet. They build up as the app runs.")
                    .font(.footnote).foregroundStyle(.secondary).padding()
                Spacer()
            } else {
                Chart {
                    ForEach(p, id: \.t) { x in
                        LineMark(x: .value("Time", x.t), y: .value("c/kWh", x.act), series: .value("s", "Actual")).foregroundStyle(by: .value("Series", "Actual"))
                        LineMark(x: .value("Time", x.t), y: .value("c/kWh", x.est), series: .value("s", "Estimate")).foregroundStyle(by: .value("Series", "Estimate"))
                    }
                }
                .chartForegroundStyleScale(["Actual": Color.accentColor, "Estimate": Color.orange])
                .chartXScale(domain: range).padding(.horizontal)
                let err = p.map { abs($0.est - $0.act) }.reduce(0, +) / Double(p.count)
                let bias = p.map { $0.est - $0.act }.reduce(0, +) / Double(p.count)
                Text(String(format: "Average error %.2f c/kWh (estimate %@ by %.2f on average) over %d prices.", err, bias >= 0 ? "too high" : "too low", abs(bias), p.count))
                    .font(.footnote).padding(.horizontal)
            }
        }
    }
}
