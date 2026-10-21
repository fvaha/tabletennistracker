import XCTest
@testable import RallyCore

final class ISOAutoservoTests: XCTestCase {

    private let config = ISOAutoservoConfig(
        targetLuma: 128,
        toleranceFraction: 0.08,
        maxStepFactor: 1.15,
        minISO: 34,
        maxISO: 3400
    )

    func testHoldsISOInsideTolerance() {
        // 128 ±8% = [117.8, 138.2]
        XCTAssertEqual(ISOAutoservo.nextISO(current: 800, measuredLuma: 130, config: config), 800)
        XCTAssertEqual(ISOAutoservo.nextISO(current: 800, measuredLuma: 118, config: config), 800)
    }

    func testRaisesISOWhenTooDark() {
        let next = ISOAutoservo.nextISO(current: 400, measuredLuma: 64, config: config)
        XCTAssertGreaterThan(next, 400)
    }

    func testLowersISOWhenTooBright() {
        let next = ISOAutoservo.nextISO(current: 400, measuredLuma: 250, config: config)
        XCTAssertLessThan(next, 400)
    }

    func testNeverExceedsStepFactor() {
        // Ekstremno tamno bi bez ograničenja skočilo mnogo više od 15%.
        let next = ISOAutoservo.nextISO(current: 100, measuredLuma: 2, config: config)
        XCTAssertLessThanOrEqual(next, 100 * 1.15 + 1e-9)

        // I u drugom smjeru.
        let down = ISOAutoservo.nextISO(current: 3000, measuredLuma: 255, config: config)
        XCTAssertGreaterThanOrEqual(down, 3000 / 1.15 - 1e-9)
    }

    func testClampsToDeviceLimits() {
        let tight = ISOAutoservoConfig(targetLuma: 128, minISO: 100, maxISO: 200)
        let high = ISOAutoservo.nextISO(current: 199, measuredLuma: 10, config: tight)
        XCTAssertEqual(high, 200, accuracy: 1e-9)

        let low = ISOAutoservo.nextISO(current: 101, measuredLuma: 255, config: tight)
        XCTAssertEqual(low, 100, accuracy: 1e-9)
    }

    func testConvergesWithinTwentySteps() {
        // Simulacija: svjetlina je obrnuto proporcionalna ISO-u.
        var iso = 200.0
        var luma = 128.0 * 200.0 / iso
        for _ in 0..<20 {
            iso = ISOAutoservo.nextISO(current: iso, measuredLuma: luma, config: config)
            luma = 128.0 * 200.0 / iso
        }
        XCTAssertTrue(ISOAutoservo.isSettled(measuredLuma: luma, config: config),
                      "servo nije konvergirao: luma=\(luma), iso=\(iso)")
        XCTAssertEqual(luma, 128, accuracy: 128 * 0.08)
    }

    func testIgnoresBlackFramesInsteadOfSlammingISO() {
        // Crni frame (poklopac objektiva) ne smije divljački zavrtjeti ISO.
        let next = ISOAutoservo.nextISO(current: 400, measuredLuma: 0, config: config)
        XCTAssertEqual(next, 400)
    }

    func testSettlementCheck() {
        XCTAssertTrue(ISOAutoservo.isSettled(measuredLuma: 128, config: config))
        XCTAssertFalse(ISOAutoservo.isSettled(measuredLuma: 60, config: config))
        XCTAssertFalse(ISOAutoservo.isSettled(measuredLuma: 0, config: config))
    }
}
