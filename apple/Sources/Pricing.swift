import Foundation

/// Cost settings. Fees are c/kWh incl. VAT, monthly fees in EUR. Mirrors web/costs.js.
struct CostSettings: Codable, Equatable {
    var vat = 25.5
    var margin = 0.0
    var transferDay = 0.0
    var transferNight = 0.0
    var nightStart = 22
    var nightEnd = 7
    var tax = 2.827
    var other = 0.0
    var highLimit = 20.0
    var lowLimit = 2.0
    var includeVAT = true
    var totalCost = true   // false = spot only
}

enum Finland {
    static let tz = TimeZone(identifier: "Europe/Helsinki")!
    static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }
    static func hour(_ d: Date) -> Int { calendar.component(.hour, from: d) }
}

struct PriceParts {
    var spotEx: Double, vatOnSpot: Double, margin: Double, other: Double
    var transferFee: Double, tax: Double, night: Bool, k: Double
    var spotIn: Double { spotEx + vatOnSpot }
    var total: Double { spotIn + margin + other + transferFee + tax }
}

extension CostSettings {
    func isNight(_ d: Date) -> Bool {
        let h = Finland.hour(d)
        return nightStart > nightEnd ? (h >= nightStart || h < nightEnd) : (nightStart <= h && h < nightEnd)
    }

    /// `spot` in c/kWh excluding VAT.
    func parts(_ d: Date, spot: Double) -> PriceParts {
        let k = 1 + vat / 100, night = isNight(d)
        let spotIn = spot > 0 ? spot * k : spot  // no VAT on negative prices
        return PriceParts(spotEx: spot, vatOnSpot: spotIn - spot, margin: margin, other: other,
                          transferFee: night ? transferNight : transferDay, tax: tax, night: night, k: k)
    }

    /// The price shown in the app, c/kWh, per the chosen basis.
    func value(_ d: Date, spot: Double) -> Double {
        let p = parts(d, spot: spot), f = includeVAT ? 1 : 1 / p.k
        if !totalCost { return includeVAT ? p.spotIn : p.spotEx }
        return (includeVAT ? p.spotIn : p.spotEx) + (p.total - p.spotIn) * f
    }
}
