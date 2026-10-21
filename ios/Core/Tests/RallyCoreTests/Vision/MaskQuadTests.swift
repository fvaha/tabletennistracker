import CoreGraphics
import XCTest
@testable import RallyCore

/// Četiri kuta plohe stola iz maske: uvećanje, prag, ljuska, četiri pravca.
///
/// Testovi su deterministički — modela i prototipova nema, maske se pišu rukom
/// — pa se može provjeriti baš ono što se lako pogriješi: gdje kut sjedne u
/// odnosu na rub, što se dogodi s trokutom i praznom maskom, i da uvećanje
/// stvarno interpolira, a ne rasteže piksele.
final class MaskQuadTests: XCTestCase {

    // MARK: - Pomoćno

    /// Logiti zadane maske: `+10` unutra, `-10` izvana.
    ///
    /// Namjerno ne 0/1: prag 0,5 je logit 0, pa se ±10 ponaša kao u stvarnom
    /// toku, gdje su logiti koeficijenti puta prototipi, a izvan kutije detekcije
    /// stoji vrlo negativna vrijednost.
    private func logits(width: Int, height: Int, _ inside: (Int, Int) -> Bool) -> [Float] {
        var values = [Float](repeating: -10, count: width * height)
        for y in 0..<height {
            for x in 0..<width where inside(x, y) {
                values[y * width + x] = 10
            }
        }
        return values
    }

    /// Normalizirane točke natrag u piksele maske — da tolerancije u testu budu
    /// u pikselima, a ne u djelićima koji se teško provjere na oko.
    private func pixels(_ corners: [CGPoint], width: Int, height: Int) -> [CGPoint] {
        corners.map { CGPoint(x: $0.x * Double(width), y: $0.y * Double(height)) }
    }

    /// Jesu li kutovi jedan-na-jedan blizu očekivanih (unutar `tolerance` piksela).
    private func matching(_ actual: [CGPoint], _ expected: [CGPoint], tolerance: Double) -> Bool {
        guard actual.count == expected.count else { return false }
        var remaining = expected
        for point in actual {
            guard let index = remaining.firstIndex(where: {
                hypot($0.x - point.x, $0.y - point.y) <= tolerance
            }) else { return false }
            remaining.remove(at: index)
        }
        return remaining.isEmpty
    }

    /// Provjeri broj, poredak (u 0–1) i položaj kutova.
    private func assertCorners(
        _ corners: [CGPoint],
        match expected: [CGPoint],
        width: Int,
        height: Int,
        tolerance: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(corners.count, 4, "nije vraćeno četiri kuta", file: file, line: line)
        guard corners.count == 4 else { return }

        // Rubovi mogu pasti koju jedinicu zadnjeg bita ispod 0 — to je
        // zaokruživanje pri uklapanju pravca, ne izlazak iz kadra.
        let bounds = -1e-9...(1 + 1e-9)
        XCTAssertTrue(
            corners.allSatisfy { bounds.contains($0.x) && bounds.contains($0.y) },
            "kut izvan 0–1: \(corners)", file: file, line: line
        )

        let actual = pixels(corners, width: width, height: height)
        XCTAssertTrue(
            matching(actual, expected, tolerance: tolerance),
            "kutovi \(actual) ne odgovaraju \(expected)", file: file, line: line
        )
    }

    /// Površina četverokuta u zadanom poretku (shoelace).
    private func signedArea(_ polygon: [CGPoint]) -> Double {
        var sum = 0.0
        for index in polygon.indices {
            let next = polygon[(index + 1) % polygon.count]
            sum += polygon[index].x * next.y - next.x * polygon[index].y
        }
        return 0.5 * sum
    }

