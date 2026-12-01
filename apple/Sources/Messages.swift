import Foundation

struct Recipient: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    var phone = ""      // for CallMeBot WhatsApp, e.g. +3585012345678
    var apikey = ""     // CallMeBot API key
    var email = ""
    var wa = true       // used by the Send WhatsApp test
    var mail = true
}

/// Settings of the WhatsApp / email messages. Mirrors the Alerts section of the web app.
struct MessageSettings: Codable, Equatable {
    var waOn = true
    var emailOn = true
    var recipients: [Recipient] = []
    var times = ["14:25", "", ""]          // up to 3 send times, Finnish time
    var summaryOn = true
    var msgHigh = "⬆️ Above {limit} c/kWh: {weekday} {date} {time}–{end} ({duration}), highest {price}"
    var msgLow = "⬇️ Below {limit} c/kWh: {weekday} {date} {time}–{end} ({duration}), lowest {price}"
    var msgSummary = "Electricity prices {from} – {to}\nAverage {avg} · lowest {min} ({min_time}) · highest {max} ({max_time}) c/kWh, {basis}"
    var ejsService = ""
    var ejsTemplate = ""
    var ejsKey = ""

    var canSend: Bool {
        (waOn && recipients.contains { !$0.phone.isEmpty && !$0.apikey.isEmpty })
            || (emailOn && !ejsService.isEmpty && !ejsTemplate.isEmpty && !ejsKey.isEmpty && recipients.contains { !$0.email.isEmpty })
    }
}

struct Composed { var subject: String; var wa: String; var text: String; var alert: Bool }

enum Messages {
    static let estHeading = "Estimates (forecast, not published yet)"
    static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    static func fill(_ tpl: String, _ f: [String: String]) -> String {
        var out = tpl
        for (k, v) in f { out = out.replacingOccurrences(of: "{\(k)}", with: v) }
        return out
    }
    static func rnd(_ x: Double, _ d: Int) -> Double { let m = pow(10.0, Double(d)); return ((x * 1e9).rounded() / 1e9 * m + 0.5).rounded(.down) / m }
    static func f2(_ x: Double) -> String { String(format: "%.2f", x) }

    private static func fmtDate(_ d: Date, _ f: String) -> String { let x = DateFormatter(); x.timeZone = Finland.tz; x.locale = Locale(identifier: "en_US_POSIX"); x.dateFormat = f; return x.string(from: d) }
    static func dayName(_ t: Int) -> String { let d = Date(timeIntervalSince1970: Double(t)); return "\(fmtDate(d, "EEE")) \(fmtDate(d, "dd.MM."))" }
    static func hm(_ t: Int) -> String { fmtDate(Date(timeIntervalSince1970: Double(t)), "HH:mm") }
    static func stamp(_ t: Int) -> String { "\(dayName(t)) \(hm(t))" }

    typealias Row = (t: Int, v: Double)   // v: value on the alarm basis, c/kWh
    struct Hour { var t: Int, end: Int, p: Double; var flag: String? }

    /// Average per clock hour, 2 decimals. A part hour at either end of the window stays a part hour.
    static func hourly(_ rows: [Row], _ a: Int, _ b: Int) -> [Hour] {
        var acc: [Int: (t: Int, end: Int, sum: Double)] = [:]
        for (i, r) in rows.enumerated() {
            let step = i + 1 < rows.count ? min(3600, rows[i + 1].t - r.t) : 900
            let lo = max(r.t, a), hi = min(r.t + step, b)
            if hi <= lo { continue }
            let k = lo / 3600
            var h = acc[k] ?? (lo, hi, 0)
            h.t = min(h.t, lo); h.end = max(h.end, hi); h.sum += rnd(r.v, 3) * Double(hi - lo)
            acc[k] = h
        }
        return acc.keys.sorted().map { let h = acc[$0]!; return Hour(t: h.t, end: h.end, p: rnd(h.sum / Double(h.end - h.t), 2)) }
    }

    static func duration(_ sec: Int) -> String { Alarms.duration(Double(sec)) }

