import XCTest
@testable import RallyCore

/// Pomoćne funkcije za sintetičke frameove — testovi ne smiju ovisiti o
/// vanjskim datotekama ni o kameri.
enum SyntheticFrame {

    static let backgroundLuma: UInt8 = 100
    static let backgroundChroma: UInt8 = 128

    /// Jednolična siva pozadina.
    static func gray(width: Int, height: Int) -> YCbCrImage {
        let count = width * height
        return YCbCrImage(
            width: width,
            height: height,
            luma: [UInt8](repeating: backgroundLuma, count: count),
            cb: [UInt8](repeating: backgroundChroma, count: count),
            cr: [UInt8](repeating: backgroundChroma, count: count)
        )
    }

    static func background(width: Int, height: Int) -> BackgroundModel {
        let count = width * height
        return BackgroundModel(
            width: width,
            height: height,
            luma: [UInt8](repeating: backgroundLuma, count: count),
            cb: [UInt8](repeating: backgroundChroma, count: count),
            cr: [UInt8](repeating: backgroundChroma, count: count),
            sampleCount: 1
        )
    }

    /// Narančasta loptica u slici (definicija je u BallAppearancePolicy).
    struct BallStyle {
        var luma: UInt8
        var cb: UInt8
        var cr: UInt8

        static let orange = BallStyle(luma: 180, cb: 110, cr: 170)
        static let white = BallStyle(luma: 210, cb: 128, cr: 128)
        static let faintGlare = BallStyle(luma: 130, cb: 122, cr: 134)
    }

    /// Nacrtaj krug na frame (mutira kopiju).
    static func draw(
        discAt centre: Vector2,
        radius: Double,
        style: BallStyle,
        on frame: YCbCrImage,
        hardEdges: Bool = true
    ) -> YCbCrImage {
        var luma = frame.luma
        var cb = frame.cb
        var cr = frame.cr
        let minX = max(0, Int((centre.x - radius).rounded(.down)))
        let maxX = min(frame.width - 1, Int((centre.x + radius).rounded(.up)))
        let minY = max(0, Int((centre.y - radius).rounded(.down)))
        let maxY = min(frame.height - 1, Int((centre.y + radius).rounded(.up)))

        for y in minY...maxY {
            for x in minX...maxX {
                let distance = (Vector2(x: Double(x), y: Double(y)) - centre).length
                guard distance <= radius else { continue }
                if !hardEdges && distance > radius - 1 {
                    continue   // mekši rub: ostaje pozadina u zadnjem prstenu
                }
                let index = y * frame.width + x
                luma[index] = style.luma
                cb[index] = style.cb
                cr[index] = style.cr
            }
        }
        return YCbCrImage(width: frame.width, height: frame.height, luma: luma, cb: cb, cr: cr)
    }

    /// Nacrtaj vodoravnu prugu (refleksija na rubu stola) — mora biti odbačena.
    static func drawStripe(
        at centre: Vector2,
        length: Int,
        thickness: Int,
        style: BallStyle,
        on frame: YCbCrImage
    ) -> YCbCrImage {
        var luma = frame.luma
        var cb = frame.cb
        var cr = frame.cr
        let minX = max(0, Int(centre.x) - length / 2)
        let maxX = min(frame.width - 1, Int(centre.x) + length / 2)
        let minY = max(0, Int(centre.y) - thickness / 2)
        let maxY = min(frame.height - 1, Int(centre.y) + thickness / 2)

        for y in minY...maxY {
            for x in minX...maxX {
                let index = y * frame.width + x
                luma[index] = style.luma
                cb[index] = style.cb
                cr[index] = style.cr
            }
        }
        return YCbCrImage(width: frame.width, height: frame.height, luma: luma, cb: cb, cr: cr)
    }
}

final class PlaneResamplerTests: XCTestCase {

    func testInterleavedPairResamplerKeepsPairsAligned() {
        // Jedan red, 4 para: (10,20) (30,40) (50,60) (70,80)
        let pairs: [UInt8] = [10, 20, 30, 40, 50, 60, 70, 80]
        let result = pairs.withUnsafeBufferPointer { buffer in
            PlaneResampler.resampleInterleavedPair(
                plane: buffer.baseAddress!,
                pairWidth: 4, height: 1, stride: 8,
                targetWidth: 2, targetHeight: 1
            )
        }
        XCTAssertEqual(result.count, 2 * 1 * 2)
        // Prvi izlazni par: prosjek (10,20) i (30,40) → (20, 30)
        XCTAssertEqual(result[0], 20)
        XCTAssertEqual(result[1], 30)
        // Drugi: prosjek (50,60) i (70,80) → (60, 70)
        XCTAssertEqual(result[2], 60)
        XCTAssertEqual(result[3], 70)
    }

