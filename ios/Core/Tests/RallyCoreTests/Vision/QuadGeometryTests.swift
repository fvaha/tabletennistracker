import CoreGraphics
import XCTest
@testable import RallyCore

/// Kapija loptice: loptica je zanimljiva samo **na stolu**.
///
/// Model loptice zna pogoditi pod, dres ili reklamu; takva se oznaka ne smije
/// prikazati jer se ne razlikuje od prave.
final class QuadGeometryTests: XCTestCase {

    /// Osno poravnat kvadrat 0,2–0,8.
    private let square = [
        CGPoint(x: 0.2, y: 0.2),
        CGPoint(x: 0.8, y: 0.2),
        CGPoint(x: 0.8, y: 0.8),
        CGPoint(x: 0.2, y: 0.8)
    ]

    /// Trapez u perspektivi: daleki rub (gore) je uži.
    private let trapezoid = [
        CGPoint(x: 0.35, y: 0.25),
        CGPoint(x: 0.65, y: 0.25),
        CGPoint(x: 0.85, y: 0.75),
        CGPoint(x: 0.15, y: 0.75)
    ]

    func testPointInsideSquare() {
        XCTAssertTrue(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.5), in: square))
        XCTAssertTrue(QuadGeometry.contains(CGPoint(x: 0.21, y: 0.79), in: square))
    }

    func testPointOutsideSquare() {
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.1, y: 0.5), in: square))
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.9, y: 0.9), in: square))
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.95), in: square))
    }

    /// Loptica na rubu ploče još je na stolu — bez tolerancije bi treperila.
    func testMarginAcceptsBallTouchingEdge() {
        let justOutside = CGPoint(x: 0.185, y: 0.5)
        XCTAssertFalse(QuadGeometry.contains(justOutside, in: square))
        XCTAssertTrue(QuadGeometry.contains(justOutside, in: square, margin: 0.05))
    }

    /// Isto, ali predaleko da bi bilo "na stolu".
    func testMarginDoesNotAcceptFarPoint() {
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.05, y: 0.5), in: square, margin: 0.05))
    }

    /// Trapez: točka koja je unutar njegove kutije, ali izvan plohe, mora ispasti.
    func testPointInBoundingBoxButOutsideTrapezoid() {
        let cornerInsideBox = CGPoint(x: 0.2, y: 0.3)
        XCTAssertTrue(
            CGRect(x: 0.15, y: 0.25, width: 0.7, height: 0.5).contains(cornerInsideBox),
            "točka mora biti unutar okvira, inače test ne dokazuje ništa"
        )
        XCTAssertFalse(QuadGeometry.contains(cornerInsideBox, in: trapezoid))
        XCTAssertTrue(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.5), in: trapezoid))
    }

    /// Loptica izvan stola na podu (dno kadra) — tipična lažna detekcija.
    func testBallOnFloorIsRejected() {
        let floor = CGPoint(x: 0.5, y: 0.92)
        XCTAssertFalse(QuadGeometry.contains(floor, in: square))
        XCTAssertFalse(QuadGeometry.contains(floor, in: trapezoid))
    }

    func testDegeneratePolygons() {
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.5), in: []))
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.5), in: [CGPoint(x: 0, y: 0)]))
        XCTAssertFalse(
            QuadGeometry.contains(CGPoint(x: 0.5, y: 0.5), in: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)])
        )
        // Svi vrhovi na istoj točki — nema plohe.
        XCTAssertFalse(
            QuadGeometry.contains(
                CGPoint(x: 0.5, y: 0.5),
                in: Array(repeating: CGPoint(x: 0.3, y: 0.3), count: 4)
            )
        )
    }

    /// Redoslijed vrhova (u smjeru kazaljke ili obrnuto) ne smije mijenjati ishod.
    func testVertexOrderDoesNotMatter() {
        XCTAssertTrue(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.5), in: square.reversed()))
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.05, y: 0.5), in: square.reversed()))
    }

    // MARK: - Prostor u kojem loptica može biti u igri

    /// **Loptica u letu iznad ploče mora proći.**
    ///
    /// Ovo je bila prava greška: kapija samo na plohi skrivala je lopticu dok
    /// leti iznad stola — a to je većina poena.
    func testBallAboveTableIsInPlay() {
        let region = QuadGeometry.playableRegion(quad: square)
        // 0,5 visine plohe iznad gornjeg ruba — loptica u luku.
        XCTAssertTrue(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.2 - 0.3), in: region))
        // Još uvijek unutar dopuštene visine (1,5 × visina plohe).
        XCTAssertTrue(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.2 - 0.55), in: region))
    }

    /// Loptica na podu (ispod plohe) **nije** u igri.
    func testBallBelowTableIsNotInPlay() {
        let region = QuadGeometry.playableRegion(quad: square)
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.92), in: region))
    }

    /// S **malim** proširenjem visoko iznad stola ipak je izvan dopuštenog.
    ///
    /// (Sa zadanim 1,5 × visina plohe regija seže iznad gornjeg ruba kadra, pa
    /// se „previsoko" ne može odbiti — to je namjerno: loptica u luku smije
    /// izaći iz kadra, a odbija se samo ono **ispod** i **bočno**.)
    func testFarAboveRejectedWithSmallLift() {
        let region = QuadGeometry.playableRegion(quad: square, heightFactor: 0.2)
        XCTAssertTrue(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.2 - 0.1), in: region))
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.5, y: 0.2 - 0.3), in: region))
    }

    /// Loptica daleko bočno (izvan stola) ostaje odbijena.
    func testBallBesideTableIsRejected() {
        let region = QuadGeometry.playableRegion(quad: square)
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.05, y: 0.5), in: region))
        XCTAssertFalse(QuadGeometry.contains(CGPoint(x: 0.95, y: 0.5), in: region))
    }

    /// Proširenje ne mijenja broj vrhova i ne dira donji rub.
    func testRegionKeepsBottomEdge() {
        let region = QuadGeometry.playableRegion(quad: trapezoid)
        XCTAssertEqual(region.count, 4)
        XCTAssertEqual(region.map(\.y).max()!, trapezoid.map(\.y).max()!)
    }

    func testRegionWithoutLiftIsUnchanged() {
        XCTAssertEqual(QuadGeometry.playableRegion(quad: square, heightFactor: 0), square)
    }
}
