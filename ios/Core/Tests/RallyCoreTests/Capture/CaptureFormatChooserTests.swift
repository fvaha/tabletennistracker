import XCTest
@testable import RallyCore

final class CaptureFormatChooserTests: XCTestCase {

    private func format(_ w: Int, _ h: Int, _ fps: Double) -> VideoFormat {
        VideoFormat(width: w, height: h, maxFrameRate: fps)
    }

    func testPicks1080p240() throws {
        let formats = [
            format(640, 480, 30),
            format(1920, 1080, 30),
            format(1920, 1080, 240),
            format(3840, 2160, 60)
        ]
        let choice = try CaptureFormatChooser.choose(from: formats)
        XCTAssertEqual(choice.index, 2)
        XCTAssertEqual(choice.format, format(1920, 1080, 240))
        XCTAssertEqual(choice.tier, .full240)
        XCTAssertEqual(choice.tier.frameRate, 240)
        XCTAssertFalse(choice.tier.isDegraded)
    }

    func testRejects720p240When1080p240Exists() throws {
        let formats = [
            format(1280, 720, 240),
            format(1920, 1080, 240)
        ]
        let choice = try CaptureFormatChooser.choose(from: formats)
        XCTAssertEqual(choice.format.width, 1920)
        XCTAssertEqual(choice.format.height, 1080)
        XCTAssertEqual(choice.index, 1)
    }

    func testPrefersLowestSufficientFrameRate() throws {
        let formats = [
            format(1920, 1080, 480),
            format(1920, 1080, 240),
            format(1920, 1080, 120)
        ]
        let choice = try CaptureFormatChooser.choose(from: formats)
        XCTAssertEqual(choice.format.maxFrameRate, 240)
        XCTAssertEqual(choice.index, 1)
    }

    func testFallsBackTo120WhenNo240Available() throws {
        let formats = [
            format(1280, 720, 240),
            format(1920, 1080, 120)
        ]
        let choice = try CaptureFormatChooser.choose(from: formats)
        XCTAssertEqual(choice.index, 1)
        XCTAssertEqual(choice.tier, .reduced120)
        XCTAssertTrue(choice.tier.isDegraded)
    }

    func testErrorsWhenOnlyLowFrameRatesAvailable() {
        let formats = [
            format(1920, 1080, 60),
            format(3840, 2160, 30)
        ]
        XCTAssertThrowsError(try CaptureFormatChooser.choose(from: formats)) { error in
            guard case CaptureFormatError.noHighSpeedFormat(let available) = error else {
                return XCTFail("očekivana greška noHighSpeedFormat, dobiveno \(error)")
            }
            XCTAssertEqual(available, ["1920x1080@60", "3840x2160@30"])
        }
    }

    func testAcceptsPortraitSensorOrientation() throws {
        let formats = [format(1080, 1920, 240)]
        let choice = try CaptureFormatChooser.choose(from: formats)
        XCTAssertEqual(choice.index, 0)
        XCTAssertEqual(choice.tier, .full240)
    }

    func testPreferredSizeIsOrientationInsensitive() {
        XCTAssertTrue(CaptureFormatChooser.isPreferredSize(format(1920, 1080, 240)))
        XCTAssertTrue(CaptureFormatChooser.isPreferredSize(format(1080, 1920, 240)))
        XCTAssertFalse(CaptureFormatChooser.isPreferredSize(format(1280, 720, 240)))
        XCTAssertFalse(CaptureFormatChooser.isPreferredSize(format(3840, 2160, 60)))
    }

    func testFormatLabel() {
        XCTAssertEqual(format(1920, 1080, 239.76).label, "1920x1080@240")
    }
}
