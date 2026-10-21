import CoreGraphics
import XCTest
@testable import RallyCore

/// Sto, mreža i filtar igrača — sve vrijednosti su **izmjerene** na snimci
/// (71 frame, model YOLO26s), a ne izmišljene.
///
/// Izmjereno: sto u 58/71 frameova (x 0,237–0,765, y 0,473–0,770); osoba 4,6 po
/// frameu, a x-preklapanje sa stolom je **oštro razdvojeno** — igrači 1,00 i
/// 0,27, gledatelji 0,00.
final class TableRegionTests: XCTestCase {

    /// Prosječan sto iz snimke.
    private let table = CGRect(x: 0.237, y: 0.473, width: 0.528, height: 0.297)

    private func person(cx: Double, width: Double, top: Double, bottom: Double, confidence: Double = 0.9) -> YOLODetection {
        YOLODetection(
            rect: CGRect(x: cx - width / 2, y: top, width: width, height: bottom - top),
            confidence: confidence,
            classIndex: YOLOClasses.person,
            label: "person"
        )
    }

    /// Daleki igrač — cx 0,4, tijelo mu seže do vrha stola, preklapanje 1,00.
    private var farPlayer: YOLODetection { person(cx: 0.4, width: 0.07, top: 0.343, bottom: 0.483, confidence: 0.75) }

    /// Bliži igrač — cx 0,8, preklapanje 0,27 (granično, zato `sideMargin`).
    private var nearPlayer: YOLODetection { person(cx: 0.8, width: 0.11, top: 0.233, bottom: 0.677, confidence: 0.92) }

    /// Gledatelj lijevo — cx 0,1, preklapanje 0,00.
    private var leftBystander: YOLODetection { person(cx: 0.1, width: 0.11, top: 0.267, bottom: 0.753, confidence: 0.88) }

    /// Gledatelj desno — cx 0,9, preklapanje 0,00.
    private var rightBystander: YOLODetection { person(cx: 0.9, width: 0.13, top: 0.163, bottom: 0.805, confidence: 0.91) }

    // MARK: - Sto

    func testNetStandsAtTableCentre() {
        let region = TableRegion(rect: table, confidence: 0.59)
        XCTAssertEqual(region.netX, 0.501, accuracy: 0.001)
    }

    /// Natpisi idu **ispod** stola, ne u kutiju.
    func testLabelAnchorsAreBelowTable() {
        let region = TableRegion(rect: table, confidence: 0.59)
        XCTAssertEqual(region.tableLabelAnchor.y, table.maxY, accuracy: 0.0001)
        XCTAssertEqual(region.netLabelAnchor.y, table.maxY, accuracy: 0.0001)
        // „sto“ ulijevo od sredine, „mreža“ na sredini — da se ne preklope.
        XCTAssertLessThan(region.tableLabelAnchor.x, region.netLabelAnchor.x)
        XCTAssertTrue(table.contains(CGPoint(x: region.tableLabelAnchor.x, y: table.midY)))
    }

    // MARK: - Filtriranje igrača

    /// Ostaju samo igrači za stolom.
    func testKeepsOnlyPlayersAtTheTable() {
        let kept = PlayersAtTable.filter(
            [leftBystander, nearPlayer, rightBystander, farPlayer],
            table: table
        )
        let centres = kept.map { ($0.rect.midX * 100).rounded() / 100 }
        XCTAssertEqual(Set(centres), [0.4, 0.8])
    }

    /// Gledatelji lijevo i desno otpadaju (preklapanje 0,00).
    func testRejectsBystandersLeftAndRight() {
        let kept = PlayersAtTable.filter([leftBystander, rightBystander], table: table)
        XCTAssertTrue(kept.isEmpty, "prošli gledatelji: \(kept.map(\.rect))")
    }

    /// Bez stola ne filtriramo po geometriji — bolje prikazati sve nego nikoga.
    func testWithoutTableKeepsEverything() {
        let all = (1...6).map { person(cx: 0.1 * Double($0), width: 0.05, top: 0.3, bottom: 0.7) }
        XCTAssertEqual(PlayersAtTable.filter(all, table: nil).count, 4)
    }

    /// Najviše četiri igrača — dva na dva.
    func testCapsAtFour() {
        let many = (0..<7).map { person(cx: 0.3 + 0.05 * Double($0), width: 0.04, top: 0.4, bottom: 0.7) }
        XCTAssertEqual(PlayersAtTable.filter(many, table: table).count, 4)
    }

