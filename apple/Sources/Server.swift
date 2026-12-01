import Foundation

/// Optional mode: use your self-hosted server (app/main.py) instead of the public feeds.
/// The server keeps the prices, estimates, weather, consumption and each user's settings; this app logs in and shows them.
@MainActor
final class Server: ObservableObject {
    static let shared = Server()
    private let d = UserDefaults.standard

    @Published var message: String?
    @Published var loggedIn = false
    @Published var isAdmin = false
    @Published var mustChange = false
    @Published var users: [ServerUser] = []

    var baseURL: String { get { d.string(forKey: "serverURL") ?? "" } set { objectWillChange.send(); d.set(newValue, forKey: "serverURL") } }
    var username: String { get { d.string(forKey: "serverUser") ?? "" } set { objectWillChange.send(); d.set(newValue, forKey: "serverUser") } }
    var useServer: Bool { get { d.bool(forKey: "useServer") } set { objectWillChange.send(); d.set(newValue, forKey: "useServer") } }
    var enabled: Bool { useServer && !baseURL.isEmpty && loggedIn }

    struct ServerUser: Identifiable, Decodable { let id: Int; let username: String; let is_admin: Bool; let must_change: Bool }
    struct Failure: LocalizedError { let errorDescription: String? }

    func url(_ path: String) throws -> URL {
        var b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !b.contains("://") { b = "https://" + b }
        while b.hasSuffix("/") { b.removeLast() }
        guard let u = URL(string: b + path) else { throw Failure(errorDescription: "The server address is not valid.") }
        return u
    }

    @discardableResult
    func call(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Any {
        var req = URLRequest(url: try url(path)); req.httpMethod = method; req.timeoutInterval = 30
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body); req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        if code == 401 { loggedIn = false; throw Failure(errorDescription: "Not logged in.") }
        if !(200..<300).contains(code) {
            let detail = ((json as? [String: Any])?["detail"] as? String) ?? "HTTP \(code)"
            throw Failure(errorDescription: detail)
        }
        return json
    }

    func login(password: String) async {
        do {
            let r = try await call("POST", "/api/login", body: ["username": username, "password": password]) as? [String: Any]
            mustChange = r?["must_change"] as? Bool ?? false
            loggedIn = true
            message = mustChange ? "Logged in. Choose your own username and password in the web app first (Settings → Account), then log in again." : "Logged in."
            await me()
            if !mustChange { await PriceStore.shared.pullServerSettings(); await PriceStore.shared.refresh() }
        } catch { loggedIn = false; message = error.localizedDescription }
    }

    func me() async {
        if let r = try? await call("GET", "/api/me") as? [String: Any] { isAdmin = r["is_admin"] as? Bool ?? false }
    }

    func logout() async {
        _ = try? await call("POST", "/api/logout")
        loggedIn = false; isAdmin = false; users = []; message = "Logged out."
    }

    // admin: users
    func loadUsers() async {
        do {
            let r = try await call("GET", "/api/users")
            users = try JSONDecoder().decode([ServerUser].self, from: JSONSerialization.data(withJSONObject: r))
        } catch { message = error.localizedDescription }
    }
    func addUser(_ name: String, _ pw: String) async {
        do { try await call("POST", "/api/users", body: ["username": name, "password": pw]); await loadUsers(); message = "User added. They choose their own password at first login." }
        catch { message = error.localizedDescription }
    }
    func resetPassword(_ u: ServerUser, _ pw: String) async {
        do { try await call("POST", "/api/users/\(u.id)/password", body: ["password": pw]); await loadUsers(); message = "Temporary password set." }
        catch { message = error.localizedDescription }
    }
    func removeUser(_ u: ServerUser) async {
        do { try await call("DELETE", "/api/users/\(u.id)"); await loadUsers() } catch { message = error.localizedDescription }
    }
    func changeAccount(current: String, newName: String, newPassword: String) async {
        do {
            try await call("POST", "/api/account", body: ["password": current, "new_username": newName, "new_password": newPassword])
            username = newName; message = "Account changed."
        } catch { message = error.localizedDescription }
    }
}

