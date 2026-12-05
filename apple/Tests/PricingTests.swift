import XCTest
@testable import ElectricityFinland

final class PricingTests: XCTestCase {
    func testTotalIncludesVATFeesAndTax() {
        var s = CostSettings(); s.transferDay = 3; s.margin = 0.5
        let noon = ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z")!  // 12:00 Finnish time, day rate
        // spot 10 -> 12.55 incl. VAT, + 0.5 margin + 3 transfer + 2.827 tax
        XCTAssertEqual(s.value(noon, spot: 10), 12.55 + 0.5 + 3 + 2.827, accuracy: 1e-9)
    }
    func testNegativePriceHasNoVAT() {
        let s = CostSettings()
        XCTAssertEqual(s.parts(Date(), spot: -4).vatOnSpot, 0, accuracy: 1e-9)
    }
    func testNightRateUsesFinnishHour() {
        var s = CostSettings(); s.transferDay = 3; s.transferNight = 1
        let night = ISO8601DateFormatter().date(from: "2026-12-01T21:00:00Z")!  // 23:00 Finnish time
        XCTAssertTrue(s.isNight(night))
        XCTAssertEqual(s.parts(night, spot: 0).transferFee, 1)
    }
    func testSpotOnlyExcludingVAT() {
        var s = CostSettings(); s.totalCost = false; s.includeVAT = false
        XCTAssertEqual(s.value(Date(), spot: 7), 7, accuracy: 1e-9)
    }
}

final class AlarmTests: XCTestCase {
    func d(_ m: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(m) * 60) }
    func testGroupsConsecutiveHighAndLow() {
        let v: [(date: Date, value: Double)] = [(d(0), 5), (d(15), 25), (d(30), 30), (d(45), 5), (d(60), 1), (d(75), 25)]
        let p = Alarms.periods(v, step: 900, high: 20, low: 2)
        XCTAssertEqual(p.count, 3)
        XCTAssertEqual(p[0], AlarmPeriod(kind: .high, start: d(15), end: d(45), extreme: 30))
        XCTAssertEqual(p[1].kind, .low); XCTAssertEqual(p[1].extreme, 1)
        XCTAssertEqual(p[2].start, d(75))
    }
    func testGapSplitsPeriods() {
        let v: [(date: Date, value: Double)] = [(d(0), 25), (d(120), 25)]
        XCTAssertEqual(Alarms.periods(v, step: 900, high: 20, low: nil).count, 2)
    }
    func testLimitComparedAsShown() {
        let v: [(date: Date, value: Double)] = [(d(0), 19.996)]   // shows as 20.00
        XCTAssertEqual(Alarms.periods(v, step: 900, high: 20, low: nil).count, 1)
    }
    func testDayMessageListsEveryHourAndAveragesQuarters() {
        let start = Finland.calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let v = (0..<8).map { (date: start.addingTimeInterval(Double($0) * 900), value: Double($0 < 4 ? 2 : 6)) }
        let m = Alarms.dayMessage(v, basis: "total")!
        XCTAssertTrue(m.contains("00:00  2.00")); XCTAssertTrue(m.contains("01:00  6.00")); XCTAssertTrue(m.contains("lowest"))
    }
    func testCoversDayNeedsTheLastHour() {
        let s = Finland.calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)), e = s.addingTimeInterval(86400)
        XCTAssertTrue(Alarms.coversDay(first: s, last: e.addingTimeInterval(-900), start: s, end: e))
        XCTAssertFalse(Alarms.coversDay(first: s, last: s.addingTimeInterval(12 * 3600), start: s, end: e))
    }
    func testDuration() { XCTAssertEqual(Alarms.duration(3 * 3600 + 900), "3 h 15 min") }
}

final class WeatherTests: XCTestCase {
    func testSymbols() {
        XCTAssertEqual(WeatherHour(code: 0, temp: 1, wind: 1, isDay: false).symbol, "moon.stars.fill")
        XCTAssertEqual(WeatherHour(code: 73, temp: -3, wind: 2, isDay: true).words, "Snow")
        XCTAssertEqual(WeatherHour(code: 66, temp: 0, wind: 2, isDay: true).words, "Sleet")
    }
    func testHourFloor() {
        let d = Date(timeIntervalSince1970: 3600 * 100 + 1234)
        XCTAssertEqual(WeatherAPI.hourFloor(d).timeIntervalSince1970, 3600 * 100)
    }
}

@MainActor final class WindowTests: XCTestCase {
    func testCheapestWindowPicksLowestAverage() {
        let store = PriceStore()
        let t0 = Date().addingTimeInterval(3600)
        store.points = [10, 10, 1, 1, 10].enumerated().map { PricePoint(date: t0.addingTimeInterval(Double($0.offset) * 3600), spot: $0.element, isForecast: false) }
        var s = CostSettings(); s.vat = 0; s.tax = 0; s.totalCost = false; store.settings = s
        let w = store.cheapestWindow(hours: 2)
        XCTAssertEqual(w?.start, t0.addingTimeInterval(2 * 3600))
        XCTAssertEqual(w!.avg, 1, accuracy: 1e-9)
    }
}