    /// Gledatelj u **dubokom planu** (visoko u kadru) otpada i kad mu se x
    /// raspon preklapa — tijelo mu ne seže do stola.
    func testRejectsPersonFarBehind() {
        let distant = person(cx: 0.4, width: 0.06, top: 0.10, bottom: 0.30)
        XCTAssertTrue(PlayersAtTable.filter([distant], table: table).isEmpty)
    }

    /// Zabilježena granica: osoba na cx 0,20 ima preklapanje 0,00 sa stolom, ali
    /// uz `sideMargin` od 10 % ulazi. To je svjesna žrtva — bez margine bliži
    /// igrač (preklapanje 0,27) treperi, a igrač koji nestaje gori je od
    /// pokojeg viška.
    func testSideMarginAdmitsAmbiguousNeighbour() {
        let ambiguous = person(cx: 0.2, width: 0.09, top: 0.3, bottom: 0.7)
        // Bez margine osoba ne dotiče raspon stola (preklapanje 0,00) — otpada.
        XCTAssertTrue(PlayersAtTable.filter([ambiguous], table: table, sideMargin: 0).isEmpty)
        // Uz marginu od 10 % širine stola ulazi. To je svjesna žrtva: bez
        // margine bliži igrač (preklapanje 0,27) treperi, a to je gore.
        XCTAssertEqual(PlayersAtTable.filter([ambiguous], table: table).count, 1)
    }

    // MARK: - Pamćenje stola

    func testTableLockHoldsLastKnownTable() {
        var lock = TableLock(holdFrames: 30)
        let table = YOLODetection(rect: self.table, confidence: 0.59, classIndex: YOLOClasses.diningTable, label: "dining table")

        XCTAssertNotNil(lock.update(table: [table]))
        // Model preskoči sto nekoliko frameova — natpis ne smije nestati.
        for _ in 0..<30 {
            XCTAssertNotNil(lock.update(table: []))
        }
        // Nakon 31 frameova bez detekcije, odustajemo.
        XCTAssertNil(lock.update(table: []))
    }

    func testTableLockTakesMostConfident() {
        var lock = TableLock()
        let weak = YOLODetection(rect: CGRect(x: 0, y: 0, width: 0.1, height: 0.1), confidence: 0.40, classIndex: YOLOClasses.diningTable, label: "dining table")
        let strong = YOLODetection(rect: self.table, confidence: 0.59, classIndex: YOLOClasses.diningTable, label: "dining table")
        let region = lock.update(table: [weak, strong])
        XCTAssertEqual(region?.confidence, 0.59)
    }

    func testTableLockReset() {
        var lock = TableLock()
        let table = YOLODetection(rect: self.table, confidence: 0.59, classIndex: YOLOClasses.diningTable, label: "dining table")
        _ = lock.update(table: [table])
        lock.reset()
        XCTAssertNil(lock.current)
    }

    // MARK: - Okvir mreže

    /// Okvir mreže stoji na sredini ploče, od vrha do dna stola.
    func testNetRectSitsAtTableCentre() {
        let region = TableRegion(rect: table, confidence: 0.5)
        let net = region.netRect

        XCTAssertEqual(net.midX, table.midX, accuracy: 0.0001)
        XCTAssertEqual(net.minY, table.minY, accuracy: 0.0001)
        XCTAssertEqual(net.maxY, table.maxY, accuracy: 0.0001)
    }

    /// Okvir mreže mora biti dovoljno širok da ga crtanje **ne preskoči**.
    ///
    /// Crtanje odbacuje okvire uže od 6 piksela; na uskom stolu bi pojas od
    /// 2 % kadra bio ispod toga pa mreža ne bi bila nacrtana — a korisnik ne
    /// može znati je li nađena ili ne.
    func testNetRectIsVisibleEvenOnNarrowTable() {
        let narrow = CGRect(x: 0.40, y: 0.45, width: 0.20, height: 0.10)
        let net = TableRegion(rect: narrow, confidence: 0.5).netRect

        XCTAssertGreaterThanOrEqual(net.width, 0.03)
        // 3 % kadra na tipičnom telefonu (390 pt) je ~12 pt > 6 pt.
        XCTAssertGreaterThan(net.width * 390, 6)
    }

    /// Uzak pojas, ne cijela ploča: mreža je okomita ploha, ne četvrtina stola.
    func testNetRectIsNarrowerThanTable() {
        let net = TableRegion(rect: table, confidence: 0.5).netRect
        XCTAssertLessThan(net.width, 0.2 * table.width)
    }
}
