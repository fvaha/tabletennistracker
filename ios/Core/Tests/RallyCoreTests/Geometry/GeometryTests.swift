import XCTest
@testable import RallyCore

final class CameraPoseTests: XCTestCase {

    private func makeCamera(focal: Double = 1280, width: Int = 1920, height: Int = 1080) -> PinholeCamera {
        let intrinsics = CameraIntrinsics.centered(focalLength: focal, width: width, height: height)
        let pose = CameraPose.looking(
            from: Vector3(x: 0, y: -2.6, z: 1.21),
            at: Vector3(x: 0, y: 0, z: 0.81)
        )
        return PinholeCamera(intrinsics: intrinsics, pose: pose)
    }

    func testBasisIsOrthonormal() {
        let pose = CameraPose.sideViewDefault()
        let basis = pose.basis
        XCTAssertEqual(basis.right.length, 1, accuracy: 1e-12)
        XCTAssertEqual(basis.down.length, 1, accuracy: 1e-12)
        XCTAssertEqual(basis.forward.length, 1, accuracy: 1e-12)
        XCTAssertEqual(basis.right.dot(basis.down), 0, accuracy: 1e-12)
        XCTAssertEqual(basis.right.dot(basis.forward), 0, accuracy: 1e-12)
        XCTAssertEqual(basis.down.dot(basis.forward), 0, accuracy: 1e-12)
    }

    func testRotationMatrixIsProperRotation() {
        let pose = CameraPose.sideViewDefault()
        XCTAssertEqual(pose.rotation().determinant, 1, accuracy: 1e-12)
        let product = pose.rotation() * pose.rotation().transposed()
        for index in 0..<9 {
            XCTAssertEqual(product.values[index], Matrix3.identity.values[index], accuracy: 1e-12)
        }
    }

    func testLookAtTargetProjectsToPrincipalPoint() {
        let camera = makeCamera()
        let target = Vector3(x: 0, y: 0, z: 0.81)
        guard let projected = camera.project(target) else { return XCTFail("projekcija je nil") }
        XCTAssertEqual(projected.x, camera.intrinsics.cx, accuracy: 1e-6)
        XCTAssertEqual(projected.y, camera.intrinsics.cy, accuracy: 1e-6)
    }

    func testWorldCameraRoundTrip() {
        let pose = CameraPose.sideViewDefault()
        let point = Vector3(x: 0.7, y: 0.3, z: 1.4)
        let roundTrip = pose.cameraToWorld(pose.worldToCamera(point))
        XCTAssertEqual(roundTrip.x, point.x, accuracy: 1e-12)
        XCTAssertEqual(roundTrip.y, point.y, accuracy: 1e-12)
        XCTAssertEqual(roundTrip.z, point.z, accuracy: 1e-12)
    }

    func testPointBehindCameraIsNotProjected() {
        let camera = makeCamera()
        // Točka iza kamere (kamera je na y = −2.6 i gleda prema +Y).
        XCTAssertNil(camera.project(Vector3(x: 0, y: -5, z: 1.2)))
    }

    func testRollTiltsTheBasis() {
        let straight = CameraPose.sideViewDefault()
        var rolled = straight
        rolled.roll = 0.3
        let a = straight.basis.right
        let b = rolled.basis.right
        XCTAssertGreaterThan(a.distance(to: b), 0.1)
        XCTAssertEqual(rolled.rotation().determinant, 1, accuracy: 1e-12)
    }

    func testPixelsPerMeterDecreasesWithDepth() {
        let camera = makeCamera()
        XCTAssertGreaterThan(camera.pixelsPerMeter(atDepth: 2), camera.pixelsPerMeter(atDepth: 4))
        XCTAssertEqual(camera.pixelsPerMeter(atDepth: 2), 640, accuracy: 1e-9)
    }

    func testParameterRoundTrip() {
        let pose = CameraPose(position: Vector3(x: 0.3, y: -1.2, z: 1.5), azimuth: 1.0, elevation: -0.4, roll: 0.05)
        let restored = CameraPose(parameters: pose.parameters)
        XCTAssertEqual(restored, pose)
    }