    /// The message for the prices a..b: summary, one line per period past a limit, hourly prices. Mirrors composeMessage() in web/costs.js.
    static func compose(ms: MessageSettings, cost: CostSettings, basis: String, rows: [Row], a: Int, b: Int,
                        test: Bool = false, note: String = "", est: [Row]? = nil, estEnd: Int? = nil) -> Composed? {
        var hours = hourly(rows, a, b)
        guard !hours.isEmpty else { return nil }
        let high = cost.highLimit, low = cost.lowLimit
        for i in hours.indices { hours[i].flag = hours[i].p >= high ? "high" : (hours[i].p <= low ? "low" : nil) }
        var spans: [(Int, String, String)] = []
        for (i, h) in hours.enumerated() {
            guard let flag = h.flag else { continue }
            if i > 0, hours[i - 1].flag == flag, hours[i - 1].end == h.t { continue }
            var j = i
            while j + 1 < hours.count, hours[j + 1].flag == flag, hours[j + 1].t == hours[j].end { j += 1 }
            let sl = hours[i...j], ps = sl.map(\.p)
            let weights = sl.map { Double($0.end - $0.t) }, total = weights.reduce(0, +)
            let avg = zip(ps, weights).map { $0 * $1 }.reduce(0, +) / total
            let d = Date(timeIntervalSince1970: Double(h.t))
            let fields = ["price": f2(flag == "high" ? ps.max()! : ps.min()!), "avg": f2(avg),
                          "weekday": fmtDate(d, "EEE"), "date": fmtDate(d, "dd.MM."), "time": hm(h.t), "end": hm(hours[j].end),
                          "duration": duration(hours[j].end - h.t), "limit": String(format: "%g", flag == "high" ? high : low), "basis": basis]
            spans.append((h.t, flag, fill(flag == "high" ? ms.msgHigh : ms.msgLow, fields)))
        }
        var sections: [[(String, String)]] = []
        if test { sections.append([("title", "TEST MESSAGE"), ("text", "Example of the scheduled message, with the prices from now on.")]) }
        if ms.summaryOn {
            let tot = Double(hours.map { $0.end - $0.t }.reduce(0, +))
            let lo = hours.reduce(hours[0]) { $1.p < $0.p ? $1 : $0 }, hi = hours.reduce(hours[0]) { $1.p > $0.p ? $1 : $0 }
            let d0 = Date(timeIntervalSince1970: Double(a))
            let text = fill(ms.msgSummary, ["from": stamp(a), "to": stamp(b), "avg": f2(hours.map { $0.p * Double($0.end - $0.t) }.reduce(0, +) / tot),
                                            "min": f2(lo.p), "min_time": stamp(lo.t), "max": f2(hi.p), "max_time": stamp(hi.t), "basis": basis,
                                            "weekday": fmtDate(d0, "EEE"), "date": fmtDate(d0, "dd.MM.")])
            sections.append(text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { ($0 == 0 ? "title" : "text", String($1)) })
        }
        if !spans.isEmpty { sections.append(spans.sorted { $0.0 < $1.0 }.map { ("alert_" + $0.1, $0.2) }) }
        else { sections.append([("text", "No prices above \(String(format: "%g", high)) or below \(String(format: "%g", low)) c/kWh in this period.")]) }
        if !note.isEmpty { sections.append([("text", note)]) }
        var list: [(String, String)] = [("heading", "Hourly prices, c/kWh (\(basis))")]
        if !spans.isEmpty { list.insert(("key", "⬆️ above upper limit \(f2(high)) · ⬇️ below lower limit \(f2(low))"), at: 0) }
        var day = ""
        for h in hours {
            if dayName(h.t) != day { day = dayName(h.t); list.append(("day", day)) }
            var row = "\(hm(h.t))  \(f2(h.p))"
            if let fl = h.flag {
                let d = rnd(abs(h.p - (fl == "high" ? high : low)), 2)
                row += " \(fl == "high" ? "⬆️" : "⬇️") \(d == 0 ? "±" : (fl == "high" ? "+" : "-"))\(f2(d))"
            }
            list.append((h.flag.map { "row_" + $0 } ?? "row", row))
        }
        if let est, let estEnd, estEnd > b {
            let eh = hourly(est, b, estEnd)
            if !eh.isEmpty {
                list.append(("heading", estHeading))
                for h in eh { if dayName(h.t) != day { day = dayName(h.t); list.append(("day", day)) }; list.append(("row", "\(hm(h.t))  ~\(f2(h.p))")) }
            }
        }
        sections.append(list)
        let bold: Set<String> = ["title", "alert_high", "alert_low", "row_high", "row_low"]
        return Composed(subject: (test ? "[TEST] " : "") + "Electricity prices \(dayName(a))" + (spans.isEmpty ? "" : " · price alert"),
                        wa: sections.map { $0.map { bold.contains($0.0) && !$0.1.isEmpty ? "*\($0.1)*" : $0.1 }.joined(separator: "\n") }.joined(separator: "\n\n"),
                        text: sections.map { $0.map(\.1).joined(separator: "\n") }.joined(separator: "\n\n"), alert: !spans.isEmpty)
    }

