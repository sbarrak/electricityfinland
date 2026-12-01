import Foundation
import SwiftUI

struct Place: Codable, Equatable {
    var name = "Helsinki"
    var lat = 60.1699
    var lon = 24.9384
}

struct WeatherHour: Equatable {
    var code: Int
    var temp: Double
    var wind: Double      // m/s
    var isDay: Bool

    /// SF Symbol for a WMO weather code.
    var symbol: String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55: return "cloud.drizzle.fill"
        case 56, 57, 66, 67: return "cloud.sleet.fill"
        case 61, 63, 65: return "cloud.rain.fill"
        case 80, 81, 82: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
    var words: String {
        switch code {
        case 0: return "Clear"
        case 1, 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57, 66, 67: return "Sleet"
        case 61, 63, 65, 80, 81, 82: return "Rain"
        case 71, 73, 75, 77, 85, 86: return "Snow"
        case 95, 96, 99: return "Thunder"
        default: return "Cloudy"
        }
    }
}

enum WeatherAPI {
    static func hourFloor(_ d: Date) -> Date { Date(timeIntervalSince1970: floor(d.timeIntervalSince1970 / 3600) * 3600) }

    private static func json(_ url: URL) async throws -> [String: Any] {
        var req = URLRequest(url: url); req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw URLError(.badServerResponse) }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Hourly weather: 2 days back, 8 days ahead. Same Open-Meteo source as the web app.
    static func fetch(_ p: Place) async throws -> [Date: WeatherHour] {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(p.lat)), .init(name: "longitude", value: String(p.lon)),
            .init(name: "hourly", value: "weather_code,temperature_2m,wind_speed_10m,is_day"),
            .init(name: "wind_speed_unit", value: "ms"), .init(name: "timeformat", value: "unixtime"),
            .init(name: "timezone", value: "GMT"), .init(name: "past_days", value: "2"), .init(name: "forecast_days", value: "8"),
        ]
        return try parseHourly(try await json(c.url!))
    }

    static func parseHourly(_ j: [String: Any]) throws -> [Date: WeatherHour] {
        let h = j["hourly"] as? [String: Any] ?? [:]
        let time = h["time"] as? [Double] ?? (h["time"] as? [Int])?.map(Double.init) ?? []
        func col(_ k: String) -> [Double?] { (h[k] as? [Any] ?? []).map { ($0 as? NSNumber)?.doubleValue } }
        let code = col("weather_code"), temp = col("temperature_2m"), wind = col("wind_speed_10m"), day = col("is_day")
        var out: [Date: WeatherHour] = [:]
        for (i, t) in time.enumerated() where i < code.count && i < temp.count && i < wind.count && i < day.count {
            guard let cd = code[i], let tp = temp[i], let w = wind[i] else { continue }
            out[Date(timeIntervalSince1970: t)] = WeatherHour(code: Int(cd), temp: tp, wind: w, isDay: (day[i] ?? 1) > 0)
        }
        return out
    }

    /// Older hours from the Open-Meteo archive.
    static func fetchArchive(_ p: Place, from: Date, to: Date) async throws -> [Date: WeatherHour] {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "GMT")
        var c = URLComponents(string: "https://archive-api.open-meteo.com/v1/archive")!
        c.queryItems = [
            .init(name: "latitude", value: String(p.lat)), .init(name: "longitude", value: String(p.lon)),
            .init(name: "hourly", value: "weather_code,temperature_2m,wind_speed_10m,is_day"),
            .init(name: "wind_speed_unit", value: "ms"), .init(name: "timeformat", value: "unixtime"), .init(name: "timezone", value: "GMT"),
            .init(name: "start_date", value: f.string(from: from)), .init(name: "end_date", value: f.string(from: to)),
        ]
        return try parseHourly(try await json(c.url!))
    }

    /// Finnish wind power forecast, MW per hour (nordpool-predict-fi).
    static func fetchWindPower() async throws -> [Date: Double] {
        var req = URLRequest(url: URL(string: "https://raw.githubusercontent.com/vividfog/nordpool-predict-fi/main/deploy/windpower.json")!)
        req.timeoutInterval = 20
        let (data, _) = try await URLSession.shared.data(for: req)
        let arr = try JSONSerialization.jsonObject(with: data) as? [[Double]] ?? []
        var out: [Date: Double] = [:]
        for x in arr where x.count >= 2 { out[Date(timeIntervalSince1970: x[0] / 1000)] = x[1] }
        return out
    }

    /// Search places in Finland by name.
    static func search(_ name: String) async throws -> [Place] {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "6"),
                        .init(name: "language", value: "en"), .init(name: "countryCode", value: "FI")]
        let rs = (try await json(c.url!))["results"] as? [[String: Any]] ?? []
        return rs.compactMap {
            guard let n = $0["name"] as? String, let la = $0["latitude"] as? Double, let lo = $0["longitude"] as? Double else { return nil }
            let region = ($0["admin1"] as? String).map { ", \($0)" } ?? ""
            return Place(name: n + region, lat: la, lon: lo)
        }
    }
}
