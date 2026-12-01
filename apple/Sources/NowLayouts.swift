import SwiftUI
import Charts

// MARK: shared cards

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding().frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct DayStats: View {
    @EnvironmentObject var store: PriceStore
    let title: String, offset: Int
    var body: some View {
        let points = store.day(offset), vs = points.map(store.price)
        Card {
            VStack(alignment: .leading, spacing: 4) {
                HStack { Text(title).font(.headline); if points.first?.isForecast == true { Text("estimate").font(.caption).foregroundStyle(.orange) } }
                if vs.isEmpty { Text("Not published yet").foregroundStyle(.secondary) } else {
                    HStack { stat("Average", vs.reduce(0, +) / Double(vs.count)); stat("Lowest", vs.min()!); stat("Highest", vs.max()!) }
                }
            }
        }
    }
    func stat(_ n: String, _ v: Double) -> some View {
        VStack(alignment: .leading) { Text(n).font(.caption).foregroundStyle(.secondary); Text(fmt(v)).font(.title3.bold()) }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WindowsCard: View {
    @EnvironmentObject var store: PriceStore
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cheapest windows ahead").font(.headline)
                ForEach([1, 3, 6], id: \.self) { h in
                    if let w = store.cheapestWindow(hours: h) {
                        HStack { Text("\(h) h"); Spacer(); Text(countdown(w.start)).font(.caption).foregroundStyle(.secondary); Text(dayTime(w.start)); Text("\(fmt(w.avg)) c").bold() }
                    }
                }
            }
        }
    }
    func countdown(_ d: Date) -> String {
        let m = Int(d.timeIntervalSinceNow / 60)
        return m <= 0 ? "now" : m < 60 ? "in \(m) min" : "in \(m / 60) h \(m % 60) min"
    }
}

struct WeatherCard: View {
    @EnvironmentObject var store: PriceStore
    var body: some View {
        if let w = store.weatherAt(Date()) {
            Card {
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
            }
        }
    }
}

/// The plain sentence about the price now.
@MainActor func sentence(_ store: PriceStore) -> String {
    guard let c = store.current else { return "Waiting for prices…" }
    let v = store.price(c), today = store.day(0).map(store.price)
    var s = v >= store.settings.highLimit ? "Expensive right now." : v <= store.settings.lowLimit ? "Cheap right now." : "A normal price."
    if !today.isEmpty {
        let avg = today.reduce(0, +) / Double(today.count)
        if avg > 0.01 { let pct = Int(((v - avg) / avg * 100).rounded()); if abs(pct) >= 5 { s += " \(abs(pct)) % \(pct < 0 ? "below" : "above") today's average." } }
    }
    if let w = store.cheapestWindow(hours: 3) { s += " The cheapest 3 hours start \(dayTime(w.start))." }
    return s
}

struct PriceNow: View {
    @EnvironmentObject var store: PriceStore
    var big = true
    var body: some View {
        if let c = store.current {
            let v = store.price(c)
            VStack(alignment: .leading) {
                Text("Price now").font(.subheadline).foregroundStyle(.secondary)
                Text("\(fmt(v)) c/kWh").font(.system(size: big ? 52 : 40, weight: .bold, design: .rounded))
                    .foregroundStyle(barColor(v, store.settings, kind: .past, hex: ""))
                Text(sentence(store)).foregroundStyle(.secondary)
            }
        } else if store.loading { ProgressView() }
    }
}

struct CalcLink: View {
    var body: some View {
        NavigationLink { CostCalculatorView() } label: {
            Card { HStack { Label("What would it cost?", systemImage: "washer"); Spacer(); Image(systemName: "chevron.right") } }
        }.buttonStyle(.plain)
    }
}

// MARK: Signal: the 24-hour dial

