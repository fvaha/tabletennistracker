import XCTest
@testable import RallyCore

final class FrameRateMeterTests: XCTestCase {

    /// Ubaci `count` frameova s idealnim razmakom 1/nominal.
    private func feed(_ meter: FrameRateMeter, count: Int, at rate: Double, startingAt start: Double = 0) {
        for i in 0..<count {
            meter.record(timestamp: start + Double(i) / rate)
        }
    }

    func testReportsExactFrameRate() {
        let meter = FrameRateMeter(nominalFrameRate: 240)
        feed(meter, count: 242, at: 240)
        let sample = meter.sample
        XCTAssertEqual(sample.fps, 240, accuracy: 0.5)
        XCTAssertEqual(sample.droppedFrames, 0)
        XCTAssertTrue(sample.isUsable)
    }

    func testHealthyCaptureProducesNoWarnings() {
        let meter = FrameRateMeter(nominalFrameRate: 240)
        feed(meter, count: 500, at: 240)
        XCTAssertTrue(meter.warnings.isEmpty, "neočekivana upozorenja: \(meter.warnings)")
    }

    func testDetectsDropout() {
        let meter = FrameRateMeter(nominalFrameRate: 240)
        feed(meter, count: 100, at: 240)
        // Preskočeno 10 frameova (gap od 10/240 s).
        meter.record(timestamp: 99.0 / 240 + 10.0 / 240)
        XCTAssertEqual(meter.sample.droppedFrames, 9)
    }

    func testWarnsOnLowFrameRate() {
        let meter = FrameRateMeter(nominalFrameRate: 240)
        feed(meter, count: 300, at: 120)
        let warnings = meter.warnings
        XCTAssertTrue(
            warnings.contains { $0.kind == .lowFrameRate },
            "očekivano upozorenje o niskom fps-u, dobiveno: \(warnings)"
        )
        XCTAssertLessThan(meter.sample.fps, 240 * 0.96)
        XCTAssertGreaterThan(meter.sample.fps, 240 * 0.45)
    }

    func testWarnsOnExcessiveDrops() {
        let meter = FrameRateMeter(nominalFrameRate: 240, maxDropRatio: 0.01)
        // Svaki drugi frame izgubljen: snimamo svakih 2/240 s.
        feed(meter, count: 200, at: 120)
        XCTAssertTrue(
            meter.warnings.contains { $0.kind == .droppedFrames },
            "očekivano upozorenje o dropovima, dobiveno: \(meter.warnings)"
        )
    }

    func testWindowIsSliding() {
        let meter = FrameRateMeter(nominalFrameRate: 240, window: 1.0)
        feed(meter, count: 2400, at: 240)
        // Prozor od 1 s smije držati ~241 frame, ne svih 2400.
        XCTAssertLessThanOrEqual(meter.sample.frames, 243)
        XCTAssertGreaterThan(meter.sample.frames, 200)
    }

    func testNotUsableBeforeTwoFrames() {
        let meter = FrameRateMeter(nominalFrameRate: 240)
        XCTAssertFalse(meter.sample.isUsable)
        XCTAssertTrue(meter.warnings.isEmpty)
        meter.record(timestamp: 0)
        XCTAssertFalse(meter.sample.isUsable)
        meter.record(timestamp: 1.0 / 240)
        XCTAssertTrue(meter.sample.isUsable)
    }

    func testResetClearsCounters() {
        let meter = FrameRateMeter(nominalFrameRate: 240)
        feed(meter, count: 100, at: 240)
        meter.record(timestamp: 99.0 / 240 + 10.0 / 240)
        XCTAssertGreaterThan(meter.sample.droppedFrames, 0)
        meter.reset()
        XCTAssertEqual(meter.sample.frames, 0)
        XCTAssertEqual(meter.sample.droppedFrames, 0)
    }
}