    func testInterleavedPairResamplerAveragesBothDimensions() {
        // Dva reda, dva para — cilj je 1×1: prosjek sva četiri para.
        let pairs: [UInt8] = [10, 100, 30, 120, 50, 140, 70, 160]
        let result = pairs.withUnsafeBufferPointer { buffer in
            PlaneResampler.resampleInterleavedPair(
                plane: buffer.baseAddress!,
                pairWidth: 2, height: 2, stride: 4,
                targetWidth: 1, targetHeight: 1
            )
        }
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0], 40)   // Cb: (10+30+50+70)/4
        XCTAssertEqual(result[1], 130)  // Cr: (100+120+140+160)/4
    }

    func testInterleavedPairResamplerAtSameResolutionIsIdentity() {
        var pairs = [UInt8]()
        for index in 0..<(3 * 2 * 2) {
            pairs.append(UInt8(index))
        }
        let result = pairs.withUnsafeBufferPointer { buffer in
            PlaneResampler.resampleInterleavedPair(
                plane: buffer.baseAddress!,
                pairWidth: 3, height: 2, stride: 6,
                targetWidth: 3, targetHeight: 2
            )
        }
        XCTAssertEqual(result, pairs)
    }

    func testBoxAverageHalvesResolution() {
        // 4×4 s vrijednostima 0,10,20,…,150 → 2×2 prosjeka.
        let plane = (0..<16).map { UInt8($0 * 10) }
        let result = plane.withUnsafeBufferPointer { buffer in
            PlaneResampler.resample(
                plane: buffer.baseAddress!,
                width: 4, height: 4, stride: 4,
                targetWidth: 2, targetHeight: 2
            )
        }
        // Gornji lijevi kvadrant: (0+10+40+50)/4 = 25
        XCTAssertEqual(result[0], 25)
        // Gornji desni: (20+30+60+70)/4 = 45
        XCTAssertEqual(result[1], 45)
        // Donji lijevi: (80+90+120+130)/4 = 105
        XCTAssertEqual(result[2], 105)
        // Donji desni: (100+110+140+150)/4 = 125
        XCTAssertEqual(result[3], 125)
    }

    func testUniformPlaneStaysUniform() {
        let plane = [UInt8](repeating: 137, count: 1920 * 1080)
        let result = plane.withUnsafeBufferPointer { buffer in
            PlaneResampler.resample(
                plane: buffer.baseAddress!,
                width: 1920, height: 1080, stride: 1920,
                targetWidth: 960, targetHeight: 540
            )
        }
        XCTAssertEqual(result.count, 960 * 540)
        XCTAssertTrue(result.allSatisfy { $0 == 137 })
    }

    func testNonIntegerFactorUsesNearestNeighbour() {
        let plane = [UInt8](arrayLiteral: 1, 2, 3, 4, 5, 6, 7, 8, 9)
        let result = plane.withUnsafeBufferPointer { buffer in
            PlaneResampler.resample(
                plane: buffer.baseAddress!,
                width: 3, height: 3, stride: 3,
                targetWidth: 2, targetHeight: 2
            )
        }
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result[0], 1)
    }

    func testRespectsStride() {
        // Stride 6 s 3 relevantna stupca: [9,8,7] [6,5,4]
        let plane = [UInt8](arrayLiteral: 9, 8, 7, 0, 0, 0, 6, 5, 4, 0, 0, 0)
        let result = plane.withUnsafeBufferPointer { buffer in
            PlaneResampler.resample(
                plane: buffer.baseAddress!,
                width: 3, height: 2, stride: 6,
                targetWidth: 3, targetHeight: 2
            )
        }
        XCTAssertEqual(result, [9, 8, 7, 6, 5, 4])
    }
}

final class BallCandidateDetectorTests: XCTestCase {

    private func detect(_ frame: YCbCrImage, policy: BallAppearancePolicy = .auto) -> [BallCandidate] {
        BallCandidateDetector.detect(
            in: frame,
            background: SyntheticFrame.background(width: frame.width, height: frame.height),
            policy: policy
        )
    }

