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

final class MessagingTests: XCTestCase {
    func ts(_ iso: String) -> Double { ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970 }
    /// 15-minute slots from `from` to `to` (inclusive), all at `v` c/kWh.
    func slots(_ from: String, _ to: String, _ v: Double) -> [Slot] {
        stride(from: ts(from), through: ts(to), by: 900).map { Slot(t: $0, v: v) }
    }
    var ctx: MsgContext { var c = MsgContext(); c.basis = "spot incl. VAT"; return c }

    func testFillKeepsUnknownPlaceholders() {
        XCTAssertEqual(Msg.fill("{a} and {b} {a}", ["a": "1"]), "1 and {b} 1")
    }

    func testComposeHasSummaryAndHourlyRows() {
        // Tue 10.11.2026 00:00-23:59 Finnish time = 22:00Z the day before ... 21:45Z
        let rows = slots("2026-11-09T22:00:00Z", "2026-11-10T21:45:00Z", 5)
        let m = Msg.compose(ctx, rows: rows, a: ts("2026-11-09T22:00:00Z"), b: ts("2026-11-10T22:00:00Z"), to: ts("2026-11-10T22:00:00Z") - 60)!
        XCTAssertTrue(m.text.contains("Tue 10.11. 00:00 – Tue 10.11. 23:59"))
        XCTAssertTrue(m.text.contains("00:00  5.00")); XCTAssertTrue(m.text.contains("23:00  5.00"))
        XCTAssertEqual(m.subject, "Electricity prices Tue 10.11.")
        XCTAssertFalse(m.alert)
        XCTAssertTrue(m.text.contains("No prices above 20 or below 2 c/kWh in this period."))
    }

    func testComposeMarksHoursAtOrPastTheLimit() {
        var rows = slots("2026-11-09T22:00:00Z", "2026-11-10T21:45:00Z", 5)
        for i in rows.indices where rows[i].t >= ts("2026-11-10T06:00:00Z") && rows[i].t < ts("2026-11-10T08:00:00Z") { rows[i].v = 30 }
        let m = Msg.compose(ctx, rows: rows, a: ts("2026-11-09T22:00:00Z"), b: ts("2026-11-10T22:00:00Z"))!
        XCTAssertTrue(m.alert)
        XCTAssertTrue(m.subject.hasSuffix("· price alert"))
        XCTAssertTrue(m.text.contains("08:00  30.00 ⬆️ +10.00") && m.text.contains("09:00  30.00 ⬆️ +10.00"))
        XCTAssertTrue(m.text.contains("Above 20 c/kWh: Tue 10.11. 08:00–10:00 (2 h), highest 30.00"))
        XCTAssertTrue(m.wa.contains("*⬆️ Above 20 c/kWh: Tue 10.11. 08:00–10:00 (2 h)"))   // WhatsApp: the limit line, not every hour
        XCTAssertFalse(m.wa.contains("08:00  30.00 ⬆️"))
    }

    func testWhatsAppHasTheCheapestAndMostExpensiveHoursInOnePartAndEmailEveryHour() {
        var rows = slots("2026-11-09T22:00:00Z", "2026-11-11T21:45:00Z", 7)
        for i in rows.indices where rows[i].t >= ts("2026-11-10T09:00:00Z") && rows[i].t < ts("2026-11-10T10:00:00Z") { rows[i].v = 3 }
        let m = Msg.compose(ctx, rows: rows, a: ts("2026-11-09T22:00:00Z"), b: ts("2026-11-11T22:00:00Z"))!
        XCTAssertEqual(Msg.waParts(m.wa).count, 1)
        XCTAssertTrue(m.wa.contains("*Cheapest hours*\nTue 10.11. 11:00  3.00\n"))   // two days: the day is in front of the time
        XCTAssertTrue(m.wa.contains("*Most expensive hours*\n"))
        XCTAssertFalse(m.wa.contains("Hourly prices"))
        XCTAssertTrue(m.text.contains("Hourly prices") && m.text.contains("Wed 11.11.") && !m.text.contains("Cheapest hours"))
    }

