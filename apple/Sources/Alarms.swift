import Foundation

/// Alarm settings. The alarm basis is separate from the display basis, as in the web app.
struct AlarmSettings: Codable, Equatable {
    var notificationsOn = false
    var highOn = true
    var lowOn = true
    var basisTotal = true       // false = spot only
    var basisVAT = true
    var leadMinutes = 15        // notify this long before a period starts (0 = at the start)
    var summaryOn = true        // one message per day when tomorrow's prices are published
    var summaryMinutes = 14 * 60 + 25   // not before this Finnish clock time (prices are out 14:15)
}

enum AlarmKind: String { case high, low }

struct AlarmPeriod: Equatable {
    var kind: AlarmKind
    var start: Date
    var end: Date
    var extreme: Double   // highest (high) or lowest (low) value in the period
}

enum Alarms {
    /// Consecutive published points at/above `high` or at/below `low`. `values` must be sorted by date.
    static func periods(_ values: [(date: Date, value: Double)], step: TimeInterval,
                        high: Double?, low: Double?) -> [AlarmPeriod] {
        var out: [AlarmPeriod] = []
        for (kind, limit) in [(AlarmKind.high, high), (AlarmKind.low, low)] {
            guard let limit else { continue }
            var cur: AlarmPeriod?
            var last: Date?
            for v in values {
                let hit = kind == .high ? fmt2(v.value) >= limit : fmt2(v.value) <= limit  // compared as shown, 2 decimals
                let contiguous = last.map { v.date.timeIntervalSince($0) <= step * 1.5 } ?? false
                if hit {
                    if var c = cur, contiguous {
                        c.end = v.date.addingTimeInterval(step)
                        c.extreme = kind == .high ? max(c.extreme, v.value) : min(c.extreme, v.value)
                        cur = c
                    } else {
                        if let c = cur { out.append(c) }
                        cur = AlarmPeriod(kind: kind, start: v.date, end: v.date.addingTimeInterval(step), extreme: v.value)
                    }
                } else if let c = cur { out.append(c); cur = nil }
                last = v.date
            }
            if let c = cur { out.append(c) }
        }
        return out.sorted { $0.start < $1.start }
    }

    static func fmt2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    static func duration(_ sec: TimeInterval) -> String {
        let m = Int((sec / 60).rounded()), h = m / 60, r = m % 60
        return h > 0 && r > 0 ? "\(h) h \(r) min" : h > 0 ? "\(h) h" : "\(r) min"
    }

    static func title(_ p: AlarmPeriod, limit: Double) -> String {
        p.kind == .high ? "Expensive electricity ahead" : "Cheap electricity ahead"
    }

    static func body(_ p: AlarmPeriod, limit: Double) -> String {
        let when = "\(dayTime(p.start))–\(hhmm(p.end)) (\(duration(p.end.timeIntervalSince(p.start))))"
        return p.kind == .high
            ? "Above \(fmt(limit)) c/kWh: \(when), highest \(fmt(p.extreme))"
            : "Below \(fmt(limit)) c/kWh: \(when), lowest \(fmt(p.extreme))"
    }

    /// True when `first`...`last` cover the whole day start..<end (a day is 23-25 h at DST changes): the last hourly slot is stored.
    static func coversDay(first: Date, last: Date, start: Date, end: Date) -> Bool {
        first <= start && last >= end.addingTimeInterval(-3600)
    }

    /// The summary, then the price of every clock hour (quarter hours averaged), as in the web app's message: "00:00  5.00".
    static func dayMessage(_ values: [(date: Date, value: Double)], basis: String) -> String? {
        guard let head = summary(values, basis: basis) else { return nil }
        var byHour: [Int: [Double]] = [:]
        for v in values { byHour[Int(v.date.timeIntervalSince1970 / 3600), default: []].append(v.value) }
        let lines = byHour.keys.sorted().map { k -> String in
            let vs = byHour[k]!
            return "\(hhmm(Date(timeIntervalSince1970: Double(k) * 3600)))  \(fmt(vs.reduce(0, +) / Double(vs.count)))"
        }
        return head + "\n\n" + lines.joined(separator: "\n")
    }

    static func summary(_ values: [(date: Date, value: Double)], basis: String) -> String? {
        guard let lo = values.min(by: { $0.value < $1.value }), let hi = values.max(by: { $0.value < $1.value }) else { return nil }
        let avg = values.map(\.value).reduce(0, +) / Double(values.count)
        return "Average \(fmt(avg)) · lowest \(fmt(lo.value)) (\(hhmm(lo.date))) · highest \(fmt(hi.value)) (\(hhmm(hi.date))) c/kWh, \(basis)"
    }
}