struct DialView: View {
    @EnvironmentObject var store: PriceStore
    let offset: Int
    var body: some View {
        let cal = Finland.calendar
        let start = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date()))!
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        let pts = store.day(offset), ends = store.ends(pts)
        let now = Date(), span = end.timeIntervalSince(start)
        let current = store.current
        return ZStack {
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2), R = min(size.width, size.height) / 2 - 4, r = R * 0.62
                func ang(_ d: Date) -> Double { d.timeIntervalSince(start) / span * 2 * .pi - .pi / 2 }
                for (p, e) in zip(pts, ends) {
                    let a0 = ang(p.date), a1 = max(ang(e) - 0.004, a0)
                    var path = Path()
                    let n = max(2, Int((a1 - a0) / 0.05) + 2)
                    for i in 0..<n { let a = a0 + (a1 - a0) * Double(i) / Double(n - 1); let pt = CGPoint(x: c.x + R * cos(a), y: c.y + R * sin(a)); if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) } }
                    for i in (0..<n).reversed() { let a = a0 + (a1 - a0) * Double(i) / Double(n - 1); path.addLine(to: CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))) }
                    path.closeSubpath()
                    let v = store.price(p)
                    ctx.fill(path, with: .color(barColor(v, store.settings, kind: p.isForecast ? .estimate : (p.date > now ? .fixed : .past), hex: UserDefaults.standard.string(forKey: "priceColor") ?? "")))
                }
                for h in stride(from: 0, to: 24, by: 6) {   // hour marks
                    let a = Double(h) / 24 * 2 * .pi - .pi / 2
                    var t = Path(); t.move(to: CGPoint(x: c.x + (R + 1) * cos(a), y: c.y + (R + 1) * sin(a))); t.addLine(to: CGPoint(x: c.x + (R - 8) * cos(a), y: c.y + (R - 8) * sin(a)))
                    ctx.stroke(t, with: .color(.secondary), lineWidth: 1)
                }
                if offset == 0 {
                    let a = ang(now); var hand = Path()
                    hand.move(to: CGPoint(x: c.x + (r - 6) * cos(a), y: c.y + (r - 6) * sin(a))); hand.addLine(to: CGPoint(x: c.x + (R + 3) * cos(a), y: c.y + (R + 3) * sin(a)))
                    ctx.stroke(hand, with: .color(.primary), lineWidth: 3)
                }
            }
            VStack(spacing: 2) {
                if offset == 0, let c = current { Text(fmt(store.price(c))).font(.system(size: 34, weight: .bold, design: .rounded)); Text("c/kWh now").font(.caption).foregroundStyle(.secondary) }
                else { let vs = pts.map(store.price); if !vs.isEmpty { Text(fmt(vs.reduce(0, +) / Double(vs.count))).font(.system(size: 34, weight: .bold, design: .rounded)); Text("c/kWh average").font(.caption).foregroundStyle(.secondary) } }
            }
        }
        .aspectRatio(1, contentMode: .fit).frame(maxWidth: 320).frame(maxWidth: .infinity)
    }
}

struct NextHoursCard: View {   // the next 48 hours with wind, weather and temperature
    @EnvironmentObject var store: PriceStore
    var body: some View {
        let from = WeatherAPI.hourFloor(Date()), pts = store.points(from: from, to: from.addingTimeInterval(48 * 3600))
        let bars = store.bars(pts, bucket: .hour)
        Card {
            VStack(alignment: .leading) {
                Text("Next 48 hours").font(.headline)
                Chart(bars) { b in
                    BarMark(xStart: .value("s", b.start), xEnd: .value("e", b.end), y: .value("c/kWh", b.value))
                        .foregroundStyle(barColor(b.value, store.settings, kind: b.kind, hex: UserDefaults.standard.string(forKey: "priceColor") ?? ""))
                    if let h = store.weatherAt(b.start), Finland.hour(b.start) % 6 == 0 {
                        PointMark(x: .value("t", b.start), y: .value("c/kWh", 0)).opacity(0)
                            .annotation(position: .bottom) { Image(systemName: h.symbol).font(.caption2).symbolRenderingMode(.multicolor) }
                    }
                }.frame(height: 150)
            }
        }
    }
}

// MARK: Calm