    func testFindsOrangeBallAndReportsSubPixelCentre() {
        let base = SyntheticFrame.gray(width: 200, height: 120)
        let frame = SyntheticFrame.draw(
            discAt: Vector2(x: 100.3, y: 60.7),
            radius: 8,
            style: .orange,
            on: base
        )
        let candidates = detect(frame, policy: .orangeBall)
        XCTAssertEqual(candidates.count, 1)
        let candidate = try? XCTUnwrap(candidates.first)
        XCTAssertEqual(candidate?.pixel.x ?? 0, 100.3, accuracy: 0.6)
        XCTAssertEqual(candidate?.pixel.y ?? 0, 60.7, accuracy: 0.6)
        // Površina diska polumjera 8 je ~201 px.
        XCTAssertEqual(Double(candidate?.area ?? 0), 201, accuracy: 25)
        XCTAssertEqual(candidate?.radiusPixels ?? 0, 8, accuracy: 0.8)
    }

    func testFindsWhiteBallUnderAutoPolicy() {
        let base = SyntheticFrame.gray(width: 200, height: 120)
        let frame = SyntheticFrame.draw(discAt: Vector2(x: 50, y: 40), radius: 6, style: .white, on: base)
        let candidates = detect(frame, policy: .auto)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates[0].pixel.x, 50, accuracy: 1.0)
    }

    func testRejectsBlobTooSmall() {
        let base = SyntheticFrame.gray(width: 100, height: 100)
        let frame = SyntheticFrame.draw(discAt: Vector2(x: 50, y: 50), radius: 1, style: .orange, on: base)
        XCTAssertTrue(detect(frame, policy: .orangeBall).isEmpty)
    }

    func testRejectsVeryLargeBlob() {
        let base = SyntheticFrame.gray(width: 400, height: 400)
        let frame = SyntheticFrame.draw(discAt: Vector2(x: 200, y: 200), radius: 60, style: .orange, on: base)
        XCTAssertTrue(detect(frame, policy: .orangeBall).isEmpty, "velika ploha nije loptica")
    }

    func testRejectsElongatedReflectionStripe() {
        let base = SyntheticFrame.gray(width: 300, height: 120)
        let frame = SyntheticFrame.drawStripe(
            at: Vector2(x: 150, y: 60),
            length: 200,
            thickness: 3,
            style: .orange,
            on: base
        )
        XCTAssertTrue(detect(frame, policy: .orangeBall).isEmpty, "odsjaj na rubu stola nije loptica")
    }

    func testStaticOrangeObjectIsInvisibleAfterBackgroundSubtraction() {
        // Narančasti predmet (torbica) je dio pozadine — ne smije se detektirati.
        let base = SyntheticFrame.gray(width: 200, height: 120)
        let scene = SyntheticFrame.draw(discAt: Vector2(x: 30, y: 30), radius: 12, style: .orange, on: base)
        let background = BackgroundModel(
            width: scene.width,
            height: scene.height,
            luma: scene.luma,
            cb: scene.cb,
            cr: scene.cr,
            sampleCount: 41
        )
        let candidates = BallCandidateDetector.detect(in: scene, background: background, policy: .orangeBall)
        XCTAssertTrue(candidates.isEmpty, "statični objekt u pozadini ne smije biti kandidat")
    }

    func testWeakGlareIsRejected() {
        let base = SyntheticFrame.gray(width: 200, height: 120)
        let frame = SyntheticFrame.draw(discAt: Vector2(x: 80, y: 60), radius: 7, style: .faintGlare, on: base)
        XCTAssertTrue(detect(frame, policy: .orangeBall).isEmpty)
    }

    func testTwoSeparateBallsGiveTwoCandidates() {
        let base = SyntheticFrame.gray(width: 300, height: 150)
        let withFirst = SyntheticFrame.draw(discAt: Vector2(x: 60, y: 75), radius: 7, style: .orange, on: base)
        let frame = SyntheticFrame.draw(discAt: Vector2(x: 240, y: 40), radius: 7, style: .orange, on: withFirst)
        let candidates = detect(frame, policy: .orangeBall)
        XCTAssertEqual(candidates.count, 2)
    }

    func testStrongSupportCountsOnlyStrongPixels() {
        let base = SyntheticFrame.gray(width: 200, height: 120)
        let frame = SyntheticFrame.draw(discAt: Vector2(x: 100, y: 60), radius: 9, style: .orange, on: base)
        let candidates = detect(frame, policy: .orangeBall)
        let candidate = try? XCTUnwrap(candidates.first)
        XCTAssertGreaterThan(candidate?.strongSupport ?? 0, 100)
        XCTAssertLessThanOrEqual(candidate?.strongSupport ?? 0, candidate?.area ?? 0)
    }
}

final class BallTrackerTests: XCTestCase {

