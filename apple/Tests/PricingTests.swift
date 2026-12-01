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

final class ZipTests: XCTestCase {
    func testWriteThenRead() {
        let z = Zip.write([("a.txt", Data("hello".utf8)), ("dir/b.xml", Data("<x/>".utf8))])
        let r = Zip.read(z)
        XCTAssertEqual(String(data: r["a.txt"] ?? Data(), encoding: .utf8), "hello")
        XCTAssertEqual(String(data: r["dir/b.xml"] ?? Data(), encoding: .utf8), "<x/>")
    }
    func testCRC() { XCTAssertEqual(Zip.crc32(Data("123456789".utf8)), 0xCBF43926) }
    func testXlsxIsAZipWithASheet() {
        let r = Zip.read(TableExport.xlsx(["a", "b"], [["1", "x & y"]]))
        let sheet = String(data: r["xl/worksheets/sheet1.xml"] ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(sheet.contains("<v>1.0</v>")); XCTAssertTrue(sheet.contains("x &amp; y"))
    }
    func testCSVQuoting() {
        XCTAssertEqual(TableExport.csv(["a"], [["x,y"], ["q\"z"]]), "a\n\"x,y\"\n\"q\"\"z\"\n")
    }
}

@MainActor final class SettingsCompatTests: XCTestCase {
    func testOldSavedSettingsStillDecode() throws {
        let old = #"{"vat":24,"margin":1,"transferDay":2,"transferNight":1,"nightStart":22,"nightEnd":7,"tax":2.8,"other":0,"highLimit":20,"lowLimit":2,"includeVAT":true,"totalCost":true}"#
        let s = try JSONDecoder().decode(CostSettings.self, from: Data(old.utf8))
        XCTAssertEqual(s.vat, 24); XCTAssertEqual(s.monthlyProvider, 0); XCTAssertFalse(s.spreadMonthly)
    }
    func testMonthlyFeesSpreadOverUse() {
        var s = CostSettings(); s.spreadMonthly = true; s.monthlyKwh = 1000; s.monthlyProvider = 3; s.monthlyTransfer = 7; s.tax = 0
        // 10 EUR over 1000 kWh = 1 c/kWh
        XCTAssertEqual(s.parts(Date(), spot: 0).monthly, 1, accuracy: 1e-9)
    }
    func testBucketsGroupBars() {
        let store = PriceStore()
        let day = Finland.calendar.startOfDay(for: Date()).addingTimeInterval(-86400 * 3)
        let pts = (0..<8).map { PricePoint(date: day.addingTimeInterval(Double($0) * 900), spot: Double($0), isForecast: false) }
        var s = CostSettings(); s.vat = 0; s.tax = 0; s.totalCost = false; store.settings = s
        let hourly = store.bars(pts, bucket: .hour)
        XCTAssertEqual(hourly.count, 2)
        XCTAssertEqual(hourly[0].value, 1.5, accuracy: 1e-9)
        XCTAssertEqual(hourly[0].lo, 0); XCTAssertEqual(hourly[0].hi, 3)
    }
}

final class ConsumptionImportTests: XCTestCase {
    func testFinnishCSVWithDecimalComma() throws {
        let csv = "Aika;Kulutus (kWh)\n1.1.2025 0:00;1,5\n1.1.2025 1:00;2,25\n"
        let r = try ConsumptionImport.parse(Data(csv.utf8), fileName: "a.csv")
        XCTAssertEqual(r.count, 2); XCTAssertEqual(r.values.reduce(0, +), 3.75, accuracy: 1e-9)
        let t = ISO8601DateFormatter().date(from: "2024-12-31T22:00:00Z")!   // 00:00 Finnish time
        XCTAssertEqual(r[Int(t.timeIntervalSince1970)] ?? -1, 1.5, accuracy: 1e-9)
    }
    func testDatahubISOWithProductionSkippedAndMetersAdded() throws {
        let csv = "Metering point GSRN,Product type,Start time,Quantity,Quantity unit\n"
            + "1,8716867000030,2025-01-01T00:00:00Z,1.0,kWh\n2,8716867000030,2025-01-01T00:00:00Z,0.5,kWh\n1,8716867000020,2025-01-01T00:00:00Z,9.0,kWh\n"
        let r = try ConsumptionImport.parse(Data(csv.utf8), fileName: "d.csv")
        XCTAssertEqual(r.values.reduce(0, +), 1.5, accuracy: 1e-9)
    }
    func testWhUnit() throws {
        let csv = "Time,Energy (Wh)\n2025-01-01T00:00:00Z,1500\n"
        XCTAssertEqual(try ConsumptionImport.parse(Data(csv.utf8), fileName: "w.csv").values.first ?? 0, 1.5, accuracy: 1e-9)
    }
    func testXlsxRoundTripThroughOurWriter() throws {
        let x = TableExport.xlsx(["Aika", "Kulutus (kWh)"], [["1.1.2025 0:00", "2.5"], ["1.1.2025 1:00", "1"]])
        let r = try ConsumptionImport.parse(x, fileName: "a.xlsx")
        XCTAssertEqual(r.values.reduce(0, +), 3.5, accuracy: 1e-9)
    }
}

final class MessageTests: XCTestCase {
    func rows() -> [Messages.Row] {   // 4 hours from a fixed time: 5, 25, 30, 1 c/kWh
        let a = 1_800_000_000 / 3600 * 3600
        return [5.0, 25, 30, 1].enumerated().map { (a + $0.offset * 3600, $0.element) }
    }
    func testComposeFindsHighAndLowPeriods() {
        let a = 1_800_000_000 / 3600 * 3600
        var cost = CostSettings(); cost.highLimit = 20; cost.lowLimit = 2
        let m = Messages.compose(ms: MessageSettings(), cost: cost, basis: "total", rows: rows(), a: a, b: a + 4 * 3600)
        XCTAssertNotNil(m); XCTAssertTrue(m!.alert)
        XCTAssertTrue(m!.text.contains("highest 30.00")); XCTAssertTrue(m!.text.contains("lowest 1.00"))
        XCTAssertTrue(m!.subject.hasSuffix("price alert"))
    }
    func testNoAlertWithinLimits() {
        let a = 1_800_000_000 / 3600 * 3600
        let m = Messages.compose(ms: MessageSettings(), cost: CostSettings(), basis: "total", rows: [(a, 5), (a + 3600, 6)], a: a, b: a + 7200)
        XCTAssertFalse(m!.alert); XCTAssertTrue(m!.text.contains("No prices above"))
    }
    func testWhatsAppPartsStayShort() {
        let text = (0..<80).map { "\(String(format: "%02d", $0 % 24)):00  \(10 + $0).55" }.joined(separator: "\n")
        let parts = Messages.waParts(text)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { Messages.waLen($0) <= Messages.waChunk })
    }
    func testRoundingHalfUp() { XCTAssertEqual(Messages.rnd(2.345, 2), 2.35); XCTAssertEqual(Messages.rnd(20.0, 2), 20.0) }
}
