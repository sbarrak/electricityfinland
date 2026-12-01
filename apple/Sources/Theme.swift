import SwiftUI

extension Color {
    /// "#RRGGBB" (the web app's price colour setting). Empty or invalid gives nil.
    init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hexString: String {
        #if os(macOS)
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
        #endif
    }
}

enum Palette {
    static let fixedFuture = Color.purple
    static let estimate = Color.orange
    static func published(_ hex: String) -> Color { Color(hex: hex) ?? Color.accentColor }
}

/// One bar of a chart: a single price point or the average of several.
struct Bar: Identifiable {
    enum Kind { case past, fixed, estimate }
    let start: Date, end: Date
    let value: Double          // displayed price (c/kWh)
    let lo: Double, hi: Double
    let kind: Kind
    var id: Date { start }
}

enum Bucket {
    case raw, hour, hours6, day, week
    static func forDays(_ days: Double) -> Bucket {
        days <= 3.5 ? .raw : days <= 9 ? .hour : days <= 45 ? .hours6 : days <= 200 ? .day : .week
    }
    func interval(of d: Date) -> DateInterval {
        let cal = Finland.calendar
        switch self {
        case .raw, .hour: return cal.dateInterval(of: .hour, for: d)!
        case .hours6:
            let day = cal.startOfDay(for: d), h = cal.component(.hour, from: d) / 6 * 6
            let s = cal.date(byAdding: .hour, value: h, to: day)!
            return DateInterval(start: s, duration: 6 * 3600)
        case .day: return cal.dateInterval(of: .day, for: d)!
        case .week: return cal.dateInterval(of: .weekOfYear, for: d)!
        }
    }
}

extension PriceStore {
    func bars(_ pts: [PricePoint], bucket: Bucket) -> [Bar] {
        let now = Date()
        func kind(_ p: PricePoint) -> Bar.Kind { p.isForecast ? .estimate : (p.date > now ? .fixed : .past) }
        if bucket == .raw {
            let e = ends(pts)
            return pts.enumerated().map { i, p in let v = price(p); return Bar(start: p.date, end: e[i], value: v, lo: v, hi: v, kind: kind(p)) }
        }
        var groups: [Date: [PricePoint]] = [:], spans: [Date: DateInterval] = [:]
        for p in pts { let iv = bucket.interval(of: p.date); groups[iv.start, default: []].append(p); spans[iv.start] = iv }
        return groups.keys.sorted().map { k in
            let g = groups[k]!, vs = g.map(price), iv = spans[k]!
            let kinds = Set(g.map(kind))
            let kd: Bar.Kind = kinds == [.estimate] ? .estimate : (kinds.contains(.estimate) || kinds.contains(.fixed)) && !kinds.contains(.past) ? .fixed : (kinds.contains(.past) ? .past : .fixed)
            return Bar(start: iv.start, end: iv.end, value: vs.reduce(0, +) / Double(vs.count), lo: vs.min()!, hi: vs.max()!, kind: kd)
        }
    }
}

func barColor(_ v: Double, _ s: CostSettings, kind: Bar.Kind, hex: String) -> Color {
    if v >= s.highLimit { return .red }
    if v <= s.lowLimit { return .green }
    switch kind { case .past: return Palette.published(hex); case .fixed: return Palette.fixedFuture; case .estimate: return Palette.estimate.opacity(0.6) }
}