    private func triangleArea(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double {
        0.5 * ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x))
    }

    // MARK: - Uklapanje četverokuta

    /// Osno poravnat pravokutnik u maski 100×80: x 20–80, y 15–65.
    ///
    /// Tolerancija 1,5 px: nakon uvećanja 4× i pragiranja rub sjedne na
    /// četvrtinu piksela (logit prijeđe 0 između dva piksela), pa kut nije točno
    /// na pikselu ruba nego tik unutar njega — to je i smisao uvećanja.
    func testAxisAlignedRectangleGivesFourCorners() {
        let width = 100
        let height = 80
        let values = logits(width: width, height: height) {
            (20...80).contains($0) && (15...65).contains($1)
        }

        let corners = MaskQuad.fit(values: values, width: width, height: height)

        assertCorners(
            corners,
            match: [
                CGPoint(x: 20, y: 15), CGPoint(x: 80, y: 15),
                CGPoint(x: 80, y: 65), CGPoint(x: 20, y: 65),
            ],
            width: width, height: height, tolerance: 1.5
        )
    }

    /// Rotacija za 45°: kutovi plohe su na dijagonalama, rubovi su stepenice.
    ///
    /// Tolerancija 1 px (izmjereno ~0,25 px): stepenica od 45° nije savršen
    /// pravac, ali uklapanje pravca na stepenice pogriješi samo djelić piksela —
    /// koraci se rasporede oko prave linije, pa se pogreške ponište. Upravo
    /// takav uklopljeni pravac i treba u stvarnom kadru, gdje ploha gotovo
    /// nikada nije osno poravnata.
    func testRotatedRectangleGivesRotatedCorners() {
        let width = 100
        let height = 80
        let centerX = 50.0
        let centerY = 40.0
        let halfLong = 30.0
        let halfShort = 10.0
        let angle = Double.pi / 4
        let cosine = cos(angle)
        let sine = sin(angle)

        let values = logits(width: width, height: height) { x, y in
            let dx = Double(x) - centerX
            let dy = Double(y) - centerY
            // Natrag u koordinate pravokutnika: tamo je provjera osno poravnata.
            let along = dx * cosine + dy * sine
            let across = -dx * sine + dy * cosine
            return abs(along) <= halfLong && abs(across) <= halfShort
        }

        let corners = MaskQuad.fit(values: values, width: width, height: height)

        let expected = [
            (halfLong, halfShort), (halfLong, -halfShort),
            (-halfLong, -halfShort), (-halfLong, halfShort),
        ].map { along, across in
            CGPoint(
                x: centerX + along * cosine - across * sine,
                y: centerY + along * sine + across * cosine
            )
        }

        assertCorners(
            corners, match: expected, width: width, height: height, tolerance: 1
        )
    }

    /// Trapez — perspektiva: gornji rub (y = 20) je kraći od donjeg (y = 60).
    ///
    /// Ovo je oblik koji maska stvarno ima u kadru, pa se provjerava da se
    /// uklapanje ne "ispravi" u pravokutnik.
    func testTrapezoidGivesItsCorners() {
        let width = 100
        let height = 80
        let topY = 20
        let bottomY = 60

        let values = logits(width: width, height: height) { x, y in
            guard (topY...bottomY).contains(y) else { return false }
            let t = Double(y - topY) / Double(bottomY - topY)
            let left = 35 - 15 * t
            let right = 65 + 15 * t
            return Double(x) >= left && Double(x) <= right
        }

        let corners = MaskQuad.fit(values: values, width: width, height: height)

        assertCorners(
            corners,
            match: [
                CGPoint(x: 35, y: 20), CGPoint(x: 65, y: 20),
                CGPoint(x: 80, y: 60), CGPoint(x: 20, y: 60),
            ],
            width: width, height: height, tolerance: 1
        )
    }

    /// Kutovi su poredani **ciklički** (rub-do-ruba), ne dijagonalno.
    ///
    /// Provjera: površina četverokuta u tom poretku mora biti zbroj površina
    /// dvaju trokuta na koje ga dijagonala (0,2) dijeli. Kod poretka "leptir"
    /// jedan trokut ide u suprotnom smjeru pa se površine ponište.
    func testCornersAreOrderedCyclically() {
        let width = 100
        let height = 80
        let values = logits(width: width, height: height) {
            (20...80).contains($0) && (15...65).contains($1)
        }

        let corners = MaskQuad.fit(values: values, width: width, height: height)
        XCTAssertEqual(corners.count, 4)
        guard corners.count == 4 else { return }

        let quad = abs(signedArea(corners))
        let split = abs(triangleArea(corners[0], corners[1], corners[2]))
            + abs(triangleArea(corners[0], corners[2], corners[3]))
        XCTAssertEqual(quad, split, accuracy: 1e-9, "poredak kutova nije ciklički")
    }

    /// Maska preko cijelog kadra: kutovi su uglovi slike, a rubovi se čitaju
    /// kao isključeni (padding) — inače maska koja dodiruje rub ne bi imala
    /// rubnih piksela i uklapanje bi palo.
    ///
    /// Zadnji uključeni piksel je indeks 99 (normalizirano 0,99), a pravac sjedne
    /// na 99,75 — pola piksela dalje, jer je to *vanjski* rub zadnjeg piksela.
    func testFullMaskGivesFrameCorners() {
        let width = 100
        let height = 80
        let values = [Float](repeating: 10, count: width * height)

        let corners = MaskQuad.fit(values: values, width: width, height: height)

        assertCorners(
            corners,
            match: [
                CGPoint(x: 0, y: 0), CGPoint(x: 99.75, y: 0),
                CGPoint(x: 99.75, y: 79.75), CGPoint(x: 0, y: 79.75),
            ],
            width: width, height: height, tolerance: 0.5
        )
    }

    /// Prazna maska nema kutove: ni svi logiti duboko pod pragom, ni svi točno
    /// na pragu (logit 0 → vjerojatnost 0,5 ne prolazi **strogi** prag).
    func testEmptyMaskGivesNoCorners() {
        let width = 100
        let height = 80

        XCTAssertTrue(MaskQuad.fit(
            values: [Float](repeating: -10, count: width * height), width: width, height: height
        ).isEmpty)
        XCTAssertTrue(MaskQuad.fit(
            values: [Float](repeating: 0, count: width * height), width: width, height: height
        ).isEmpty)
    }

    /// Premala maska: ispod 8 piksela po stranici nema unutrašnjosti, pa je
    /// "ljuska" cijela maska i svaki pravac prolazi kroz sve kutove. Uklapanje se
    /// zato odbija — prazan rezultat je bolji od četiri izmišljena kuta.
    func testTinyMaskGivesNoCorners() {
        XCTAssertTrue(MaskQuad.fit(
            values: [Float](repeating: 10, count: 9), width: 3, height: 3
        ).isEmpty)
        XCTAssertTrue(MaskQuad.fit(
            values: [Float](repeating: 10, count: 12), width: 4, height: 3
        ).isEmpty)
    }

    /// Neispravne dimenzije se odbijaju, bez pucanja na indeksiranju.
    func testMismatchedDimensionsGiveNoCorners() {
        let values = [Float](repeating: 10, count: 9)
        XCTAssertTrue(MaskQuad.fit(values: values, width: 3, height: 4).isEmpty)
        XCTAssertTrue(MaskQuad.fit(values: values, width: 0, height: 0).isEmpty)
        XCTAssertTrue(MaskQuad.fit(values: [], width: 100, height: 80).isEmpty)
        XCTAssertTrue(MaskQuad.fit(values: values, width: -3, height: -3).isEmpty)
    }

    /// Trokut: ljuska ima tri kuta, pa četvrti zametak nema odakle doći.
    ///
    /// Ovisno o tome gdje zametci sjednu, uklapanje vrati **prazno** (zametaka
    /// nema četiri različita) ili četiri točke koje nisu vrhovi trokuta — zato
    /// se ovdje traži samo da se ne sruši i da rezultat ostane unutar kadra.
    func testTriangleEitherFailsOrReturnsFourCornersInsideFrame() {
        let width = 100
        let height = 80
        let values = logits(width: width, height: height) { x, y in
            guard (15...65).contains(y) else { return false }
            return (15...(15 + (y - 15))).contains(x)
        }

        let corners = MaskQuad.fit(values: values, width: width, height: height)

        // U praksi ovdje ispadnu četiri točke, ali jedna od njih sjedne **na
        // hipotenuzu** (npr. ~(41, 40)) — uklapanje četiriju pravaca i na trokutu
        // nađe četverokut. Zato je provjera namjerno labava: trokut nije ploha
        // stola, pa je i "prazno" i "četiri točke" pošten ishod; bitno je samo
        // da se ne sruši i da ne vrati smeće izvan kadra.
        XCTAssertTrue(
            corners.isEmpty || corners.count == 4,
            "trokut je dao \(corners.count) točaka"
        )
        if corners.count == 4 {
            XCTAssertEqual(Set(corners.map { "\($0.x),\($0.y)" }).count, 4, "kutovi se ponavljaju")
        }
        let bounds = -1e-9...(1 + 1e-9)
        XCTAssertTrue(
            corners.allSatisfy { bounds.contains($0.x) && bounds.contains($0.y) },
            "kut izvan kadra: \(corners)"
        )
    }

    // MARK: - Uvećanje

    /// 2×2 → 4×4 dvostrukim faktorom: kutne vrijednosti ostaju iste, a točka u
    /// sredini je prosjek svih četiriju (čita točno sredinu ćelije).
    ///
    /// Ulaz je namjerno 0, 1, 2, 3 — svaka vrijednost je različita, pa se iz
    /// izlaza vidi je li se čitalo pravo mjesto.
    func testBilinearUpsampleKeepsCornersAndAveragesMiddle() {
        let result = MaskUpsample.bilinear(
            values: [0, 1, 2, 3], width: 2, height: 2, factor: 2
        )

        XCTAssertEqual(result.width, 4)
        XCTAssertEqual(result.height, 4)
        XCTAssertEqual(result.values.count, 16)

        func value(_ x: Int, _ y: Int) -> Float { result.values[y * 4 + x] }

        XCTAssertEqual(value(0, 0), 0, accuracy: 1e-5)
        XCTAssertEqual(value(3, 0), 1, accuracy: 1e-5)
        XCTAssertEqual(value(0, 3), 2, accuracy: 1e-5)
        XCTAssertEqual(value(3, 3), 3, accuracy: 1e-5)

        // Sredina čita (0,5; 0,5) — prosjek svih četiriju: (0+1+2+3)/4 = 1,5.
        XCTAssertEqual(value(1, 1), 1.5, accuracy: 1e-5)
        // Polovica puta između prvog i drugog stupca.
        XCTAssertEqual(value(1, 0), 0.5, accuracy: 1e-5)
        // Zadnji stupac se clampa na zadnji piksel, a redak se interpolira.
        XCTAssertEqual(value(3, 1), 2, accuracy: 1e-5)
    }

    /// Konstantna maska ostaje konstantna — interpolacija ne izmišlja rubove.
    func testBilinearUpsampleKeepsConstantMaskConstant() {
        let result = MaskUpsample.bilinear(
            values: [Float](repeating: 7, count: 12), width: 4, height: 3, factor: 3
        )

        XCTAssertEqual(result.width, 12)
        XCTAssertEqual(result.height, 9)
        XCTAssertEqual(result.values.count, 108)
        XCTAssertTrue(result.values.allSatisfy { $0 == 7 })
    }

    /// Faktor 1 (i manje) nema što raditi — vraća se ulaz.
    func testUpsampleWithSingleFactorReturnsInput() {
        let result = MaskUpsample.bilinear(values: [1, 2, 3, 4], width: 2, height: 2, factor: 1)

        XCTAssertEqual(result.width, 2)
        XCTAssertEqual(result.height, 2)
        XCTAssertEqual(result.values, [1, 2, 3, 4])
    }

    /// Neispravan ulaz vraća prazno, ne ruši proces.
    func testUpsampleRejectsMismatchedInput() {
        let result = MaskUpsample.bilinear(values: [1, 2, 3], width: 2, height: 2, factor: 2)
        XCTAssertTrue(result.values.isEmpty)
        XCTAssertEqual(result.width, 0)
        XCTAssertEqual(result.height, 0)

        XCTAssertTrue(MaskUpsample.bilinear(values: [], width: 0, height: 0, factor: 4).values.isEmpty)
    }

    // MARK: - Logiti

    /// Logiti su `koef·prototip` unutar kutije, a izvan kutije duboko pod
    /// pragom — inače bi se uz plohu stola obojala i podloga (prototipi su
    /// globalni, pa kombinacija "procuri" izvan objekta).
    ///
    /// Uz to se provjerava da se `sigmoid(logit) > prag` poklapa s postojećim
    /// `binaryMask` — ista odluka, samo prije uvećanja.
    func testLogitsMatchBinaryMaskInsideAndGoNegativeOutside() {
        let protos = MaskPrototypes(width: 8, height: 8, planes: [Float](repeating: 1, count: 64))
        // Kutija pokriva lijevu polovicu.
        let rect = CGRect(x: 0, y: 0, width: 0.5, height: 1)

        let logits = MaskAssembly.logits(coefficients: [10], protos: protos, rect: rect)
        let mask = MaskAssembly.binaryMask(coefficients: [10], protos: protos, rect: rect)

        XCTAssertEqual(logits.count, 64)
        XCTAssertEqual(mask.count, 64)

        for y in 0..<8 {
            for x in 0..<8 {
                let logit = Double(logits[y * 8 + x])
                if x < 4 {
                    XCTAssertEqual(logit, 10, accuracy: 1e-4)
                } else {
                    XCTAssertLessThan(logit, -10, "izvan kutije logit nije duboko negativan")
                }
                XCTAssertEqual(mask[y * 8 + x], 1 / (1 + exp(-logit)) > 0.5)
            }
        }
    }

    /// Logit je zbroj po svim kanalima, a piksel bez doprinosa ostaje 0 (točno
    /// na pragu — strogi ga prag ne propušta).
    func testLogitsSumAllChannels() {
        var planes = [Float](repeating: 0, count: 32)  // 2 kanala × 4×4
        planes[0] = 1         // prvi kanal, piksel (0,0)
        planes[16 + 1] = 1    // drugi kanal, piksel (1,0)
        let protos = MaskPrototypes(width: 4, height: 4, planes: planes)

        let logits = MaskAssembly.logits(
            coefficients: [2, 3], protos: protos, rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )

        XCTAssertEqual(logits.count, 16)
        XCTAssertEqual(Double(logits[0]), 2, accuracy: 1e-5)
        XCTAssertEqual(Double(logits[1]), 3, accuracy: 1e-5)
        XCTAssertEqual(Double(logits[2]), 0, accuracy: 1e-5)
    }

    /// Duljine se moraju poklopiti do piksela, kao u `binaryMask`.
    func testLogitsRejectMismatchedShapes() {
        let rect = CGRect(x: 0, y: 0, width: 1, height: 1)

        // Dva kanala (2·16 = 32 vrijednosti), a samo 1 koeficijent.
        let protos = MaskPrototypes(width: 4, height: 4, planes: [Float](repeating: 1, count: 32))
        XCTAssertTrue(MaskAssembly.logits(coefficients: [1], protos: protos, rect: rect).isEmpty)
        XCTAssertTrue(MaskAssembly.logits(coefficients: [], protos: protos, rect: rect).isEmpty)

        // Plan koji nije višekratnik površine.
        let ragged = MaskPrototypes(width: 4, height: 4, planes: [Float](repeating: 1, count: 9))
        XCTAssertTrue(MaskAssembly.logits(coefficients: [1], protos: ragged, rect: rect).isEmpty)
    }

    /// Prazna kutija ne ostavlja ni jedan piksel iznad praga — cijela maska je
    /// pozadina, bez pucanja na pretvorbi u indeks.
    func testLogitsWithEmptyBoxAreAllBackground() {
        let protos = MaskPrototypes(width: 4, height: 4, planes: [Float](repeating: 1, count: 16))

        let outside = MaskAssembly.logits(
            coefficients: [10], protos: protos, rect: CGRect(x: 1.5, y: 0, width: 0.5, height: 1)
        )
        XCTAssertEqual(outside.count, 16)
        XCTAssertTrue(outside.allSatisfy { $0 < -10 })

        let degenerate = MaskAssembly.logits(
            coefficients: [10], protos: protos, rect: CGRect(x: 0.5, y: 0, width: 0, height: 1)
        )
        XCTAssertEqual(degenerate.count, 16)
        XCTAssertTrue(degenerate.allSatisfy { $0 < -10 })
    }

    /// Cijeli tok bez modela: prototip oblika stola → logiti → četiri kuta.
    ///
    /// Ovo je i provjera mjerila: prototip je 64×64, ploha zauzima 25×34 px, a
    /// kut ipak sjedne na četvrtinu piksela — upravo zato se uvećava.
    func testLogitsThroughFitGiveTableCorners() {
        let width = 64
        let height = 64
        var planes = [Float](repeating: -1, count: width * height)
        for y in 15...48 {
            for x in 20...44 { planes[y * width + x] = 1 }
        }
        let protos = MaskPrototypes(width: width, height: height, planes: planes)

        let logits = MaskAssembly.logits(
            coefficients: [10], protos: protos,
            rect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )
        let corners = MaskQuad.fit(values: logits, width: width, height: height)

        assertCorners(
            corners,
            match: [
                CGPoint(x: 20, y: 15), CGPoint(x: 44, y: 15),
                CGPoint(x: 44, y: 48), CGPoint(x: 20, y: 48),
            ],
            width: width, height: height, tolerance: 1
        )
    }
}
