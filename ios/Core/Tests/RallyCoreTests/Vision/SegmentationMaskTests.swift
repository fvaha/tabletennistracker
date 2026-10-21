import CoreGraphics
import XCTest
@testable import RallyCore

/// Dekoder segmentacijskog izlaza i sastavljanje maske.
///
/// Testovi su deterministički: model se ne poziva, redovi se pišu rukom — pa se
/// može provjeriti baš ono što se lako pogriješi (pikseli vs. normalizirano,
/// porezana maska izvan kutije, prag sigmoide).
final class SegmentationMaskTests: XCTestCase {

    /// Redak izlaza: 4 kutije + pouzdanost + klasa + 32 koeficijenta = 38.
    private func row(
        x1: Double, y1: Double, x2: Double, y2: Double,
        confidence: Double, classIndex: Double,
        coefficients: [Double] = Array(repeating: 0, count: 32)
    ) -> [Double] {
        [x1, y1, x2, y2, confidence, classIndex] + coefficients
    }

    // MARK: - Dekoder

    /// Koordinate dolaze u **pikselima ulaza**, ne normalizirane: kutija
    /// 160–480 u kvadratu 640 ima središte na 0,5.
    func testPixelsAreDividedByInputSize() {
        let detections = SegmentationDecoder.decode(
            rows: [row(x1: 160, y1: 160, x2: 480, y2: 480, confidence: 0.9, classIndex: 5)],
            inputSize: 640
        )

        XCTAssertEqual(detections.count, 1)
        let rect = detections[0].rect
        XCTAssertEqual(rect.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(rect.midY, 0.5, accuracy: 1e-9)
        XCTAssertEqual(rect.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(rect.height, 0.5, accuracy: 1e-9)
        XCTAssertEqual(detections[0].confidence, 0.9, accuracy: 1e-9)
        XCTAssertEqual(detections[0].classIndex, 5)
    }

    /// Ista stvar na nesimetričnoj kutiji — provjerava da se dijeli baš
    /// `inputSize`, a ne npr. 1,0 ili širina kutije.
    func testAsymmetricBoxIsDividedByInputSize() {
        let detections = SegmentationDecoder.decode(
            rows: [row(x1: 320, y1: 320, x2: 640, y2: 480, confidence: 0.9, classIndex: 5)],
            inputSize: 640
        )

        XCTAssertEqual(detections.count, 1)
        XCTAssertEqual(detections[0].rect.minX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(detections[0].rect.midX, 0.75, accuracy: 1e-9)
        XCTAssertEqual(detections[0].rect.midY, 0.625, accuracy: 1e-9)
    }

    func testFiltersByMinConfidence() {
        let rows = [
            row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.9, classIndex: 5),
            row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.3, classIndex: 5),
        ]
        let detections = SegmentationDecoder.decode(rows: rows, inputSize: 640, minConfidence: 0.5)
        XCTAssertEqual(detections.count, 1)
        XCTAssertEqual(detections[0].confidence, 0.9, accuracy: 1e-9)
    }

    func testFiltersByClass() {
        let rows = [
            row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.9, classIndex: 5),
            row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.8, classIndex: 7),
        ]
        let detections = SegmentationDecoder.decode(rows: rows, inputSize: 640, classes: [7])
        XCTAssertEqual(detections.count, 1)
        XCTAssertEqual(detections[0].classIndex, 7)

