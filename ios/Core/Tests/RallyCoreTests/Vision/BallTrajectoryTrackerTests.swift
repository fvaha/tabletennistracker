import CoreGraphics
import XCTest
@testable import RallyCore

/// Tragač putanje loptice: jedna putanja umjesto „zmijice od loptica".
///
/// Vrijednosti su u normaliziranim koordinatama (0–1), a pragovi su postavljeni
/// prema stvarnoj brzini: loptica od 20 m/s pri 60 fps prijeđe ~0,06 širine
/// kadra po kadru.
final class BallTrajectoryTrackerTests: XCTestCase {

    private func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x, y: y)
    }

    /// Jedan bljesak ne pokreće putanju — treba potvrda.
    func testSingleBlipDoesNotStart() {
        var tracker = BallTrajectoryTracker()
        XCTAssertNil(tracker.update(detection: point(0.5, 0.5)))
        XCTAssertNil(tracker.current)
    }

    /// Dvije detekcije koje se pomiču pokreću putanju.
    func testMovingPairStartsTrack() {
        var tracker = BallTrajectoryTracker()
        _ = tracker.update(detection: point(0.30, 0.50))
        let output = tracker.update(detection: point(0.34, 0.50))
        XCTAssertNotNil(output)
        XCTAssertEqual(output?.position.x ?? 0, 0.34, accuracy: 0.001)
        XCTAssertFalse(output?.isPredicted ?? true)
    }

    /// **Mirna** lažna točka (odsjaj, rub stola) ne smije pokrenuti putanju.
    func testStaticBlipDoesNotStartTrack() {
        var tracker = BallTrajectoryTracker()
        for _ in 0..<10 {
            XCTAssertNil(tracker.update(detection: point(0.62, 0.41)))
        }
        XCTAssertNil(tracker.current, "mirna točka nije loptica")
    }

    /// Lažni vrh daleko od putanje se **odbacuje**, a putanja nastavlja.
    ///
    /// Ovo je popravak „zmijice": oznaka ne smije skočiti na lažni vrh.
    func testFarFalsePeakIsRejected() {
        var tracker = BallTrajectoryTracker()
        _ = tracker.update(detection: point(0.20, 0.50))
        _ = tracker.update(detection: point(0.26, 0.50))  // putanja kreće
        let before = tracker.current?.position

        // Lažni vrh na drugom kraju kadra.
        let after = tracker.update(detection: point(0.90, 0.90))
        XCTAssertNotNil(after)
        XCTAssertEqual(Double(after!.position.x), Double(before!.x) + 0.06, accuracy: 0.02)
        XCTAssertTrue(after!.isPredicted, "pozicija je predviđena, ne lažni vrh")
    }

    /// Brza loptica unutar kapije se prati.
    func testFastBallWithinGateIsFollowed() {
        var tracker = BallTrajectoryTracker()
        _ = tracker.update(detection: point(0.10, 0.50))
        _ = tracker.update(detection: point(0.20, 0.50))
        let output = tracker.update(detection: point(0.30, 0.50))
        XCTAssertNotNil(output)
        XCTAssertFalse(output?.isPredicted ?? true)
        XCTAssertEqual(output?.position.x ?? 0, 0.30, accuracy: 0.03)
    }

    /// Bez detekcija putanja se nastavlja po brzini, pa umre.
    func testCoastThenReset() {
        var tracker = BallTrajectoryTracker()
        _ = tracker.update(detection: point(0.20, 0.50))
        _ = tracker.update(detection: point(0.26, 0.50))

        var predicted = 0
        for _ in 0..<tracker.config.maxCoast {
            let output = tracker.update(detection: nil)
            XCTAssertNotNil(output)
            XCTAssertTrue(output?.isPredicted ?? false)
            predicted += 1
        }
        XCTAssertEqual(predicted, tracker.config.maxCoast)
        // Nakon isteka putanja umire.
        XCTAssertNil(tracker.update(detection: nil))
        XCTAssertNil(tracker.current)
    }

    /// Predviđanje nastavlja **liniju** putanje (oznaka ne zaostaje).
    func testPredictionContinuesTheLine() {
        var tracker = BallTrajectoryTracker()
        _ = tracker.update(detection: point(0.20, 0.40))
        _ = tracker.update(detection: point(0.30, 0.40))
        let next = tracker.update(detection: nil)
        XCTAssertEqual(Double(next?.position.y ?? 0), 0.40, accuracy: 0.001)
        XCTAssertGreaterThan(Double(next?.position.x ?? 0), 0.30)
    }

    func testResetClearsTrack() {
        var tracker = BallTrajectoryTracker()
        _ = tracker.update(detection: point(0.20, 0.50))
        _ = tracker.update(detection: point(0.26, 0.50))
        XCTAssertNotNil(tracker.current)
        tracker.reset()
        XCTAssertNil(tracker.current)
    }
}
