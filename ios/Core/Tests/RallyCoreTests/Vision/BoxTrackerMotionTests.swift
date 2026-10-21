import CoreGraphics
import XCTest
@testable import RallyCore

/// `BoxTracker` — kapija kretanja (`requiresMotion`).
///
/// Model loptice lažno detektira statične objekte (zid, odsjaj, bijela mrlja
/// na stolu). Bez kapije se tracker na njih zaključa i loptica se nikad ne
/// prati — to je bio stvarni bug (traka je "pratila" 702/702 framea, ali je
/// najveća brzina bila 243 px/s: uhvatila je zid).
///
/// Kapija ne radi tako da traku stvori pa je odbaci — tada bi se lažni
/// pogodak iznova uzimao svakih `motionWindow` frameova i treperio. Traka
/// nastaje **samo** iz kandidata koji je dokazao kretanje.
///
/// Igrač smije stajati, pa je tamo kapija isključena (`BoxTracker.Config()`).
final class BoxTrackerMotionTests: XCTestCase {

    /// Tracker s konfiguracijom kakvu loptica dobiva u aplikaciji.
    private func ballTracker() -> BoxTracker {
        BoxTracker(config: BoxTracker.Config(
            iouThreshold: 0.01,
            maxCenterDistance: 0.12,
            maxMissed: 10,
            minConfidence: 0.30,
            maxJump: 0.3,
            requiresMotion: true,
            motionWindow: 15,
            minMotionTravel: 0.01
        ))
    }

    private func detection(x: Double, y: Double, confidence: Double = 0.8) -> YOLODetection {
        let side = 0.02
        return YOLODetection(
            rect: CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side),
            confidence: confidence,
            classIndex: 0,
            label: "ping_pong_ball"
        )
    }

    /// Statični lažni pogodak ne smije postati traka — **ni na jedan frame**.
    func testStaticDetectionNeverBecomesTrack() {
        var tracker = ballTracker()
        var everTracked = false

        for _ in 0..<80 {
            let tracked = tracker.update([detection(x: 0.33, y: 0.465)])
            if tracked.contains(where: { $0.trackID != nil }) { everTracked = true }
        }

        XCTAssertFalse(everTracked, "statična detekcija je postala traka")
        XCTAssertEqual(tracker.trackCount, 0)
    }

    /// Loptica u letu se prihvati i zadrži jedan identitet.
    func testMovingDetectionIsTrackedAndKeepsIdentity() {
        var tracker = ballTracker()
        var ids = Set<Int>()
        var trackedFrames = 0

        for step in 0..<40 {
            let x = 0.10 + Double(step) * 0.02
            for result in tracker.update([detection(x: x, y: 0.5)]) {
                if let id = result.trackID {
                    ids.insert(id)
                    trackedFrames += 1
                }
            }
        }

        XCTAssertEqual(ids.count, 1, "identitet je skakao: \(ids)")
        XCTAssertGreaterThanOrEqual(trackedFrames, 35)
    }

    /// Treperenje ispod praga ne smije proći (pomak 0,001 < 0,01).
    func testMicroJitterNeverBecomesTrack() {
        var tracker = ballTracker()

        for step in 0..<60 {
            let x = 0.30 + Double(step % 2) * 0.001
            let tracked = tracker.update([detection(x: x, y: 0.4)])
            XCTAssertTrue(tracked.allSatisfy { $0.trackID == nil }, "treperenje je prošlo na frameu \(step)")
        }

        XCTAssertEqual(tracker.trackCount, 0)
    }

    /// Dokazni rok: kandidat koji se ne pomakne dovoljno se zaboravlja, pa
    /// memorija ne raste s vremenom.
    func testPendingCandidatesDoNotAccumulate() {
        var tracker = ballTracker()
        for step in 0..<200 {
            _ = tracker.update([detection(x: 0.2 + Double(step % 3) * 0.0005, y: 0.6)])
        }
        XCTAssertEqual(tracker.trackCount, 0)
    }

    /// Igrači: kapija je isključena — mirna detekcija odmah dobije traku i
    /// zadrži je, jer igrač smije stajati.
    func testPlayerTrackSurvivesStandingStill() {
        var tracker = BoxTracker()
        var ids = Set<Int>()

        for _ in 0..<60 {
            if let id = tracker.update([detection(x: 0.5, y: 0.5)]).first?.trackID {
                ids.insert(id)
            }
        }

        XCTAssertEqual(ids.count, 1)
        XCTAssertEqual(tracker.trackCount, 1)
    }

    /// Reset briše i zapamćene kandidate, ne samo trake.
    func testResetClearsPendingCandidates() {
        var tracker = ballTracker()
        _ = tracker.update([detection(x: 0.2, y: 0.2)])
        tracker.reset()

        XCTAssertEqual(tracker.trackCount, 0)
        let tracked = tracker.update([detection(x: 0.9, y: 0.9)])
        XCTAssertTrue(tracked.allSatisfy { $0.trackID == nil })
    }
}
