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