    // MARK: WhatsApp parts (CallMeBot cuts long texts)
    static let waChunk = 700
    static func waLen(_ s: String) -> Int { (s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s).count }
    static func trimNl(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: "\n")) }
    static func waParts(_ text: String) -> [String] {
        func isRow(_ l: String) -> Bool { l.range(of: #"^\*?\d\d:\d\d "#, options: .regularExpression) != nil }
        func isDay(_ l: String) -> Bool { l.range(of: #"^\w{3} \d\d\.\d\d\.$"#, options: .regularExpression) != nil }
        var blocks: [String] = [], cur: [String] = []
        for line in text.components(separatedBy: "\n") {
            let afterRow = cur.last.map(isRow) ?? false
            if !cur.isEmpty, line.isEmpty || (afterRow && (isDay(line) || line.hasPrefix(estHeading))) { blocks.append(cur.joined(separator: "\n")); cur = [] }
            cur.append(line)
        }
        blocks.append(cur.joined(separator: "\n"))
        var parts: [String] = [], part = ""
        for block in blocks {
            for line in (waLen(block) <= waChunk ? [block] : block.components(separatedBy: "\n")) {
                var joined = part + (part.isEmpty ? "" : "\n") + line
                if !part.isEmpty, waLen(trimNl(joined)) > waChunk { parts.append(trimNl(part)); joined = line }
                part = joined
            }
        }
        let out = (parts + [trimNl(part)]).filter { !$0.isEmpty }
        return out.isEmpty ? [""] : out
    }

    // MARK: sending
    /// force: nil = scheduled message, "all" | "whatsapp" | "email" = a test to the ticked recipients.
    static func send(_ m: Composed, ms: MessageSettings, force: String? = nil) async -> [String: String] {
        var out: [String: String] = [:]
        let wa = ["all", "whatsapp"].contains(force ?? "") || (force == nil && ms.waOn)
        let em = ["all", "email"].contains(force ?? "") || (force == nil && ms.emailOn)
        for r in ms.recipients {
            if force != nil && !(r.wa && (force == "whatsapp" || force == "all")) && !(r.mail && (force == "email" || force == "all")) { continue }
            let who = !r.name.isEmpty ? r.name : (!r.phone.isEmpty ? r.phone : r.email)
            if wa, !r.phone.isEmpty {
                if r.apikey.isEmpty { out[who + " WhatsApp"] = force != nil ? "missing CallMeBot API key" : "skipped: no CallMeBot API key" }
                else {
                    do {
                        for (i, part) in waParts(m.wa).enumerated() {
                            if i > 0 { try await Task.sleep(for: .seconds(3)) }
                            var c = URLComponents(string: "https://api.callmebot.com/whatsapp.php")!
                            c.queryItems = [.init(name: "phone", value: r.phone), .init(name: "apikey", value: r.apikey), .init(name: "text", value: part)]
                            let (_, resp) = try await URLSession.shared.data(from: c.url!)
                            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw URLError(.badServerResponse) }
                        }
                        out[who + " WhatsApp"] = "sent"
                    } catch { out[who + " WhatsApp"] = "failed: \(error.localizedDescription)" }
                }
            }
            if em, !r.email.isEmpty {
                if ms.ejsService.isEmpty || ms.ejsTemplate.isEmpty || ms.ejsKey.isEmpty { out[who + " email"] = force != nil ? "EmailJS not configured" : "skipped: EmailJS not configured" }
                else {
                    var req = URLRequest(url: URL(string: "https://api.emailjs.com/api/v1.0/email/send")!)
                    req.httpMethod = "POST"; req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.httpBody = try? JSONSerialization.data(withJSONObject: ["service_id": ms.ejsService, "template_id": ms.ejsTemplate, "user_id": ms.ejsKey,
                        "template_params": ["to_email": r.email, "subject": m.subject, "message": m.text]])
                    do {
                        let (data, resp) = try await URLSession.shared.data(for: req)
                        let ok = (resp as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
                        out[who + " email"] = ok ? "sent" : "failed: \(String(data: data, encoding: .utf8) ?? "error")"
                    } catch { out[who + " email"] = "failed: \(error.localizedDescription)" }
                }
            }
        }
        if out.isEmpty { out["info"] = "no recipient with a WhatsApp number or email address for the chosen channel" }
        return out
    }
}

// MARK: scheduling inside the store
extension PriceStore {
    var messageSettings: MessageSettings {
        get { (UserDefaults.standard.data(forKey: "messages").flatMap { try? JSONDecoder().decode(MessageSettings.self, from: $0) }) ?? MessageSettings() }
        set { objectWillChange.send(); if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: "messages") } }
    }
    var lastSend: String? { UserDefaults.standard.string(forKey: "lastSend") }

    func rowsOnBasis(_ source: [Int: Double], from a: Int, to b: Int) -> [Messages.Row] {
        var s = settings; s.totalCost = alarms.basisTotal; s.includeVAT = alarms.basisVAT
        return source.filter { $0.key >= a && $0.key < b }.sorted { $0.key < $1.key }.map { ($0.key, s.value(Date(timeIntervalSince1970: Double($0.key)), spot: $0.value)) }
    }

    /// Prices a..b (published first, then estimates), as the web app's periodMessage().
    func periodMessage(a: Int, b: Int, test: Bool = false) -> Composed? {
        let list = rowsOnBasis(snap.actual, from: a - 3600, to: b)
        let pub = list.isEmpty ? a : min(b, list.last!.t + 900)
        var est: [Messages.Row]? = nil, note = ""
        if pub < b {
            est = rowsOnBasis(snap.forecast, from: pub - 3600, to: b)
            note = est!.contains { $0.t > pub - 3600 && $0.t < b } ? "Prices from \(Messages.stamp(pub)) are not published yet: the hours from then on are estimates (forecast)."
                : "Prices after \(Messages.stamp(pub)) are not published yet."
        }
        return Messages.compose(ms: messageSettings, cost: settings, basis: alarmBasisText, rows: list, a: a, b: pub, test: test, note: note, est: est, estEnd: b)
    }

    func sendTest(_ channel: String) async -> [String: String] {
        let now = Int(Date().timeIntervalSince1970)
        guard let m = periodMessage(a: now / 3600 * 3600, b: now / 3600 * 3600 + 24 * 3600, test: true) else { return ["info": "no prices yet"] }
        return await Messages.send(m, ms: messageSettings, force: channel)
    }

    /// Scheduled messages that are due: up to 3 send times, each with the prices from then to the same time tomorrow.
    func sendDueMessages() async {
        let ms = messageSettings
        guard ms.canSend else { return }
        let cal = Finland.calendar, now = Date(), d = UserDefaults.standard
        let grace = 3.0 * 3600, partialAfter = 90.0 * 60, retryAfter = 300.0, maxTries = 4
        var seen = Set<String>()
        for (slot, t) in ms.times.enumerated() {
            guard t.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil, seen.insert(t).inserted else { continue }
            for back in [0, 1] {
                let day = cal.date(byAdding: .day, value: -back, to: now)!
                guard let start = cal.date(bySettingHour: Int(t.prefix(2))!, minute: Int(t.suffix(2))!, second: 0, of: day) else { continue }
                let late = now.timeIntervalSince(start)
                let key = "\(cal.startOfDay(for: start).timeIntervalSince1970) \(t)"
                if late < 0 || late >= grace || d.string(forKey: "sent_\(slot)") == key { continue }
                let tries = d.dictionary(forKey: "tries_\(slot)")
                if tries?["key"] as? String == key, ((tries?["n"] as? Int ?? 0) >= maxTries || now.timeIntervalSince1970 - (tries?["at"] as? Double ?? 0) < retryAfter) { continue }
                let a = Int(start.timeIntervalSince1970)
                let b = Int(cal.date(byAdding: .hour, value: 1, to: cal.date(byAdding: .day, value: 1, to: start)!)!.timeIntervalSince1970)
                let mins = cal.component(.hour, from: start) * 60 + cal.component(.minute, from: start)
                let need = Int(cal.date(byAdding: .day, value: mins < 14 * 60 + 20 ? 1 : 2, to: cal.startOfDay(for: start))!.timeIntervalSince1970)
                let lastPub = snap.actual.keys.max() ?? 0
                if lastPub < need - 3600, late < partialAfter || lastPub < a { continue }   // wait for the prices
                guard let m = periodMessage(a: a, b: b) else { continue }
                let out = await Messages.send(m, ms: ms)
                let ok = out.values.contains { $0.hasPrefix("sent") }
                let bad = out.filter { $0.key != "info" && !$0.value.hasPrefix("sent") && !$0.value.hasPrefix("skipped") }
                if ok { d.set(key, forKey: "sent_\(slot)") }
                else if !bad.isEmpty { d.set(["key": key, "at": now.timeIntervalSince1970, "n": (tries?["key"] as? String == key ? (tries?["n"] as? Int ?? 0) : 0) + 1], forKey: "tries_\(slot)") }
                if ok || !bad.isEmpty {
                    d.set("\(hhmm(now)): \(t) message " + (ok && bad.isEmpty ? "sent" : ok ? "sent to some, failed for others" : "failed, will retry") + " – " + out.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "; "), forKey: "lastSend")
                    objectWillChange.send()
                }
            }
        }
    }
}