struct CalmNow: View {
    @EnvironmentObject var store: PriceStore
    @State private var fact: String?
    var facts: [(String, String, String)] {
        let vs = store.day(0).map(store.price)
        var f: [(String, String, String)] = []
        if !vs.isEmpty {
            f.append(("Average today", fmt(vs.reduce(0, +) / Double(vs.count)), "The average price over today, c/kWh, on the basis chosen in Prices."))
            f.append(("Lowest today", fmt(vs.min()!), "The cheapest 15 minutes (or hour) today."))
            f.append(("Highest today", fmt(vs.max()!), "The dearest 15 minutes (or hour) today."))
        }
        if let w = store.cheapestWindow(hours: 3) { f.append(("Cheapest 3 h", hhmm(w.start), "The cheapest three hours in a row from now start at \(dayTime(w.start)), average \(fmt(w.avg)) c/kWh.")) }
        if let mw = store.windMWAt(Date()) { f.append(("Wind power", String(format: "%.0f MW", mw), "The wind power forecast for Finland now. A lot of wind usually means lower prices.")) }
        return f
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PriceNow()
            let bars = store.bars(store.day(0), bucket: .raw)
            Chart(bars) { b in
                BarMark(xStart: .value("s", b.start), xEnd: .value("e", b.end), y: .value("c/kWh", b.value))
                    .foregroundStyle(barColor(b.value, store.settings, kind: b.kind, hex: UserDefaults.standard.string(forKey: "priceColor") ?? "").opacity(b.end <= Date() ? 0.5 : 1))
            }.frame(height: 130)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140))], spacing: 10) {
                ForEach(facts, id: \.0) { f in
                    Button { fact = f.2 } label: { Card { VStack(alignment: .leading) { Text(f.0).font(.caption).foregroundStyle(.secondary); Text(f.1).font(.title2.bold()) } } }.buttonStyle(.plain)
                }
            }
            if let fact { Text(fact).font(.footnote).padding().background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10)).onTapGesture { self.fact = nil } }
        }
    }
}

// MARK: Studio

struct StudioNow: View {
    @EnvironmentObject var store: PriceStore
    @State private var selected: Date?
    func kpi(_ title: String, _ value: String, _ series: [PricePoint]) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary); Text(value).font(.title2.bold())
                Chart(series) { p in LineMark(x: .value("t", p.date), y: .value("c", store.price(p))).foregroundStyle(Color.accentColor) }
                    .chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 28)
            }
        }
    }
    var body: some View {
        let today = store.day(0), vs = today.map(store.price)
        let from = WeatherAPI.hourFloor(Date()).addingTimeInterval(-6 * 3600), pts = store.points(from: from, to: from.addingTimeInterval(48 * 3600))
        let bars = store.bars(pts, bucket: .hour)
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 10) {
                kpi("Now", store.current.map { fmt(store.price($0)) } ?? "–", today)
                kpi("Average today", vs.isEmpty ? "–" : fmt(vs.reduce(0, +) / Double(vs.count)), today)
                kpi("Lowest", vs.min().map(fmt) ?? "–", today); kpi("Highest", vs.max().map(fmt) ?? "–", today)
            }
            HStack(alignment: .top, spacing: 12) {
                Chart {
                    ForEach(bars) { b in
                        BarMark(xStart: .value("s", b.start), xEnd: .value("e", b.end), y: .value("c/kWh", b.value))
                            .foregroundStyle(barColor(b.value, store.settings, kind: b.kind, hex: UserDefaults.standard.string(forKey: "priceColor") ?? ""))
                    }
                    if let s = selected { RuleMark(x: .value("sel", s)) }
                }.chartXSelection(value: $selected).frame(minHeight: 220)
                if let t = selected ?? Optional(Date()), let p = pts.min(by: { abs($0.date.timeIntervalSince(t)) < abs($1.date.timeIntervalSince(t)) }) {
                    BreakdownView(point: p).frame(maxWidth: 240)
                }
            }
        }
    }
}

// MARK: Now screen

struct NowView: View {
    @EnvironmentObject var store: PriceStore
    @AppStorage("layout") private var layoutRaw = AppLayout.signal.rawValue
    @State private var dialDay = 0
    var layout: AppLayout { AppLayout(rawValue: layoutRaw) ?? .signal }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let e = store.error { Text(e).font(.footnote).foregroundStyle(.red) }
                    switch layout {
                    case .signal:
                        Picker("Day", selection: $dialDay) { Text("Today").tag(0); Text("Tomorrow").tag(1) }.pickerStyle(.segmented)
                        DialView(offset: dialDay)
                        Text(sentence(store)).font(.callout).foregroundStyle(.secondary)
                        WindowsCard(); DayStats(title: "Today", offset: 0); DayStats(title: "Tomorrow", offset: 1); NextHoursCard()
                    case .calm:
                        CalmNow()
                        DayStats(title: "Tomorrow", offset: 1); WindowsCard()
                    case .studio:
                        StudioNow()
                        WindowsCard(); DayStats(title: "Tomorrow", offset: 1)
                    }
                    WeatherCard(); CalcLink()
                    if let u = store.updated { Text("Updated \(hhmm(u))").font(.caption).foregroundStyle(.secondary) }
                }
                .padding()
            }
            .navigationTitle("Electricity Finland")
            .refreshable { await store.refresh() }
            .toolbar { ToolbarItem { Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") } } }
        }
    }
}