    func testScaledIntrinsicsKeepPrincipalPointRelative() {
        let intrinsics = CameraIntrinsics.centered(focalLength: 1280, width: 1920, height: 1080)
        let half = intrinsics.scaled(toWidth: 960, height: 540)
        XCTAssertEqual(half.fx, 640, accuracy: 1e-9)
        XCTAssertEqual(half.cx, 480, accuracy: 1e-9)
        XCTAssertEqual(half.cy, 270, accuracy: 1e-9)
    }

    func testFocalLengthFromFieldOfView() throws {
        // FOV 2·atan(960/1280) = 73.7° treba vratiti f = 1280.
        let fov = 2 * atan(960.0 / 1280.0) * 180 / .pi
        let intrinsics = try XCTUnwrap(CameraIntrinsics.fromHorizontalFOV(fov, width: 1920, height: 1080))
        XCTAssertEqual(intrinsics.fx, 1280, accuracy: 1e-6)
    }
}

final class HomographyTests: XCTestCase {

    func testMapsFourCornersExactly() throws {
        let source = [
            Vector2(x: 0, y: 0),
            Vector2(x: 1, y: 0),
            Vector2(x: 1, y: 1),
            Vector2(x: 0, y: 1)
        ]
        let destination = [
            Vector2(x: 100, y: 200),
            Vector2(x: 400, y: 180),
            Vector2(x: 380, y: 500),
            Vector2(x: 120, y: 480)
        ]
        let homography = try XCTUnwrap(Homography.fromFourPoints(source: source, destination: destination))
        for index in 0..<4 {
            let mapped = try XCTUnwrap(homography.apply(to: source[index]))
            XCTAssertEqual(mapped.x, destination[index].x, accuracy: 1e-9)
            XCTAssertEqual(mapped.y, destination[index].y, accuracy: 1e-9)
        }
    }

    func testInverseReturnsOriginalPoint() throws {
        let source = [
            Vector2(x: -1.37, y: -0.7625),
            Vector2(x: 1.37, y: -0.7625),
            Vector2(x: 1.37, y: 0.7625),
            Vector2(x: -1.37, y: 0.7625)
        ]
        let destination = [
            Vector2(x: 560, y: 720),
            Vector2(x: 1420, y: 700),
            Vector2(x: 1300, y: 330),
            Vector2(x: 640, y: 350)
        ]
        let homography = try XCTUnwrap(Homography.fromFourPoints(source: source, destination: destination))
        let inverse = try XCTUnwrap(homography.inverted())

        let tablePoint = Vector2(x: 0.4, y: -0.2)
        let imagePoint = try XCTUnwrap(homography.apply(to: tablePoint))
        let back = try XCTUnwrap(inverse.apply(to: imagePoint))
        XCTAssertEqual(back.x, tablePoint.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, tablePoint.y, accuracy: 1e-9)
    }

    func testRejectsWrongPointCount() {
        XCTAssertNil(Homography.fromFourPoints(source: [Vector2.zero, Vector2.zero], destination: [Vector2.zero, Vector2.zero]))
    }

    func testDegeneratePointsReturnNil() {
        // Sve točke kolinearne → sustav je singularan.
        let source = [Vector2(x: 0, y: 0), Vector2(x: 1, y: 1), Vector2(x: 2, y: 2), Vector2(x: 3, y: 3)]
        let destination = [Vector2(x: 0, y: 0), Vector2(x: 1, y: 1), Vector2(x: 2, y: 2), Vector2(x: 3, y: 3)]
        XCTAssertNil(Homography.fromFourPoints(source: source, destination: destination))
    }

    func testPixelsPerMeterIsReasonable() throws {
        // Mjerilo 500 px/m po objema osima.
        let source = [Vector2(x: 0, y: 0), Vector2(x: 2, y: 0), Vector2(x: 2, y: 1), Vector2(x: 0, y: 1)]
        let destination = [Vector2(x: 0, y: 0), Vector2(x: 1000, y: 0), Vector2(x: 1000, y: 500), Vector2(x: 0, y: 500)]
        let homography = try XCTUnwrap(Homography.fromFourPoints(source: source, destination: destination))
        let scale = try XCTUnwrap(homography.pixelsPerMeter(at: Vector2(x: 0.5, y: 0.5)))
        XCTAssertEqual(scale, 500, accuracy: 1e-6)
    }
}
