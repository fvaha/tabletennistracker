import XCTest
@testable import RallyCore

final class LumaRingBufferTests: XCTestCase {

    private func frame(_ index: Int, width: Int = 2, height: Int = 2) -> LumaFrame {
        LumaFrame(
            index: index,
            timestamp: Double(index) / 240,
            width: width,
            height: height,
            pixels: [UInt8](repeating: UInt8(index % 256), count: width * height)
        )
    }

    func testKeepsOnlyLastN() throws {
        let buffer = LumaRingBuffer(capacity: 5)
        for i in 0..<10 {
            try buffer.append(frame(i))
        }
        XCTAssertEqual(buffer.count, 5)
        XCTAssertEqual(buffer.latest(3).map(\.index), [7, 8, 9])
    }

    func testSnapshotIsChronological() throws {
        let buffer = LumaRingBuffer(capacity: 4)
        for i in 0..<7 {
            try buffer.append(frame(i))
        }
        XCTAssertEqual(buffer.snapshot().map(\.index), [3, 4, 5, 6])
    }

    func testOverwritesOldest() throws {
        let buffer = LumaRingBuffer(capacity: 3)
        for i in 0..<3 {
            try buffer.append(frame(i))
        }
        XCTAssertEqual(buffer.snapshot().map(\.index), [0, 1, 2])
        try buffer.append(frame(3))
        XCTAssertEqual(buffer.snapshot().map(\.index), [1, 2, 3])
    }

    func testLatestClampsToAvailable() throws {
        let buffer = LumaRingBuffer(capacity: 10)
        for i in 0..<3 {
            try buffer.append(frame(i))
        }
        XCTAssertEqual(buffer.latest(100).map(\.index), [0, 1, 2])
        XCTAssertTrue(buffer.latest(0).isEmpty)
        XCTAssertTrue(buffer.latest(-1).isEmpty)
    }

    func testRejectsFrameWithWrongPixelCount() {
        let buffer = LumaRingBuffer(capacity: 2)
        let broken = LumaFrame(index: 0, timestamp: 0, width: 2, height: 2, pixels: [1, 2, 3])
        XCTAssertThrowsError(try buffer.append(broken)) { error in
            XCTAssertEqual(error as? RingBufferError, .pixelCountMismatch(expected: 4, got: 3))
        }
    }

    func testRemoveAllEmptiesBuffer() throws {
        let buffer = LumaRingBuffer(capacity: 3)
        for i in 0..<3 {
            try buffer.append(frame(i))
        }
        buffer.removeAll()
        XCTAssertEqual(buffer.count, 0)
        XCTAssertTrue(buffer.snapshot().isEmpty)
    }

    func testLumaLookupBoundsAreSafe() throws {
        let buffer = LumaRingBuffer(capacity: 1)
        let f = LumaFrame(index: 0, timestamp: 0, width: 2, height: 2, pixels: [10, 20, 30, 40])
        try buffer.append(f)
        XCTAssertEqual(frame0Luma(buffer, x: 1, y: 1), 40)
        XCTAssertNil(buffer.snapshot()[0].luma(x: -1, y: 0))
        XCTAssertNil(buffer.snapshot()[0].luma(x: 0, y: 2))
    }

    private func frame0Luma(_ buffer: LumaRingBuffer, x: Int, y: Int) -> UInt8? {
        buffer.snapshot()[0].luma(x: x, y: y)
    }

    func testCapacityFitsThreeSecondWindow() {
        let capacity = LumaRingBuffer.requiredCapacity(frameRate: 240, seconds: 3)
        XCTAssertEqual(capacity, 720)
        let bytes = LumaRingBuffer.memoryFootprint(width: 512, height: 512, capacity: capacity)
        XCTAssertEqual(bytes, 720 * 512 * 512)
        // Mora ostati ispod 200 MB da ring buffer bude prihvatljiv.
        XCTAssertLessThan(bytes, 200 * 1024 * 1024)
    }
}