    func testLongWhatsAppTextIsSplitInShortPartsAndKeepsEveryLine() {
        let text = (0..<200).map { "line \($0) with some more text" }.joined(separator: "\n")
        let parts = Msg.waParts(text)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { Msg.waLen($0) <= Msg.waChunk })
        XCTAssertEqual(parts.joined(separator: "\n"), text)
    }

    func testSendTimesAreValidAndDistinct() {
        var s = MessageSettings(); s.sendTimes = ["14:25", "14:25", "25:00"]
        XCTAssertEqual(Msg.scheduleTimes(s).map { $0.time }, ["14:25"])
        s.sendTimes = ["", "", ""]
        XCTAssertTrue(Msg.scheduleTimes(s).isEmpty)
    }

    func testSendTimeWaitsForTomorrowsPricesAndSendsOnce() {
        var s = MessageSettings(); s.tomorrowOn = false
        let today = slots("2026-11-09T22:00:00Z", "2026-11-10T21:45:00Z", 5)
        let both = slots("2026-11-09T22:00:00Z", "2026-11-11T21:45:00Z", 5)
        let at1425 = ISO8601DateFormatter().date(from: "2026-11-10T12:25:00Z")!   // 14:25 Finnish time
        func due(_ rows: [Slot], _ now: Date, _ st: SendState = SendState()) -> [Due] {
            Msg.dueMessages(s, ctx, published: rows, forecast: [], state: st, now: now)
        }
        XCTAssertTrue(due(both, at1425.addingTimeInterval(-60)).isEmpty)          // not yet time
        XCTAssertTrue(due(today, at1425).isEmpty)                                  // tomorrow is not there: wait
        let d = due(both, at1425)
        XCTAssertEqual(d.map { $0.time }, ["14:25"])
        XCTAssertTrue(due(both, at1425.addingTimeInterval(4 * 3600)).isEmpty)      // more than 3 h late
        var st = SendState(), last: LastSend?
        Msg.record(&st, &last, due: d[0], out: ["x WhatsApp": "sent (check the phone)"], now: at1425)
        XCTAssertTrue(due(both, at1425.addingTimeInterval(60), st).isEmpty)        // once
        XCTAssertEqual(last?.ok, true)
    }

    func testFailedDeliveryIsRetriedLaterAndGivenUp() {
        var s = MessageSettings(); s.tomorrowOn = false
        let both = slots("2026-11-09T22:00:00Z", "2026-11-11T21:45:00Z", 5)
        let t0 = ISO8601DateFormatter().date(from: "2026-11-10T12:25:00Z")!
        var st = SendState(), last: LastSend?
        var now = t0
        for n in 1...Msg.maxTries {
            let d = Msg.dueMessages(s, ctx, published: both, forecast: [], state: st, now: now)
            XCTAssertEqual(d.count, 1, "try \(n)")
            Msg.record(&st, &last, due: d[0], out: ["x email": "failed: down"], now: now)
            XCTAssertTrue(Msg.dueMessages(s, ctx, published: both, forecast: [], state: st, now: now.addingTimeInterval(60)).isEmpty)
            now = now.addingTimeInterval(Msg.retryAfter + 1)
        }
        XCTAssertTrue(Msg.dueMessages(s, ctx, published: both, forecast: [], state: st, now: now).isEmpty)   // gave up
        XCTAssertEqual(last?.ok, false)
    }

    func testTomorrowsWholeDayIsSentOnceAllIsStored() {
        let s = MessageSettings()
        var noSend = s; noSend.sendTimes = ["", "", ""]
        let half = slots("2026-11-09T22:00:00Z", "2026-11-11T09:00:00Z", 5)
        let all = slots("2026-11-09T22:00:00Z", "2026-11-11T21:45:00Z", 5)
        let now = ISO8601DateFormatter().date(from: "2026-11-10T12:30:00Z")!      // 14:30
        func due(_ st: MessageSettings, _ rows: [Slot], _ n: Date, _ state: SendState = SendState()) -> [Due] {
            Msg.dueMessages(st, ctx, published: rows, forecast: [], state: state, now: n)
        }
        XCTAssertTrue(due(noSend, half, now).isEmpty)
        XCTAssertTrue(due(noSend, all, now.addingTimeInterval(-15 * 60)).isEmpty)  // before 14:20
        let d = due(noSend, all, now)
        XCTAssertEqual(d.count, 1)
        XCTAssertEqual(d[0].slot, "tomorrow"); XCTAssertEqual(d[0].key, "2026-11-11")
        XCTAssertTrue(d[0].msg.text.contains("Wed 11.11. 00:00 – Wed 11.11. 23:59"))
        XCTAssertFalse(d[0].msg.text.contains("Tue 10.11."))
        var off = noSend; off.tomorrowOn = false
        XCTAssertTrue(due(off, all, now).isEmpty)
        var st = SendState(), last: LastSend?
        Msg.record(&st, &last, due: d[0], out: ["x WhatsApp": "sent"], now: now)
        XCTAssertTrue(due(noSend, all, now.addingTimeInterval(60), st).isEmpty)
    }

    func testNothingToSendToIsNotAFailure() {
        var st = SendState(), last: LastSend?
        let due = Due(slot: "tomorrow", key: "2026-11-11", time: "x", msg: Composed(subject: "", wa: "", text: "", alert: false))
        Msg.record(&st, &last, due: due, out: ["x WhatsApp": "skipped: no CallMeBot API key"], now: Date())
        XCTAssertNil(last); XCTAssertTrue(st.tries.isEmpty); XCTAssertTrue(st.sent.isEmpty)
        XCTAssertFalse(Msg.canSend(MessageSettings()))
        var s = MessageSettings(); s.recipients = [Recipient(name: "A", phone: "+358", apikey: "k", email: "")]
        XCTAssertTrue(Msg.canSend(s))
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