        // Bez filtra prolaze obje.
        XCTAssertEqual(
            SegmentationDecoder.decode(rows: rows, inputSize: 640).count, 2
        )
    }

    func testSortsByConfidenceDescending() {
        let rows = [
            row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.4, classIndex: 1),
            row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.95, classIndex: 1),
            row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.7, classIndex: 1),
        ]
        let confidences = SegmentationDecoder.decode(
            rows: rows, inputSize: 640, minConfidence: 0.3
        ).map(\.confidence)
        XCTAssertEqual(confidences.count, 3)
        XCTAssertEqual(confidences, confidences.sorted(by: >))
        XCTAssertEqual(confidences[0], 0.95, accuracy: 1e-9)
    }

    /// Redak bez svih 32 koeficijenta nema masku i mora se odbaciti — dopuna
    /// nulama dala bi masku točno na pragu, a to je gore od praznog rezultata.
    func testRowWithoutAllCoefficientsIsRejected() {
        var short = row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.9, classIndex: 5)
        short.removeLast()  // 37 vrijednosti

        XCTAssertEqual(short.count, 37)
        XCTAssertTrue(SegmentationDecoder.decode(rows: [short], inputSize: 640).isEmpty)

        // Ni kraći redak ne smije srušiti dekoder.
        let tiny = [320.0, 320, 640, 480, 0.9, 5]
        XCTAssertTrue(SegmentationDecoder.decode(rows: [tiny], inputSize: 640).isEmpty)
        XCTAssertTrue(SegmentationDecoder.decode(rows: [], inputSize: 640).isEmpty)
    }

    /// Koeficijenti su zadnjih 32 vrijednosti retka, u istom redu.
    func testCoefficientsAreTheTailOfTheRow() {
        let coefficients = (0..<32).map { Double($0) / 32 }
        let detections = SegmentationDecoder.decode(
            rows: [row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.9, classIndex: 5,
                      coefficients: coefficients)],
            inputSize: 640
        )

        XCTAssertEqual(detections.count, 1)
        XCTAssertEqual(detections[0].coefficients.count, 32)
        XCTAssertEqual(detections[0].coefficients, coefficients)
    }

    /// Neispravan ulaz vraća prazno, ne ruši proces.
    func testDegenerateInputIsSafe() {
        XCTAssertTrue(SegmentationDecoder.decode(
            rows: [row(x1: 0, y1: 0, x2: 640, y2: 640, confidence: 0.9, classIndex: 5)],
            inputSize: 0
        ).isEmpty)

        // Kutija bez površine.
        XCTAssertTrue(SegmentationDecoder.decode(
            rows: [row(x1: 100, y1: 100, x2: 100, y2: 100, confidence: 0.9, classIndex: 5)],
            inputSize: 640
        ).isEmpty)
    }

    // MARK: - Sastavljanje maske

    /// Prototip s jednim kanalom i pozitivnim koeficijentom: logit je velik i
    /// pozitivan, pa je cijela maska unutar kutije `true`.
    ///
    /// Plan je namjerno **konstantno 1**, ne 0: uz plan svugdje 0 logit je 0,
    /// sigmoid(0) je točno 0,5, a prag je strog (`>`) — pa nula-plan ne
    /// razlikuje pozitivan od negativnog koeficijenta (vidi
    /// `testZeroPlaneSitsOnThreshold`).
    func testPositiveCoefficientFillsBox() {
        let protos = MaskPrototypes(width: 8, height: 8,
                                    planes: [Float](repeating: 1, count: 64))
        let mask = MaskAssembly.binaryMask(
            coefficients: [10], protos: protos, rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )

        XCTAssertEqual(mask.count, 64)
        XCTAssertTrue(mask.allSatisfy { $0 })
    }

    /// Isti plan, negativan koeficijent: logit je velik i negativan → ništa.
    func testNegativeCoefficientEmptiesBox() {
        let protos = MaskPrototypes(width: 8, height: 8,
                                    planes: [Float](repeating: 1, count: 64))
        let mask = MaskAssembly.binaryMask(
            coefficients: [-10], protos: protos, rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )

        XCTAssertEqual(mask.count, 64)
        XCTAssertFalse(mask.contains(true))
    }

    /// **Izvan kutije je uvijek `false`.** Prototipi su globalni, pa linearna
    /// kombinacija "procuri" i izvan objekta — bez rezanja bi se uz plohu stola
    /// obojala i podloga oko nje.
    func testOutsideBoxIsAlwaysFalse() {
        let protos = MaskPrototypes(width: 8, height: 8,
                                    planes: [Float](repeating: 1, count: 64))
        // Kutija pokriva lijevu polovicu.
        let mask = MaskAssembly.binaryMask(
            coefficients: [10], protos: protos, rect: CGRect(x: 0, y: 0, width: 0.5, height: 1)
        )

        XCTAssertEqual(mask.count, 64)
        for y in 0..<8 {
            for x in 0..<8 {
                XCTAssertEqual(mask[y * 8 + x], x < 4, "piksel (\(x),\(y)) je pogrešan")
            }
        }
    }

    /// Maska je redak-po-redak (y pa x) — bitno jer se obris čita po redovima.
    func testMaskIsRowMajor() {
        var planes = [Float](repeating: 0, count: 8)  // 4×2
        planes[1 * 4 + 1] = 1  // x = 1, y = 1
        let protos = MaskPrototypes(width: 4, height: 2, planes: planes)

        let mask = MaskAssembly.binaryMask(
            coefficients: [10], protos: protos, rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )

        XCTAssertEqual(mask.count, 8)
        for pixel in 0..<8 {
            XCTAssertEqual(mask[pixel], pixel == 5, "piksel \(pixel) je pogrešan")
        }
    }

    /// Prag je strog: sigmoid(0) = 0,5 nije `> 0,5`, pa nula-plan ne prolazi.
    func testZeroPlaneSitsOnThreshold() {
        let protos = MaskPrototypes(width: 4, height: 4,
                                    planes: [Float](repeating: 0, count: 16))
        let mask = MaskAssembly.binaryMask(
            coefficients: [10], protos: protos, rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )
        XCTAssertFalse(mask.contains(true))
    }

    /// Duljine se moraju poklopiti do piksela: inače bi se čitao tuđi plan.
    func testMismatchedLengthsReturnEmpty() {
        // Dva kanala (2·16 = 32 vrijednosti), a samo 1 koeficijent.
        let protos = MaskPrototypes(width: 4, height: 4,
                                    planes: [Float](repeating: 1, count: 32))

        XCTAssertTrue(MaskAssembly.binaryMask(
            coefficients: [10], protos: protos, rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        ).isEmpty)

        // Plan koji nije višekratnik površine.
        let ragged = MaskPrototypes(width: 4, height: 4, planes: [Float](repeating: 1, count: 9))
        XCTAssertTrue(MaskAssembly.binaryMask(
            coefficients: [1], protos: ragged, rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        ).isEmpty)

        // Prazni koeficijenti.
        XCTAssertTrue(MaskAssembly.binaryMask(
            coefficients: [], protos: protos, rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        ).isEmpty)
    }

    /// Kutija izvan prototipa (degenerirana ili izvan slike) daje praznu masku,
    /// bez pucanja na pretvorbi u indeks.
    func testBoxOutsidePrototypeIsEmpty() {
        let protos = MaskPrototypes(width: 4, height: 4,
                                    planes: [Float](repeating: 1, count: 16))

        XCTAssertFalse(MaskAssembly.binaryMask(
            coefficients: [10], protos: protos, rect: CGRect(x: 1.5, y: 0, width: 0.5, height: 1)
        ).contains(true))

        XCTAssertFalse(MaskAssembly.binaryMask(
            coefficients: [10], protos: protos, rect: CGRect(x: 0.5, y: 0, width: 0, height: 1)
        ).contains(true))
    }
}
