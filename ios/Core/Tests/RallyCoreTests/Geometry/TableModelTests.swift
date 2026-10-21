import XCTest
@testable import RallyCore

final class TableModelTests: XCTestCase {

    func testTableModelMatchesIttfSpec() {
        XCTAssertEqual(TableModel.length, 2.74)
        XCTAssertEqual(TableModel.width, 1.525)
        XCTAssertEqual(TableModel.surfaceHeight, 0.76)
        XCTAssertEqual(TableModel.netHeight, 0.1525)
        XCTAssertEqual(TableModel.netOverhang, 0.1525)
    }

    func testHalfDimensions() {
        XCTAssertEqual(TableModel.halfLength, 1.37, accuracy: 1e-12)
        XCTAssertEqual(TableModel.halfWidth, 0.7625, accuracy: 1e-12)
    }

    func testNetSpansTablePlusOverhang() {
        XCTAssertEqual(TableModel.netTotalWidth, 1.525 + 0.305, accuracy: 1e-12)
    }

    func testSurfaceContainsCentreAndEdges() {
        XCTAssertTrue(TableModel.containsOnSurface(x: 0, y: 0))
        XCTAssertTrue(TableModel.containsOnSurface(x: 1.37, y: 0.7625))
        XCTAssertTrue(TableModel.containsOnSurface(x: -1.37, y: -0.7625))
    }

    func testSurfaceRejectsPointsOutsidePlate() {
        XCTAssertFalse(TableModel.containsOnSurface(x: 1.371, y: 0))
        XCTAssertFalse(TableModel.containsOnSurface(x: 0, y: 0.763))
        XCTAssertFalse(TableModel.containsOnSurface(x: 2.74, y: 0))
    }
}

final class BallSpecTests: XCTestCase {

    func testNominalGeometry() {
        XCTAssertEqual(BallSpec.diameter, 0.040, accuracy: 1e-12)
        XCTAssertEqual(BallSpec.radius, 0.020, accuracy: 1e-12)
        XCTAssertEqual(BallSpec.mass, 0.0027, accuracy: 1e-12)
    }

    func testRadiusToleranceBounds() {
        XCTAssertEqual(BallSpec.radiusMin, 0.01975, accuracy: 1e-12)
        XCTAssertEqual(BallSpec.radiusMax, 0.02025, accuracy: 1e-12)
    }

    func testRadiusValidation() {
        XCTAssertTrue(BallSpec.isValidRadius(0.020))
        XCTAssertTrue(BallSpec.isValidRadius(0.01975))
        XCTAssertTrue(BallSpec.isValidRadius(0.02025))
        XCTAssertFalse(BallSpec.isValidRadius(0.0197))
        XCTAssertFalse(BallSpec.isValidRadius(0.0203))
    }
}
