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
        XCTAssertTrue(m.wa.contains("*08:00  30.00 ⬆️ +10.00*"))
    }

    func testWhatsAppPartsAreShortAndKeepEveryRow() {
        let rows = slots("2026-11-09T22:00:00Z", "2026-11-11T21:45:00Z", 7)
        let m = Msg.compose(ctx, rows: rows, a: ts("2026-11-09T22:00:00Z"), b: ts("2026-11-11T22:00:00Z"))!
        let parts = Msg.waParts(m.wa)
        XCTAssertGreaterThan(parts.count, 1)
        XCTAssertTrue(parts.allSatisfy { Msg.waLen($0) <= Msg.waChunk })
        XCTAssertEqual(parts.joined(separator: "\n").components(separatedBy: "7.00").count, m.wa.components(separatedBy: "7.00").count)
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