    private func candidate(_ x: Double, _ y: Double, strong: Int = 200, area: Int = 120) -> BallCandidate {
        BallCandidate(
            pixel: Vector2(x: x, y: y),
            area: area,
            boundingWidth: 12,
            boundingHeight: 12,
            warmthScore: 30,
            strongSupport: strong
        )
    }

    func testTracksStraightMotion() {
        var perFrame = [[BallCandidate]]()
        for frame in 0..<40 {
            perFrame.append([candidate(100 + 8 * Double(frame), 50)])
        }
        let observations = BallTracker.track(
            perFrame: perFrame,
            dead: [Bool](repeating: false, count: 40 * 30),
            frameWidth: 960,
            frameHeight: 540,
            speedScale: 8
        )
        XCTAssertEqual(observations.count, 40)
        XCTAssertTrue(observations.allSatisfy(\.isMeasured))
        XCTAssertEqual(observations.last?.pixel.x ?? 0, 100 + 8 * 39, accuracy: 1)
    }

    func testCoastsThroughShortGap() {
        var perFrame = [[BallCandidate]]()
        for frame in 0..<40 {
            if frame >= 20 && frame < 24 {
                perFrame.append([])          // loptica zaklonjena 4 framea
            } else {
                perFrame.append([candidate(100 + 8 * Double(frame), 50)])
            }
        }
        let observations = BallTracker.track(
            perFrame: perFrame,
            dead: [Bool](repeating: false, count: 40 * 30),
            frameWidth: 960,
            frameHeight: 540,
            speedScale: 8
        )
        let coasted = observations.filter { !$0.isMeasured }
        XCTAssertFalse(coasted.isEmpty, "kratki prekid mora biti premošten")
        XCTAssertTrue(coasted.allSatisfy { $0.coast <= 5 })
        // Nakon prekida track se vraća na pravu putanju.
        XCTAssertEqual(observations.last?.pixel.x ?? 0, 100 + 8 * 39, accuracy: 12)
    }

    func testStaticLatchRejectsObjectThatDoesNotMove() {
        // Lažni pozitiv koji stoji na mjestu (igrač u kadru).
        var perFrame = [[BallCandidate]]()
        for _ in 0..<40 {
            perFrame.append([candidate(300, 200, strong: 400, area: 400)])
        }
        let observations = BallTracker.track(
            perFrame: perFrame,
            dead: [Bool](repeating: false, count: 40 * 30),
            frameWidth: 960,
            frameHeight: 540,
            speedScale: 8
        )
        XCTAssertLessThan(observations.count, 25, "statični objekt mora biti odbačen (latch)")
    }

    func testDeadZonesMarkCrowdedCells() {
        var perFrame = [[BallCandidate]]()
        for frame in 0..<20 {
            perFrame.append([
                candidate(100, 100, strong: 400),
                candidate(104, 103, strong: 400),
                candidate(99, 106, strong: 400)
            ])
            // Loptica koja prođe kroz ćeliju u jednom frameu i ode — to nije statični objekt.
            if frame == 7 {
                perFrame[frame].append(candidate(500, 300, strong: 400))
            }
        }
        let dead = BallTracker.deadZones(perFrame: perFrame, width: 960, height: 540, speedScale: 8)
        let cellSize = BallTrackerConfig().deadZoneCellSize
        let gridWidth = 960 / cellSize + 1
        let crowdedIndex = (100 / cellSize) * gridWidth + (100 / cellSize)
        let transientIndex = (300 / cellSize) * gridWidth + (500 / cellSize)
        XCTAssertTrue(dead[crowdedIndex], "pretrpana ćelija mora biti mrtva")
        XCTAssertFalse(dead[transientIndex], "ćelija kroz koju loptica samo prođe ne smije biti mrtva")
    }

    func testIgnoresWeakCandidatesOnAcquisition() {
        // Slab dokaz (odsjaj) ne smije pokrenuti track.
        var perFrame = [[BallCandidate]]()
        for _ in 0..<30 {
            perFrame.append([candidate(200, 100, strong: 20, area: 40)])
        }
        let observations = BallTracker.track(
            perFrame: perFrame,
            dead: [Bool](repeating: false, count: 30 * 30),
            frameWidth: 960,
            frameHeight: 540,
            speedScale: 8
        )
        XCTAssertTrue(observations.isEmpty)
    }
}

final class ArcSegmenterTests: XCTestCase {

    private func observation(_ frame: Int, _ x: Double, _ y: Double, coast: Int = 0) -> TrackedObservation {
        TrackedObservation(frameIndex: frame, pixel: Vector2(x: x, y: y), area: 120, coast: coast)
    }

