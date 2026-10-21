import CoreGraphics
import XCTest
@testable import RallyCore

/// Obris maske: prsten po redovima + Douglas-Peucker.
///
/// Maska je ovdje najmanja moguća (8×8) da se točke mogu provjeriti ručno —
/// jedan piksel je 0,125 u normaliziranim koordinatama, pa se svaka zadržana
/// točka lako prepozna.
final class MaskOutlineTests: XCTestCase {

    /// Je li `corner` među točkama poligona (uz toleranciju).
    private func contains(
        _ polygon: [CGPoint], _ corner: CGPoint, accuracy: Double = 1e-9
    ) -> Bool {
        polygon.contains {
            hypot(Double($0.x - corner.x), Double($0.y - corner.y)) <= accuracy
        }
    }

    /// Puna maska 8×8: obris je pravokutnik, četiri kuta.
    ///
    /// Rubovi su piksel-indeksi podijeljeni stranicom — zadnji redak je indeks 7,
    /// pa je 7/8 = 0,875, a ne 1,0 (ista konvencija kao `YOLODetection`, gdje je
    /// piksel 639/640). Do 1,0 fali točno jedan redak piksela.
    func testFullMaskGivesBoxCorners() {
        let mask = [Bool](repeating: true, count: 64)
        let polygon = MaskOutline.polygon(mask: mask, width: 8, height: 8, epsilon: 0.01)

        XCTAssertEqual(polygon.count, 4)
        XCTAssertTrue(contains(polygon, CGPoint(x: 0, y: 0)))
        XCTAssertTrue(contains(polygon, CGPoint(x: 0, y: 0.875)))
        XCTAssertTrue(contains(polygon, CGPoint(x: 0.875, y: 0.875)))
        XCTAssertTrue(contains(polygon, CGPoint(x: 0.875, y: 0)))

        // Uz toleranciju od jednog piksela (po dijagonali √2/8 ≈ 0,18) to su
        // uglovi jediničnog kvadrata.
        let unitCorners = [
            CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0),
            CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1),
        ]
        for corner in unitCorners {
            XCTAssertTrue(contains(polygon, corner, accuracy: 0.18), "nema kuta \(corner)")
        }
    }

    /// Prazna maska nema obris — vraća se prazno, bez izmišljanja točaka.
    func testEmptyMaskGivesEmptyPolygon() {
        let mask = [Bool](repeating: false, count: 64)
        XCTAssertTrue(MaskOutline.polygon(mask: mask, width: 8, height: 8).isEmpty)
    }

    /// Trokut: gornji redak je jedan piksel, donji je pun.
    ///
    /// Nakon pojednostavljenja ostaju tri kuta (prsten zatvara sam sebe, pa se
    /// prva točka pojavi i na kraju), a **vrh je gore** — najmanju `y` ima
    /// upravo jedini piksel gornjeg retka.
    func testTriangleMaskGivesFewPointsWithApexOnTop() {
        var mask = [Bool](repeating: false, count: 64)
        for y in 0..<8 {
            for x in 0...y { mask[y * 8 + x] = true }
        }

        let polygon = MaskOutline.polygon(mask: mask, width: 8, height: 8)

        XCTAssertTrue((3...5).contains(polygon.count), "trokut je dao \(polygon.count) točaka")
        XCTAssertEqual(Set(polygon.map { "\($0.x),\($0.y)" }).count, 3, "trokut nema tri kuta")

        // Vrh je gore: jedini kut s najmanjom y je onaj gornjeg retka.
        let apex = polygon.min { $0.y < $1.y }
        XCTAssertEqual(apex?.y, 0)
        XCTAssertEqual(apex?.x, 0)

        // Sve je unutar jediničnog kvadrata.
        XCTAssertTrue(polygon.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
    }

    /// Pojednostavljenje stvarno reže: bez `epsilon` prsten ima 16 točaka
    /// (osam lijevih + osam desnih), s tolerancijom od jednog piksela ostaju
    /// samo uglovi.
    func testSimplificationRemovesPixelStaircase() {
        let mask = [Bool](repeating: true, count: 64)
        let coarse = MaskOutline.polygon(mask: mask, width: 8, height: 8, epsilon: 0.13)
        XCTAssertEqual(coarse.count, 4)
    }

    /// Maska koja ne odgovara dimenzijama se odbacuje.
    func testMismatchedDimensionsReturnEmpty() {
        XCTAssertTrue(MaskOutline.polygon(mask: [true, true, true], width: 8, height: 8).isEmpty)
        XCTAssertTrue(MaskOutline.polygon(mask: [], width: 0, height: 0).isEmpty)
    }

    /// Jedan redak: obris su dvije točke (lijevi i desni rub) — nema što
    /// pojednostavljivati.
    func testSingleRowGivesTwoPoints() {
        let mask = [Bool](repeating: true, count: 8)
        let polygon = MaskOutline.polygon(mask: mask, width: 8, height: 1)

        XCTAssertEqual(polygon.count, 2)
        XCTAssertEqual(polygon[0].x, 0, accuracy: 1e-9)
        XCTAssertEqual(polygon[1].x, 0.875, accuracy: 1e-9)
        XCTAssertEqual(polygon[0].y, 0, accuracy: 1e-9)
    }
}
