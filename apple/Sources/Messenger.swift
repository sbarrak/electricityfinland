import Foundation

enum Force { case all, whatsapp, email }

/// Delivery: WhatsApp through CallMeBot, email through EmailJS (the same services as the web app's standalone mode).
enum Sender {
    /// Send m to the recipients. force nil = scheduled message (respects the WhatsApp / Email switches),
    /// otherwise a test. Returns "<who> WhatsApp|email" -> "sent" | "failed: ..." | "skipped: ...".
    static func notify(_ s: MessageSettings, _ m: Composed, force: Force? = nil) async -> [String: String] {
        var out: [String: String] = [:]
        let wa = force == .all || force == .whatsapp || (force == nil && s.waOn)
        let em = force == .all || force == .email || (force == nil && s.emailOn)
        for r in s.recipients {
            let who = !r.name.isEmpty ? r.name : !r.phone.isEmpty ? r.phone : r.email
            if wa && !r.phone.isEmpty {
                if r.apikey.isEmpty {
                    out["\(who) WhatsApp"] = force != nil ? "missing CallMeBot API key" : "skipped: no CallMeBot API key"
                } else {
                    out["\(who) WhatsApp"] = await whatsapp(r, m.wa)
                }
            }
            if em && !r.email.isEmpty {
                if !Msg.emailJSReady(s) {
                    out["\(who) email"] = force != nil ? "EmailJS not configured" : "skipped: EmailJS not configured"
                } else {
                    out["\(who) email"] = await email(s, to: r.email, m)
                }
            }
        }
        if out.isEmpty {
            out["info"] = force == nil && !(wa || em) ? "the WhatsApp and Email switches are both off"
                : force == .whatsapp ? "the recipients have no WhatsApp number"
                : force == .email ? "the recipients have no email address"
                : "no recipient with a WhatsApp number or email address"
        }
        return out
    }

    /// What CallMeBot answered, without the number and message it echoes first: the reason comes after them.
    private static func reason(_ page: String) -> String {
        var text = page
        for pattern in ["(?s)<p>(Message to|Text to send):.*?(?=<p|$)", "<[^>]*>"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
    }

    private static func whatsapp(_ r: Recipient, _ text: String) async -> String {
        do {
            for (i, part) in Msg.waParts(text).enumerated() {
                if i > 0 { try? await Task.sleep(nanoseconds: 3_000_000_000) }   // CallMeBot rate limit
                let u = "https://api.callmebot.com/whatsapp.php?phone=\(Msg.urlEncode(r.phone))&apikey=\(Msg.urlEncode(r.apikey))&text=\(Msg.urlEncode(part))"
                guard let url = URL(string: u) else { return "failed: invalid number or key" }
                var req = URLRequest(url: url); req.timeoutInterval = 30
                let (data, resp) = try await URLSession.shared.data(for: req)
                let page = String(decoding: data, as: UTF8.self)
                // errors can be 2xx too: an invalid key answers 203, a used-up quota says "Message not sent"
                if let h = resp as? HTTPURLResponse, h.statusCode != 200 || page.localizedCaseInsensitiveContains("message not sent") {
                    return "failed: CallMeBot answered \(h.statusCode) \(reason(page))"
                }
            }
            return "sent (check the phone)"
        } catch { return "failed: \(error.localizedDescription)" }
    }

    private static func email(_ s: MessageSettings, to: String, _ m: Composed) async -> String {
        guard let url = URL(string: "https://api.emailjs.com/api/v1.0/email/send") else { return "failed" }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"; req.timeoutInterval = 30
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["service_id": s.ejsService, "template_id": s.ejsTemplate, "user_id": s.ejsKey,
                                   "template_params": ["to_email": to, "subject": m.subject, "message": m.text]]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                return "failed: " + (String(data: data, encoding: .utf8) ?? "HTTP \(h.statusCode)")
            }
            return "sent"
        } catch { return "failed: \(error.localizedDescription)" }
    }
}

/// Sends the scheduled messages whenever new prices have been fetched (app open, every 5 min while it runs, iOS background refresh).
@MainActor
final class Messenger: ObservableObject {
    static let shared = Messenger()
    @Published var last: LastSend?
    private var busy = false

    init() {
        if let d = UserDefaults.standard.data(forKey: "lastSend"), let l = try? JSONDecoder().decode(LastSend.self, from: d) { last = l }
    }

    private func loadState() -> SendState {
        if let d = UserDefaults.standard.data(forKey: "sendState"), let s = try? JSONDecoder().decode(SendState.self, from: d) { return s }
        return SendState()
    }
    private func save(_ state: SendState) {
        if let d = try? JSONEncoder().encode(state) { UserDefaults.standard.set(d, forKey: "sendState") }
        if let d = last.flatMap({ try? JSONEncoder().encode($0) }) { UserDefaults.standard.set(d, forKey: "lastSend") }
    }

    func run(store: PriceStore, now: Date = Date()) async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        let s = store.messages
        guard Msg.canSend(s) else { return }   // nothing set up: nothing is sent and nothing fails
        var state = loadState()
        let due = Msg.dueMessages(s, store.msgContext(), published: store.publishedSlots, forecast: store.forecastSlots, state: state, now: now)
        for d in due {
            let out = await Sender.notify(s, d.msg)
            Msg.record(&state, &last, due: d, out: out, now: Date())
            save(state)
        }
    }

    /// A test message with the prices from now on, sent right away.
    func sendTest(store: PriceStore, force: Force) async -> [String: String] {
        let a = (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600
        let msg = Msg.periodMessage(store.msgContext(), published: store.publishedSlots, forecast: store.forecastSlots, a: a, b: a + 90000, test: true)
            ?? Composed(subject: "[TEST] Electricity prices", wa: "TEST MESSAGE", text: "TEST MESSAGE", alert: false)
        return await Sender.notify(store.messages, msg, force: force)
    }
}
