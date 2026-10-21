import XCTest
@testable import RallyCore

final class FrameRingBufferTests: XCTestCase {

    private func frame(_ index: Int, width: Int = 4, height: Int = 2) -> YCbCrImage {
        let count = width * height
        return YCbCrImage(
            width: width, height: height,
            luma: [UInt8](repeating: UInt8(index % 200), count: count),
            cb: [UInt8](repeating: 128, count: count),
            cr: [UInt8](repeating: 128, count: count)
        )
    }

    func testKeepsOnlyLastN() {
        let buffer = FrameRingBuffer(capacity: 5)
        for index in 0..<12 { buffer.append(frame(index)) }
        XCTAssertEqual(buffer.count, 5)
        XCTAssertEqual(buffer.latest(3).map { $0.luma[0] }, [9, 10, 11])
    }

    func testSnapshotIsChronologicalAcrossWrap() {
        let buffer = FrameRingBuffer(capacity: 3)
        for index in 0..<5 { buffer.append(frame(index)) }
        XCTAssertEqual(buffer.snapshot().map { $0.luma[0] }, [2, 3, 4])
    }

    func testLatestClampsToAvailable() {
        let buffer = FrameRingBuffer(capacity: 10)
        for index in 0..<3 { buffer.append(frame(index)) }
        XCTAssertEqual(buffer.latest(100).count, 3)
        XCTAssertTrue(buffer.latest(0).isEmpty)
    }

    func testCapacityAndMemory() {
        XCTAssertEqual(FrameRingBuffer.requiredCapacity(frameRate: 240, seconds: 2), 480)
        // Tri ravnine po pikselu.
        XCTAssertEqual(FrameRingBuffer.memoryFootprint(width: 100, height: 50, capacity: 10), 100 * 50 * 3 * 10)
    }
}

final class RallyAnalyzerTests: XCTestCase {

    /// Sintetički rally: loptica prelazi kadar po dijagonali.
    ///
    /// **Brzina je namjerno realistična u odnosu na kadar.** Ako loptica ide
    /// 3 px/frame u kadru od 160 px, pravilo "mrtvih zona" (ćelija u kojoj se
    /// kandidat pojavi u >15% frameova = statični objekt) proglasi cijeli njezin
    /// hod statičnim i akvizicija se blokira. Zato je kadar veći, a pomak
    /// dovoljno velik da loptica stvarno putuje.
    private func syntheticRally(
        frameCount: Int = 36,
        width: Int = 320,
        height: Int = 200
    ) -> [YCbCrImage] {
        let background = SyntheticFrame.gray(width: width, height: height)
        var frames = [YCbCrImage]()
        frames.reserveCapacity(frameCount)
        for index in 0..<frameCount {
            let x = 20 + Double(index) * 8
            let y = 30 + Double(index) * 3
            frames.append(SyntheticFrame.draw(
                discAt: Vector2(x: x, y: y),
                radius: 7,
                style: .orange,
                on: background
            ))
        }
        return frames
    }

    func testFindsMovingBallAndBuildsPath() throws {
        let analysis = try XCTUnwrap(RallyAnalyzer.analyze(
            frames: syntheticRally(),
            frameRate: 240,
            configuration: .init(frameStride: 1, backgroundSamples: 11, policy: .orangeBall)
        ))

        let measured = analysis.path.filter(\.isMeasured)
        XCTAssertGreaterThanOrEqual(measured.count, 20, "putanja mora imati dovoljno mjerenja")
        XCTAssertGreaterThanOrEqual(analysis.arcs.count, 1)
        XCTAssertEqual(analysis.workingWidth, 320)
        XCTAssertEqual(analysis.frameCount, 36)

        // Putanja mora rasti slijeva nadesno i odozgo prema dolje.
        let first = try XCTUnwrap(measured.first)
        let last = try XCTUnwrap(measured.last)
        XCTAssertLessThan(first.x, last.x)
        XCTAssertLessThan(first.y, last.y)

        // Zadnje mjerenje je blizu kraja putanje (kadar je 320 px širok).
        XCTAssertEqual(last.x, (20.0 + 35 * 8) / 320.0, accuracy: 0.12)
    }

    func testFrameStrideHalvesTheWorkAndKeepsOriginalIndices() throws {
        let analysis = try XCTUnwrap(RallyAnalyzer.analyze(
            frames: syntheticRally(),
            frameRate: 240,
            configuration: .init(frameStride: 2, backgroundSamples: 11, policy: .orangeBall)
        ))

        XCTAssertLessThanOrEqual(analysis.analysedFrames, 19)
        XCTAssertGreaterThan(analysis.analysedFrames, 13)
        // Indeksi u putanji su u originalnoj numeraciji (parni).
        XCTAssertTrue(analysis.path.allSatisfy { $0.frameIndex % 2 == 0 })
    }

    func testEmptySceneGivesNoPath() throws {
        let frames = (0..<20).map { _ in SyntheticFrame.gray(width: 80, height: 60) }
        let analysis = RallyAnalyzer.analyze(
            frames: frames,
            frameRate: 240,
            configuration: .init(frameStride: 1, backgroundSamples: 11)
        )
        XCTAssertTrue(analysis?.path.isEmpty ?? true, "bez loptice nema putanje")
    }

    func testTooFewFramesIsRejected() {
        XCTAssertNil(RallyAnalyzer.analyze(frames: [], frameRate: 240))
        XCTAssertNil(RallyAnalyzer.analyze(frames: [SyntheticFrame.gray(width: 20, height: 20)], frameRate: 240))
    }

    func testSummaryIsReadable() throws {
        let analysis = try XCTUnwrap(RallyAnalyzer.analyze(
            frames: syntheticRally(),
            frameRate: 240,
            configuration: .init(frameStride: 1, backgroundSamples: 11, policy: .orangeBall)
        ))
        XCTAssertTrue(analysis.summary.contains("lukova"))
        XCTAssertTrue(analysis.summary.contains("mjerenja"))
    }
}
