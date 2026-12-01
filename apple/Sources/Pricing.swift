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
    var monthlyProvider = 0.0   // EUR / month
    var monthlyTransfer = 0.0   // EUR / month
    var monthlyKwh = 0.0        // kWh / month, to spread the monthly fees over
    var spreadMonthly = false   // add the monthly fees to the price per kWh

    init() {}
    init(from decoder: Decoder) throws {   // older saved settings lack the newer keys
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys, _ kp: WritableKeyPath<CostSettings, T>, _ s: inout CostSettings) {
            if let x = try? c.decodeIfPresent(T.self, forKey: k) { s[keyPath: kp] = x }
        }
        var s = CostSettings()
        get(.vat, \.vat, &s); get(.margin, \.margin, &s); get(.transferDay, \.transferDay, &s)
        get(.transferNight, \.transferNight, &s); get(.nightStart, \.nightStart, &s); get(.nightEnd, \.nightEnd, &s)
        get(.tax, \.tax, &s); get(.other, \.other, &s); get(.highLimit, \.highLimit, &s); get(.lowLimit, \.lowLimit, &s)
        get(.includeVAT, \.includeVAT, &s); get(.totalCost, \.totalCost, &s)
        get(.monthlyProvider, \.monthlyProvider, &s); get(.monthlyTransfer, \.monthlyTransfer, &s)
        get(.monthlyKwh, \.monthlyKwh, &s); get(.spreadMonthly, \.spreadMonthly, &s)
        self = s
    }
}

enum Finland {
    static let tz = TimeZone(identifier: "Europe/Helsinki")!
    static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = tz; return c }
    static func hour(_ d: Date) -> Int { calendar.component(.hour, from: d) }
}

struct PriceParts {
    var spotEx: Double, vatOnSpot: Double, margin: Double, other: Double
    var transferFee: Double, tax: Double, night: Bool, k: Double
    var monthly = 0.0        // monthly fees per kWh (when spread over the use)
    var monthlyTransfer = 0.0   // the transfer part of `monthly`
    var spotIn: Double { spotEx + vatOnSpot }
    var total: Double { spotIn + margin + other + transferFee + tax + monthly }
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
        let per = spreadMonthly && monthlyKwh > 0 ? 100 / monthlyKwh : 0
        return PriceParts(spotEx: spot, vatOnSpot: spotIn - spot, margin: margin, other: other,
                          transferFee: night ? transferNight : transferDay, tax: tax, night: night, k: k,
                          monthly: (monthlyProvider + monthlyTransfer) * per, monthlyTransfer: monthlyTransfer * per)
    }

    /// The price shown in the app, c/kWh, per the chosen basis.
    func value(_ d: Date, spot: Double) -> Double {
        let p = parts(d, spot: spot), f = includeVAT ? 1 : 1 / p.k
        if !totalCost { return includeVAT ? p.spotIn : p.spotEx }
        return (includeVAT ? p.spotIn : p.spotEx) + (p.total - p.spotIn) * f
    }
}