extension PriceStore {
    private func pairs(_ any: Any?) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for row in (any as? [[Any]]) ?? [] where row.count >= 2 {
            if let t = (row[0] as? NSNumber)?.intValue, let v = (row[1] as? NSNumber)?.doubleValue { out[t] = v }
        }
        return out
    }

    func refreshFromServer() async {
        loading = true; defer { loading = false }
        do {
            let o = try await Server.shared.call("GET", "/api/data?days_back=400") as? [String: Any] ?? [:]
            var wx: [Date: WeatherHour] = [:]
            for row in (o["weather"] as? [[Any]]) ?? [] where row.count >= 9 {
                guard let t = (row[0] as? NSNumber)?.doubleValue, let code = (row[1] as? NSNumber)?.intValue,
                      let temp = (row[2] as? NSNumber)?.doubleValue, let ms = (row[3] as? NSNumber)?.doubleValue else { continue }
                wx[Date(timeIntervalSince1970: t)] = WeatherHour(code: code, temp: temp, wind: ms, isDay: ((row[8] as? NSNumber)?.intValue ?? 1) == 1)
            }
            weather.merge(wx) { $1 }
            merge(actual: pairs(o["actual"]), forecast: pairs(o["forecast"]), wind: pairs(o["wind"]), windActual: pairs(o["wind_actual"]), allForecast: true)
            let c = pairs(o["consumption"])
            if !c.isEmpty { snap.consumption = c; applySnapshot(); save() }
            error = nil; updated = Date()
            await applyAlarms()
        } catch { self.error = "Server: \(error.localizedDescription)" }
    }

    /// Take the user's settings from the server (costs, limits, weather place, colour, layout).
    func pullServerSettings() async {
        guard let o = try? await Server.shared.call("GET", "/api/data?days_back=1") as? [String: Any], let s = o["settings"] as? [String: Any] else { return }
        func num(_ k: String) -> Double? { (s[k] as? NSNumber)?.doubleValue }
        var c = settings
        if let v = num("vat") { c.vat = v }; if let v = num("margin") { c.margin = v }
        if let v = num("transfer_day") { c.transferDay = v }; if let v = num("transfer_night") { c.transferNight = v }
        if let v = num("night_start") { c.nightStart = Int(v) }; if let v = num("night_end") { c.nightEnd = Int(v) }
        if let v = num("tax") { c.tax = v }; if let v = num("other") { c.other = v }
        if let v = num("high") { c.highLimit = v }; if let v = num("low") { c.lowLimit = v }
        if let v = num("monthly_provider") { c.monthlyProvider = v }; if let v = num("monthly_transfer") { c.monthlyTransfer = v }
        if let v = num("monthly_kwh") { c.monthlyKwh = v }; if let v = s["spread_monthly"] as? Bool { c.spreadMonthly = v }
        settings = c
        if let b = s["alarm_basis"] as? String { alarms.basisTotal = b != "spot" }
        if let v = s["alarm_vat"] as? Bool { alarms.basisVAT = v }
        if let n = s["wx_place"] as? String, let la = num("wx_lat"), let lo = num("wx_lon") { place = Place(name: n, lat: la, lon: lo) }
        if let col = s["price_color"] as? String { UserDefaults.standard.set(col, forKey: "priceColor") }
        if let l = s["ui_layout"] as? String, AppLayout(rawValue: l.capitalized) != nil { UserDefaults.standard.set(l.capitalized, forKey: "layout") }
    }

    /// Save the settings that exist on the server back to it, so the web app and this app agree.
    func pushServerSettings() async {
        let c = settings
        let body: [String: Any] = ["vat": c.vat, "margin": c.margin, "transfer_day": c.transferDay, "transfer_night": c.transferNight,
            "night_start": c.nightStart, "night_end": c.nightEnd, "tax": c.tax, "other": c.other, "high": c.highLimit, "low": c.lowLimit,
            "monthly_provider": c.monthlyProvider, "monthly_transfer": c.monthlyTransfer, "monthly_kwh": c.monthlyKwh, "spread_monthly": c.spreadMonthly,
            "alarm_basis": alarms.basisTotal ? "total" : "spot", "alarm_vat": alarms.basisVAT,
            "price_color": UserDefaults.standard.string(forKey: "priceColor") ?? "",
            "ui_layout": (UserDefaults.standard.string(forKey: "layout") ?? "Signal").lowercased()]
        do { try await Server.shared.call("PUT", "/api/settings", body: body); Server.shared.message = "Settings saved on the server." }
        catch { Server.shared.message = "Could not save: \(error.localizedDescription)" }
    }
}
