import XCTest
@testable import RallyCore

final class CameraPoseFitterTests: XCTestCase {

    /// Deterministički "šum" — testovi ne smiju biti flaky.
    private struct SeededNoise {
        private var state: UInt64
        init(seed: UInt64 = 42) { state = seed }
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let value = Double((state >> 33) % 10000) / 10000.0
            return value * 2 - 1
        }
    }

    private func groundTruthCamera() -> PinholeCamera {
        PinholeCamera(
            intrinsics: CameraIntrinsics.centered(focalLength: 1280, width: 1920, height: 1080),
            pose: CameraPose.looking(
                from: Vector3(x: 0, y: -2.6, z: 1.21),
                at: Vector3(x: 0, y: 0, z: 0.81)
            )
        )
    }

    private func syntheticCorrespondences(
        camera: PinholeCamera,
        noiseAmplitude: Double = 0
    ) -> [(feature: TableFeature, image: Vector2)] {
        var noise = SeededNoise()
        return TableGeometry.calibrationFeatures().compactMap { feature in
            guard let projected = camera.project(feature.world) else { return nil }
            let jitter = Vector2(
                x: noiseAmplitude * noise.next(),
                y: noiseAmplitude * noise.next()
            )
            return (feature, projected + jitter)
        }
    }

    func testRecoversPoseAndFocalLengthFromScratch() throws {
        let truth = groundTruthCamera()
        let correspondences = syntheticCorrespondences(camera: truth)
        XCTAssertEqual(correspondences.count, 6)

        let result = try XCTUnwrap(
            CameraPoseFitter.fit(
                correspondences: correspondences,
                intrinsics: nil,
                initialPose: CameraPose.sideViewDefault()
            )
        )

        XCTAssertLessThan(result.rmsPixels, 1.0, "rms reprojekcije prevelik: \(result.rmsPixels)")
        XCTAssertEqual(result.camera.pose.position.x, truth.pose.position.x, accuracy: 0.05)
        XCTAssertEqual(result.camera.pose.position.y, truth.pose.position.y, accuracy: 0.05)
        XCTAssertEqual(result.camera.pose.position.z, truth.pose.position.z, accuracy: 0.05)
        XCTAssertEqual(result.camera.pose.azimuth, truth.pose.azimuth, accuracy: 0.02)
        XCTAssertEqual(result.camera.pose.elevation, truth.pose.elevation, accuracy: 0.02)
        XCTAssertLessThan(result.camera.intrinsics.relativeFocalDifference(from: truth.intrinsics), 0.05)
    }

    func testKnownIntrinsicsGiveSubPixelFit() throws {
        let truth = groundTruthCamera()
        let correspondences = syntheticCorrespondences(camera: truth)

        let result = try XCTUnwrap(
            CameraPoseFitter.fit(
                correspondences: correspondences,
                intrinsics: truth.intrinsics,
                initialPose: CameraPose.sideViewDefault(),
                options: PoseFitOptions(fitFocalLength: false)
            )
        )

        XCTAssertLessThan(result.rmsPixels, 0.5)
        XCTAssertEqual(result.camera.intrinsics.fx, truth.intrinsics.fx, accuracy: 1e-6)
        XCTAssertEqual(result.camera.pose.position.y, truth.pose.position.y, accuracy: 0.02)
    }

    func testTolerstesOnePixelMarkingNoise() throws {
        let truth = groundTruthCamera()
        let correspondences = syntheticCorrespondences(camera: truth, noiseAmplitude: 1.0)

        let result = try XCTUnwrap(
            CameraPoseFitter.fit(
                correspondences: correspondences,
                intrinsics: truth.intrinsics,
                initialPose: CameraPose.sideViewDefault(),
                options: PoseFitOptions(fitFocalLength: false)
            )
        )

        XCTAssertLessThan(result.rmsPixels, 1.2, "rms ne smije rasti iznad greške označavanja")
        XCTAssertEqual(result.camera.pose.position.y, truth.pose.position.y, accuracy: 0.05)
        XCTAssertEqual(result.camera.pose.position.z, truth.pose.position.z, accuracy: 0.05)
    }

    func testReportsDiagnosticsPerFeature() throws {
        let truth = groundTruthCamera()
        let result = try XCTUnwrap(
            CameraPoseFitter.fit(
                correspondences: syntheticCorrespondences(camera: truth),
                intrinsics: truth.intrinsics,
                initialPose: CameraPose.sideViewDefault(),
                options: PoseFitOptions(fitFocalLength: false)
            )
        )
        XCTAssertEqual(result.diagnostics.count, 6)
        XCTAssertTrue(result.diagnostics.contains { $0.feature == TableFeature.Kind.netTopNear.rawValue })
        XCTAssertNotNil(result.worstFeature)
    }

    func testRejectsWithTooFewPoints() {
        let truth = groundTruthCamera()
        let few = Array(syntheticCorrespondences(camera: truth).prefix(2))
        XCTAssertNil(CameraPoseFitter.fit(correspondences: few, intrinsics: nil, initialPose: nil))
    }

    func testConvergesWithoutInitialPose() throws {
        let truth = groundTruthCamera()
        let result = try XCTUnwrap(
            CameraPoseFitter.fit(
                correspondences: syntheticCorrespondences(camera: truth),
                intrinsics: truth.intrinsics,
                initialPose: nil,
                options: PoseFitOptions(fitFocalLength: false)
            )
        )
        XCTAssertLessThan(result.rmsPixels, 5.0)
    }

    func testCalibrationFeaturesIncludeCornersAndNet() {
        let features = TableGeometry.calibrationFeatures()
        XCTAssertEqual(features.count, 6)
        XCTAssertEqual(TableGeometry.tapOrder.count, 6)
        XCTAssertTrue(features.contains { $0.kind == .netTopNear && abs($0.world.z - TableModel.netHeight) < 1e-12 })
    }
}
