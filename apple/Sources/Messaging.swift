import Foundation

/// WhatsApp (CallMeBot) and email (EmailJS) messages: composing, splitting and the send schedule.
/// Mirrors compose(), period_message(), wa_parts(), due_messages() and tomorrow_message() in app/main.py and
/// composeMessage() in web/costs.js; the web app is the reference.

struct Recipient: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    var phone = ""     // WhatsApp number with country code, e.g. +358401234567
    var apikey = ""    // CallMeBot API key
    var email = ""
}

struct MessageSettings: Codable, Equatable {
    var waOn = true
    var emailOn = true
    var recipients: [Recipient] = []
    var tomorrowOn = true            // tomorrow's prices 00:00-23:59 as soon as they are all fetched
    var summaryOn = true             // start the message with a summary (average, lowest, highest)
    var sendTimes = ["14:25", "", ""]   // "HH:mm" Finnish time, empty = off
    var msgHigh = Msg.highDefault
    var msgLow = Msg.lowDefault
    var msgSummary = Msg.summaryDefault
    var ejsService = ""              // EmailJS service id, template id and public key
    var ejsTemplate = ""
    var ejsKey = ""
}

/// One price slot: timestamp (seconds) and spot price c/kWh excl. VAT.
struct Slot: Equatable {
    var t: Double
    var v: Double
}

struct Composed: Equatable {
    var subject: String
    var wa: String      // WhatsApp text, *bold*
    var text: String    // plain email text
    var alert: Bool
}

/// What compose() needs to know about the alarm settings and the price basis.
struct MsgContext {
    var highOn = true, lowOn = true
    var high = 20.0, low = 2.0
    var summaryOn = true
    var msgHigh = Msg.highDefault, msgLow = Msg.lowDefault, msgSummary = Msg.summaryDefault
    var basis = "total cost incl. VAT"
    var value: (Double, Double) -> Double = { _, spot in spot }   // (timestamp, spot) -> price on the alarm basis
}

struct Tries: Codable, Equatable { var key: String; var at: Double; var n: Int }

struct SendState: Codable, Equatable {
    var sent: [String: String] = [:]      // slot -> key of the message that was delivered
    var tries: [String: Tries] = [:]      // slot -> failed attempts of the current message
    func blocked(_ slot: String, _ key: String, now: Double) -> Bool {
        if sent[slot] == key { return true }
        if let t = tries[slot], t.key == key { return t.n >= Msg.maxTries || now - t.at < Msg.retryAfter }
        return false
    }
}

struct Due { let slot: String; let key: String; let time: String; let msg: Composed }

struct LastSend: Codable, Equatable { var at: Double; var time: String; var ok: Bool; var results: [String: String] }

private struct Line { let k: String; let t: String }
private struct Hour { var t: Double; var end: Double; var p: Double; var flag: String? }

enum Msg {
    static let highDefault = "⬆️ Above {limit} c/kWh: {weekday} {date} {time}–{end} ({duration}), highest {price}"
    static let lowDefault = "⬇️ Below {limit} c/kWh: {weekday} {date} {time}–{end} ({duration}), lowest {price}"
    static let summaryDefault = "Electricity prices {from} – {to}\nAverage {avg} · lowest {min} ({min_time}) · highest {max} ({max_time}) c/kWh, {basis}"
    static let estHeading = "Estimates (forecast, not published yet)"

    static let grace: Double = 3 * 3600        // a send time still sends up to 3 h late
    static let partialAfter: Double = 90 * 60  // prices still missing this long after the send time: send what exists, with a note
    static let retryAfter: Double = 300, maxTries = 4
    static let fetchAt = 14 * 60 + 20          // tomorrow's prices are released 14:15 and fetched from 14:20

    // MARK: text helpers (English, Finnish time, whatever the device language)
    private static func formatter(_ f: String) -> DateFormatter {
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.timeZone = Finland.tz; d.dateFormat = f; return d
    }
    private static let hmF = formatter("HH:mm"), dayF = formatter("EEE dd.MM."), wdF = formatter("EEE"), dmF = formatter("dd.MM.")
    private static let isoF = formatter("yyyy-MM-dd")
    static func hm(_ ts: Double) -> String { hmF.string(from: Date(timeIntervalSince1970: ts)) }
    static func dayName(_ ts: Double) -> String { dayF.string(from: Date(timeIntervalSince1970: ts)) }
    static func daystamp(_ ts: Double) -> String { dayName(ts) + " " + hm(ts) }
    static func isoDay(_ d: Date) -> String { isoF.string(from: d) }
    static func f2(_ x: Double) -> String { String(format: "%.2f", x) }