    func testSplitsOnFrameGaps() {
        let observations = [
            observation(0, 0, 0), observation(1, 10, 0), observation(2, 20, 0),
            observation(10, 40, 0), observation(11, 50, 0)
        ]
        let segments = ArcSegmenter.segments(observations)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].count, 3)
        XCTAssertEqual(segments[1].count, 2)
    }

    func testPostFilterTrimsCoastedEndsAndKeepsRealMotion() {
        var observations = [TrackedObservation]()
        for frame in 0..<30 {
            observations.append(observation(frame, Double(frame) * 10, 50))
        }
        // Dodaj premoštene frameove na kraj.
        observations.append(observation(30, 300, 50, coast: 1))
        observations.append(observation(31, 300, 50, coast: 2))

        let filtered = ArcSegmenter.postFilter(observations, speedScale: 8)
        XCTAssertFalse(filtered.contains { !$0.isMeasured })
        XCTAssertEqual(filtered.count, 30)
    }

    func testPostFilterRejectsStaticTrack() {
        var observations = [TrackedObservation]()
        for frame in 0..<30 {
            observations.append(observation(frame, 200, 100))
        }
        XCTAssertTrue(ArcSegmenter.postFilter(observations, speedScale: 8).isEmpty)
    }

    func testSplitAtBouncesFindsVShape() {
        // Loptica pada (y raste), skoči i diže se (y pada).
        var observations = [TrackedObservation]()
        for frame in 0..<40 {
            let distance = abs(Double(frame) - 20)
            observations.append(observation(frame, 100 + Double(frame) * 6, 200 - distance * 6))
        }
        let arcs = ArcSegmenter.splitAtBounces(observations)
        XCTAssertEqual(arcs.count, 2)
        // Skok je oko framea 20.
        XCTAssertEqual(arcs[1].first?.frameIndex ?? 0, 21, accuracy: 2)
    }

    func testStraightFlightGivesOneArc() {
        var observations = [TrackedObservation]()
        for frame in 0..<30 {
            observations.append(observation(frame, 100 + Double(frame) * 10, 100 + Double(frame) * 2))
        }
        XCTAssertEqual(ArcSegmenter.splitAtBounces(observations).count, 1)
    }

    func testArcsRequireEnoughMeasurements() {
        // Prag iz postFiltera: max(3, round(1.32 × fps/30)) mjerenja — na
        // 240 fps to je 11 frameova, odnosno ~44 ms letа. Kraći lukovi su šum.
        var observations = [TrackedObservation]()
        // Prekratki luk: 4 framea (odbačen).
        for frame in 0..<4 {
            observations.append(observation(frame, Double(frame) * 30, 0))
        }
        // Zatamnjeni luk koji se jedva miče (odbačen).
        for frame in 10..<30 {
            observations.append(observation(frame, 400, 100))
        }
        // Pravi luk: 20 frameova, 30 px po frameu.
        for frame in 40..<60 {
            observations.append(observation(frame, Double(frame - 40) * 30, 200))
        }

        let arcs = ArcSegmenter.arcs(from: observations, speedScale: 8)
        XCTAssertEqual(arcs.count, 1)
        XCTAssertEqual(arcs[0].measuredCount, 20)
        XCTAssertEqual(arcs[0].startFrame, 40)
    }

    func testPostFilterMinimumScalesWithFrameRate() {
        // Na 30 fps prag je ~3 framea (100 ms), na 240 fps ~11 (46 ms) — tj.
        // minimalno trajanje luka je konstantno u sekundama.
        var observations = [TrackedObservation]()
        for frame in 0..<6 {
            observations.append(observation(frame, Double(frame) * 40, 0))
        }
        XCTAssertFalse(ArcSegmenter.postFilter(observations, speedScale: 1).isEmpty)
        XCTAssertTrue(ArcSegmenter.postFilter(observations, speedScale: 8).isEmpty)
    }

    func testArcMetricsAreComputed() {
        var observations = [TrackedObservation]()
        for frame in 0..<20 {
            observations.append(observation(frame, Double(frame) * 12, 80))
        }
        let arc = RallyArc(observations: observations)
        XCTAssertEqual(arc.startFrame, 0)
        XCTAssertEqual(arc.endFrame, 19)
        XCTAssertEqual(arc.measuredCount, 20)
        XCTAssertEqual(arc.medianStepPixels, 12, accuracy: 0.001)
        XCTAssertEqual(arc.duration, 19)
    }
}
