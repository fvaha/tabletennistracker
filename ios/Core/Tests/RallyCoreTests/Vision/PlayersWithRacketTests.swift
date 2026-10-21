import CoreGraphics
import XCTest
@testable import RallyCore

/// Igrač je onaj koji drži reket — sve ostalo je nebitno.
///
/// Vrijednosti su uzete s **prave slike** (stol gledan sa strane, dva igrača na
/// krajevima, gledatelj sjedi iza stola, jedan prolaznik):
///
/// | tko | kutija | reket |
/// |---|---|---|
/// | igrač lijevo | x 0,08–0,15, y 0,13–0,63 | da, u ruci na prsima |
/// | gledatelj sjedi | x 0,37–0,43, y 0,26–0,37 | ne |
/// | igrač desno | x 0,70–0,79, y 0,10–0,48 | da |
/// | prolaznik | x 0,86–0,95, y 0,09–0,55 | ne |
///
/// Gledatelj je prije ovog pravila bio označen kao igrač (77 %) jer mu se
/// kutija vodoravno preklapa sa stolom.
final class PlayersWithRacketTests: XCTestCase {

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ confidence: Double = 0.9) -> YOLODetection {
        YOLODetection(
            rect: CGRect(x: x, y: y, width: w, height: h),
            confidence: confidence,
            classIndex: 0,
            label: "test"
        )
    }

    private var leftPlayer: YOLODetection { box(0.08, 0.13, 0.07, 0.50, 0.92) }
    private var rightPlayer: YOLODetection { box(0.70, 0.10, 0.09, 0.38, 0.84) }
    private var sittingSpectator: YOLODetection { box(0.37, 0.26, 0.06, 0.11, 0.77) }
    private var passerBy: YOLODetection { box(0.86, 0.09, 0.09, 0.46, 0.88) }

    /// Reket u ruci lijevog igrača — na prsima, unutar tijela.
    private var leftRacket: YOLODetection { box(0.095, 0.33, 0.03, 0.05, 0.81) }

    /// Reket desnog igrača.
    private var rightRacket: YOLODetection { box(0.72, 0.26, 0.03, 0.05, 0.79) }

    /// Ostaju samo oni s reketom.
    func testOnlyPlayersHoldingRacket() {
        let kept = PlayersWithRacket.filter(
            persons: [leftPlayer, sittingSpectator, rightPlayer, passerBy],
            rackets: [leftRacket, rightRacket]
        )
        let centres = kept.map { ($0.rect.midX * 1000).rounded() / 1000 }
        XCTAssertEqual(centres, [0.115, 0.745])
    }

    /// Gledatelj i prolaznik otpadaju **iako** imaju visoko pouzdanje.
    func testSpectatorAndPasserByAreDropped() {
        let kept = PlayersWithRacket.filter(
            persons: [sittingSpectator, passerBy],
            rackets: [leftRacket]
        )
        XCTAssertTrue(kept.isEmpty, "prošli: \(kept.map(\.rect))")
    }

    /// Reket u zamahu smije dijelom viriti izvan tijela: pola reketove kutije
    /// je izvan (neraširene) kutije tijela, a osoba je ipak igrač.
    func testRacketSlightlyOutsideBodyStillCounts() {
        let swinging = box(0.135, 0.36, 0.03, 0.05, 0.75)
        let kept = PlayersWithRacket.filter(persons: [leftPlayer], rackets: [swinging])
        XCTAssertEqual(kept.count, 1)
    }

    /// Reket koji samo **dotakne** kutiju osobe ne čini tu osobu igračem —
    /// inače bi reket u zamahu preko gledatelja proglasio gledatelja igračem.
    func testRacketBrushingEdgeDoesNotQualify() {
        // Prolazi desno od gledatelja i hvata ga samo ~20 % površine.
        let brushing = box(0.425, 0.30, 0.04, 0.05, 0.7)
        let kept = PlayersWithRacket.filter(persons: [sittingSpectator], rackets: [brushing])
        XCTAssertTrue(kept.isEmpty, "rub nije držanje: \(kept.map(\.rect))")
    }

    /// Nema reketa u frameu → nema igrača (poziv odlučuje o zamjeni pravila).
    func testNoRacketsNoPlayers() {
        XCTAssertTrue(PlayersWithRacket.filter(persons: [leftPlayer, rightPlayer], rackets: []).isEmpty)
    }

    /// Jedna osoba s dva reketa ne postaje dvije osobe.
    func testPersonWithTwoRacketsCountsOnce() {
        let spare = box(0.10, 0.20, 0.03, 0.05, 0.6)
        let kept = PlayersWithRacket.filter(persons: [leftPlayer], rackets: [leftRacket, spare])
        XCTAssertEqual(kept.count, 1)
    }

    /// Najviše četiri igrača — dva na dva.
    func testCapsAtFour() {
        let persons = (0..<6).map { box(0.05 + 0.15 * Double($0), 0.15, 0.06, 0.45) }
        let rackets = (0..<6).map { box(0.06 + 0.15 * Double($0), 0.35, 0.03, 0.05) }
        XCTAssertEqual(PlayersWithRacket.filter(persons: persons, rackets: rackets).count, 4)
    }

    func testEmptyPersons() {
        XCTAssertTrue(PlayersWithRacket.filter(persons: [], rackets: [leftRacket]).isEmpty)
    }
}