    /// Round half up to d decimals; float noise is cleaned first (same result as rnd() in app/main.py).
    static func rnd(_ x: Double, _ d: Int) -> Double {
        let clean = (x * 1e9).rounded() / 1e9, m = pow(10.0, Double(d))
        return (clean * m + 0.5).rounded(.down) / m
    }

    /// Replace {name} placeholders; unknown ones stay as written.
    static func fill(_ tpl: String, _ f: [String: String]) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\{(\w+)\}"#) else { return tpl }
        let ns = tpl as NSString
        var out = "", last = 0
        for m in re.matches(in: tpl, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += f[ns.substring(with: m.range(at: 1))] ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    // MARK: composing
    private static func hourly(_ c: MsgContext, _ rows: [Slot], _ a: Double, _ b: Double) -> [Hour] {
        var acc: [Int: Hour] = [:], sums: [Int: Double] = [:]
        for (i, r) in rows.enumerated() {
            let step = i + 1 < rows.count ? min(3600, rows[i + 1].t - r.t) : 900
            let lo = max(r.t, a), hi = min(r.t + step, b)
            if hi <= lo { continue }
            let k = Int((lo / 3600).rounded(.down))
            var h = acc[k] ?? Hour(t: lo, end: hi, p: 0, flag: nil)
            h.t = min(h.t, lo); h.end = max(h.end, hi)
            acc[k] = h
            sums[k, default: 0] += rnd(c.value(r.t, r.v), 3) * (hi - lo)
        }
        return acc.keys.sorted().map { k -> Hour in
            var h = acc[k]!
            h.p = rnd((sums[k] ?? 0) / (h.end - h.t), 2)
            return h
        }
    }

    private static func windowFields(_ c: MsgContext, _ kind: String, start: Double, end: Double, ps: [(p: Double, n: Double)]) -> [String: String] {
        let prices = ps.map { $0.p }
        let price = kind == "high" ? (prices.max() ?? 0) : (prices.min() ?? 0)
        let tot = ps.reduce(0.0) { $0 + $1.n }
        let avg = tot > 0 ? ps.reduce(0.0) { $0 + $1.p * $1.n } / tot : 0
        return ["price": f2(price), "avg": f2(avg), "weekday": wdF.string(from: Date(timeIntervalSince1970: start)),
                "date": dmF.string(from: Date(timeIntervalSince1970: start)), "time": hm(start), "end": hm(end),
                "duration": Alarms.duration(end - start), "limit": String(format: "%g", kind == "high" ? c.high : c.low), "basis": c.basis]
    }

    private static func mark(_ kind: String) -> String { kind == "high" ? "⬆️" : "⬇️" }

    /// The message for the prices a..b: summary, one line per period at or beyond a limit, a key, and the hourly prices
    /// with those hours marked. nil without prices. est: forecast rows listed as estimates for b..estEnd.
    /// `to` replaces b in the summary's "to" (23:59 for a whole day).
    /// The short WhatsApp list (CallMeBot's free messages are few and long texts use several): the 3 cheapest and the 3 most expensive
    /// hours instead of every hour; the day is added to the time when the period has more than one day. Mirrors the server's wa_extremes().
    private static func waExtremes(_ hours: [Hour]) -> [[Line]] {
        let k = min(3, hours.count / 2)
        if k == 0 { return [] }
        let multi = dayName(hours[0].t) != dayName(hours[hours.count - 1].t)
        func row(_ h: Hour) -> Line { Line(k: "row", t: "\(multi ? daystamp(h.t) : hm(h.t))  \(f2(h.p))") }
        let cheap = hours.sorted { $0.p != $1.p ? $0.p < $1.p : $0.t < $1.t }.prefix(k)
        let dear = hours.sorted { $0.p != $1.p ? $0.p > $1.p : $0.t < $1.t }.prefix(k)
        return [[Line(k: "head", t: "Cheapest hours")] + cheap.map(row), [Line(k: "head", t: "Most expensive hours")] + dear.map(row)]
    }

    static func compose(_ c: MsgContext, rows: [Slot], a: Double, b: Double, test: Bool = false, note: String = "",
                        est: [Slot] = [], estEnd: Double? = nil, to: Double? = nil) -> Composed? {
        var hours = hourly(c, rows, a, b)
        if hours.isEmpty { return nil }
        for i in hours.indices {
            let p = hours[i].p
            if c.highOn && p >= c.high { hours[i].flag = "high" } else if c.lowOn && p <= c.low { hours[i].flag = "low" }
        }
        var spans: [(t: Double, kind: String, line: String)] = []
        for i in hours.indices {
            guard let f = hours[i].flag else { continue }
            if i > 0 && hours[i - 1].flag == f && hours[i - 1].end == hours[i].t { continue }
            var j = i
            while j + 1 < hours.count && hours[j + 1].flag == f && hours[j + 1].t == hours[j].end { j += 1 }
            let ps: [(p: Double, n: Double)] = hours[i...j].map { (p: $0.p, n: $0.end - $0.t) }
            let fields = windowFields(c, f, start: hours[i].t, end: hours[j].end, ps: ps)
            spans.append((t: hours[i].t, kind: f, line: fill(f == "high" ? c.msgHigh : c.msgLow, fields)))
        }
        var sections: [[Line]] = []
        if test {
            sections.append([Line(k: "title", t: "TEST MESSAGE"), Line(k: "text", t: "Example of the scheduled message, with the prices from now on.")])
        }
        if c.summaryOn {
            let tot = hours.reduce(0.0) { $0 + ($1.end - $1.t) }
            var lo = hours[0], hi = hours[0]
            for h in hours { if h.p < lo.p { lo = h }; if h.p > hi.p { hi = h } }
            let avg = hours.reduce(0.0) { $0 + $1.p * ($1.end - $1.t) } / tot
            let text = fill(c.msgSummary, ["from": daystamp(a), "to": daystamp(to ?? b), "avg": f2(avg), "min": f2(lo.p),
                                           "min_time": daystamp(lo.t), "max": f2(hi.p), "max_time": daystamp(hi.t), "basis": c.basis,
                                           "weekday": wdF.string(from: Date(timeIntervalSince1970: a)), "date": dmF.string(from: Date(timeIntervalSince1970: a))])
            var sec: [Line] = []
            for (i, ln) in text.components(separatedBy: "\n").enumerated() { sec.append(Line(k: i == 0 ? "title" : "text", t: ln)) }
            sections.append(sec)
        }
        if !spans.isEmpty {
            sections.append(spans.sorted { $0.t < $1.t }.map { Line(k: "alert_" + $0.kind, t: $0.line) })
        } else if c.highOn || c.lowOn {
            var lim: [String] = []
            if c.highOn { lim.append("above \(String(format: "%g", c.high))") }
            if c.lowOn { lim.append("below \(String(format: "%g", c.low))") }
            sections.append([Line(k: "text", t: "No prices \(lim.joined(separator: " or ")) c/kWh in this period.")])
        }
        if !note.isEmpty { sections.append([Line(k: "text", t: note)]) }
        var list: [Line] = [Line(k: "heading", t: "Hourly prices, c/kWh (\(c.basis))")]
        if !spans.isEmpty {
            var key: [String] = []
            if c.highOn { key.append("\(mark("high")) above upper limit \(f2(c.high))") }
            if c.lowOn { key.append("\(mark("low")) below lower limit \(f2(c.low))") }
            list.insert(Line(k: "key", t: key.joined(separator: " · ")), at: 0)
        }
        var day = ""
        for h in hours {
            if dayName(h.t) != day { day = dayName(h.t); list.append(Line(k: "day", t: day)) }
            var row = "\(hm(h.t))  \(f2(h.p))"
            if let f = h.flag {   // e.g. "21:00  32.22 ⬆️ +17.22": the mark and the distance past the limit
                let d = rnd(abs(h.p - (f == "high" ? c.high : c.low)), 2)
                row += " \(mark(f)) \(d == 0 ? "±" : f == "high" ? "+" : "-")\(f2(d))"
            }
            list.append(Line(k: h.flag.map { "row_" + $0 } ?? "row", t: row))
        }
        if let ee = estEnd, ee > b, !est.isEmpty {
            let eh = hourly(c, est, b, ee)
            if !eh.isEmpty { list.append(Line(k: "heading", t: estHeading)) }
            for h in eh {
                if dayName(h.t) != day { day = dayName(h.t); list.append(Line(k: "day", t: day)) }
                list.append(Line(k: "row", t: "\(hm(h.t))  ~\(f2(h.p))"))
            }
        }
        let waSections = sections + waExtremes(hours)   // WhatsApp: the extremes, email: every hour
        sections.append(list)
        let bold: Set<String> = ["title", "head", "alert_high", "alert_low", "row_high", "row_low"]
        var wa: [String] = [], text: [String] = []
        for sec in waSections { wa.append(sec.map { bold.contains($0.k) && !$0.t.isEmpty ? "*\($0.t)*" : $0.t }.joined(separator: "\n")) }
        for sec in sections { text.append(sec.map { $0.t }.joined(separator: "\n")) }
        return Composed(subject: (test ? "[TEST] " : "") + "Electricity prices \(dayName(a))" + (spans.isEmpty ? "" : " · price alert"),
                        wa: wa.joined(separator: "\n\n"), text: text.joined(separator: "\n\n"), alert: !spans.isEmpty)
    }

    /// compose() for a..b: the published prices, and forecast estimates for the hours that are not published yet.
    static func periodMessage(_ c: MsgContext, published: [Slot], forecast: [Slot], a: Double, b: Double,
                              test: Bool = false, to: Double? = nil) -> Composed? {
        let rows = published.filter { $0.t >= a - 3600 }
        let pub = rows.last.map { min(b, $0.t + 900) } ?? a
        var est: [Slot] = [], note = ""
        if pub < b {
            est = forecast.filter { $0.t >= pub - 3600 }
            note = est.contains(where: { $0.t > pub - 3600 && $0.t < b })
                ? "Prices from \(daystamp(pub)) are not published yet: the hours from then on are estimates (forecast)."
                : "Prices after \(daystamp(pub)) are not published yet."
        }
        return compose(c, rows: rows, a: a, b: pub, test: test, note: note, est: est, estEnd: b, to: to)
    }

    // MARK: WhatsApp parts
    static let waChunk = 700
    private static let urlAllowed: CharacterSet = {
        var s = CharacterSet.alphanumerics; s.insert(charactersIn: "-._~"); return s
    }()
    static func urlEncode(_ t: String) -> String { t.addingPercentEncoding(withAllowedCharacters: urlAllowed) ?? "" }
    static func waLen(_ t: String) -> Int { urlEncode(t).utf8.count }
    private static func trimNl(_ t: String) -> String { t.trimmingCharacters(in: CharacterSet(charactersIn: "\n")) }
    private static func matches(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }

    /// Split a WhatsApp text into parts of at most waChunk URL-encoded characters (CallMeBot cuts long texts), preferably
    /// between sections and where the hourly list goes on with a new day or the estimates, otherwise between lines.
    static func waParts(_ text: String) -> [String] {
        var blocks: [String] = [], cur: [String] = []
        for line in text.components(separatedBy: "\n") {
            let afterRow = cur.last.map { matches($0, #"^\*?\d\d:\d\d "#) } ?? false
            if !cur.isEmpty && (line.isEmpty || (afterRow && (matches(line, #"^\w{3} \d\d\.\d\d\.$"#) || line.hasPrefix(estHeading)))) {
                blocks.append(cur.joined(separator: "\n")); cur = []
            }
            cur.append(line)
        }
        blocks.append(cur.joined(separator: "\n"))
        var parts: [String] = [], part = ""
        for block in blocks {
            let lines = waLen(block) <= waChunk ? [block] : block.components(separatedBy: "\n")
            for line in lines {
                var joined = part + (part.isEmpty ? "" : "\n") + line
                if !part.isEmpty && waLen(trimNl(joined)) > waChunk { parts.append(trimNl(part)); joined = line }
                part = joined
            }
        }
        let out = (parts + [trimNl(part)]).filter { !$0.isEmpty }
        return out.isEmpty ? [""] : out
    }

    // MARK: when messages are sent
    static func validTime(_ t: String) -> Bool {
        let p = t.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2, p[0].count == 2, p[1].count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return false }
        return (0..<24).contains(h) && (0..<60).contains(m)
    }

    /// The valid, distinct send times (none = no scheduled message): [(slot, "HH:mm")].
    static func scheduleTimes(_ s: MessageSettings) -> [(slot: String, time: String)] {
        var seen = Set<String>(), out: [(slot: String, time: String)] = []
        for (i, raw) in s.sendTimes.prefix(3).enumerated() {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if validTime(t), seen.insert(t).inserted { out.append((slot: "extra:\(i)", time: t)) }
        }
        return out
    }

    static func sentOk(_ v: String) -> Bool { v.hasPrefix("sent") }
    static func skipped(_ v: String) -> Bool { v.hasPrefix("skipped") }   // channel not set up: nothing to retry

    /// A scheduled message has somebody to go to: WhatsApp on + a recipient with phone and key, or Email on + EmailJS + a recipient with an address.
    static func canSend(_ s: MessageSettings) -> Bool {
        let wa = s.waOn && s.recipients.contains { !$0.phone.isEmpty && !$0.apikey.isEmpty }
        let em = s.emailOn && emailJSReady(s) && s.recipients.contains { !$0.email.isEmpty }
        return wa || em
    }
    static func emailJSReady(_ s: MessageSettings) -> Bool { !s.ejsService.isEmpty && !s.ejsTemplate.isEmpty && !s.ejsKey.isEmpty }

    /// Messages whose time has come and nobody has received yet: the prices from each send time to the same time the next
    /// day (that hour included; unpublished hours are forecast estimates), and tomorrow's whole day once it is stored.
    static func dueMessages(_ s: MessageSettings, _ c: MsgContext, published: [Slot], forecast: [Slot],
                            state: SendState, now: Date) -> [Due] {
        let cal = Finland.calendar, nowTs = now.timeIntervalSince1970
        var out: [Due] = []
        for (slot, t) in scheduleTimes(s) {
            let h = Int(t.prefix(2)) ?? 0, m = Int(t.suffix(2)) ?? 0
            for back in [0, 1] {   // yesterday too: the grace period may reach past midnight
                guard let day = cal.date(byAdding: .day, value: -back, to: cal.startOfDay(for: now)),
                      let start = cal.date(bySettingHour: h, minute: m, second: 0, of: day) else { continue }
                let late = now.timeIntervalSince(start), key = "\(isoDay(day)) \(t)"
                if late < 0 || late >= grace || state.blocked(slot, key, now: nowTs) { continue }
                let a = start.timeIntervalSince1970
                let nextDay = cal.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
                let full = h * 60 + m >= fetchAt   // tomorrow is published: today's rest + tomorrow in ONE message
                let known = cal.date(byAdding: .day, value: full ? 2 : 1, to: day).map { cal.startOfDay(for: $0).timeIntervalSince1970 }
                    ?? nextDay.addingTimeInterval(3600).timeIntervalSince1970
                let b = full ? known : nextDay.addingTimeInterval(3600).timeIntervalSince1970   // else until the same time tomorrow, that hour included
                let need = min(b, known)
                let rows = published.filter { $0.t >= a - 3600 }
                if rows.isEmpty || rows[rows.count - 1].t < need - 3600 {   // what should be published is not yet: wait for it
                    if late < partialAfter || rows.isEmpty || rows[rows.count - 1].t < a { continue }
                }
                if let msg = periodMessage(c, published: published, forecast: forecast, a: a, b: b, to: full ? b - 60 : nil) {
                    out.append(Due(slot: slot, key: key, time: t, msg: msg))
                }
            }
        }
        return out + tomorrowMessage(s, c, published: published, forecast: forecast, state: state, now: now)
    }

    /// Tomorrow's prices, 00:00-23:59, from 14:20 once all of the day is stored; once a day, until midnight.
    static func tomorrowMessage(_ s: MessageSettings, _ c: MsgContext, published: [Slot], forecast: [Slot],
                                state: SendState, now: Date) -> [Due] {
        let cal = Finland.calendar
        let minutes = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        guard s.tomorrowOn, minutes >= fetchAt,
              !scheduleTimes(s).contains(where: { (Int($0.1.prefix(2)) ?? 0) * 60 + (Int($0.1.suffix(2)) ?? 0) >= fetchAt }),   // a send time from 14:20 on already sends tomorrow too
              let day = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)),
              let next = cal.date(byAdding: .day, value: 1, to: day) else { return [] }
        let key = isoDay(day)
        if state.blocked("tomorrow", key, now: now.timeIntervalSince1970) { return [] }
        let a = day.timeIntervalSince1970, b = next.timeIntervalSince1970   // a day is 23-25 h at DST changes
        let rows = published.filter { $0.t >= a - 3600 }
        guard let last = rows.last, last.t >= b - 3600 else { return [] }   // the whole day is not stored yet
        guard let msg = periodMessage(c, published: published, forecast: forecast, a: a, b: b, to: b - 60) else { return [] }   // "to" reads 23:59
        return [Due(slot: "tomorrow", key: key, time: "tomorrow's prices", msg: msg)]
    }

    /// Remember the outcome: delivered to at least one recipient = done; only failures = try again (up to maxTries);
    /// nobody to send to = nothing is used up.
    static func record(_ state: inout SendState, _ last: inout LastSend?, due: Due, out: [String: String], now: Date) {
        let ok = out.contains { sentOk($0.value) }
        let bad = out.filter { $0.key != "info" && !sentOk($0.value) && !skipped($0.value) }
        let ts = now.timeIntervalSince1970
        if ok {
            state.sent[due.slot] = due.key
        } else if !bad.isEmpty {
            let prev = state.tries[due.slot]
            state.tries[due.slot] = Tries(key: due.key, at: ts, n: (prev?.key == due.key ? (prev?.n ?? 0) : 0) + 1)
        }
        if ok || !bad.isEmpty { last = LastSend(at: ts, time: due.time, ok: ok && bad.isEmpty, results: out) }
    }
}
