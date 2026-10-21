import XCTest
@testable import RallyCore

final class BallisticFitterTests: XCTestCase {

    private struct SeededNoise {
        private var state: UInt64
        init(seed: UInt64 = 7) { state = seed }
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) % 10000) / 10000.0 * 2 - 1
        }
    }

    private let gravity = Vector3(x: 0, y: 0, z: -9.81)

    private func truePosition(_ t: Double, origin: Vector3, velocity: Vector3) -> Vector3 {
        origin + velocity * t + gravity * (0.5 * t * t)
    }

    func testRecoversExactParabola() throws {
        let origin = Vector3(x: -1.0, y: 0, z: 0.4)
        let velocity = Vector3(x: 8.0, y: 0.5, z: 2.0)
        var samples = [(t: Double, position: Vector3)]()
        for index in 0..<20 {
            let t = Double(index) / 240
            samples.append((t, truePosition(t, origin: origin, velocity: velocity)))
        }

        // Uzorci su dani oko t = 0, pa je referenca fita težište vremena.
        let arc = try BallisticFitter.fit(samples: samples)
        XCTAssertEqual(arc.sampleCount, 20)
        XCTAssertLessThan(arc.rms, 1e-9)

        for sample in samples {
            XCTAssertEqual(arc.position(at: sample.t).distance(to: sample.position), 0, accuracy: 1e-9)
        }
    }

    func testSpeedAtTimeMatchesAnalytic() throws {
        let origin = Vector3(x: 0, y: 0, z: 0.3)
        let velocity = Vector3(x: 6.0, y: 0, z: 1.5)
        var samples = [(t: Double, position: Vector3)]()
        for index in 0..<24 {
            let t = Double(index) / 240
            samples.append((t, truePosition(t, origin: origin, velocity: velocity)))
        }
        let arc = try BallisticFitter.fit(samples: samples)

        let t = 0.05
        let analytic = (velocity + gravity * t).length
        XCTAssertEqual(arc.speed(at: t), analytic, accuracy: 1e-9)
    }

    func testBounceTimeIsAccurateWithNoise() throws {
        // Loptica bačena s visine 0.5 m iznad ploče, pada i skače oko t = 0.32 s.
        let origin = Vector3(x: -0.5, y: 0.1, z: 0.5)
        let velocity = Vector3(x: 4.0, y: 0.2, z: 0.0)

        // Analitički trenutak skoka: z(t) = 0
        let a = 0.5 * gravity.z
        let b = velocity.z
        let c = origin.z
        let analyticBounce = (-b - (b * b - 4 * a * c).squareRoot()) / (2 * a)

        var noise = SeededNoise()
        var samples = [(t: Double, position: Vector3)]()
        for index in 0..<60 {
            let t = analyticBounce - 0.12 + Double(index) / 240
            guard t < analyticBounce - 0.005 else { break }
            let jitter = Vector3(
                x: 0.002 * noise.next(),
                y: 0.002 * noise.next(),
                z: 0.002 * noise.next()
            )
            samples.append((t, truePosition(t, origin: origin, velocity: velocity) + jitter))
        }

        let arc = try BallisticFitter.fit(samples: samples)
        let estimated = try XCTUnwrap(BallisticFitter.crossingTime(arc: arc, planeZ: 0))
        XCTAssertEqual(estimated, analyticBounce, accuracy: 0.002, "greška skoka mora biti < 2 ms")
    }

    func testBounceCrossingPrefersDescendingRoot() throws {
        // Loptica prolazi kroz ravninu visine mreže dva puta: uzlazno i silazno.
        // To je ista matematika kao skok na plohu, samo s pomaknutom ravninom.
        let origin = Vector3(x: 0, y: 0, z: 0.05)
        let velocity = Vector3(x: 5.0, y: 0, z: 3.0)
        var samples = [(t: Double, position: Vector3)]()
        for index in 0..<170 {
            let t = Double(index) / 240
            samples.append((t, truePosition(t, origin: origin, velocity: velocity)))
        }
        let arc = try BallisticFitter.fit(samples: samples)

        let descending = try XCTUnwrap(BallisticFitter.crossingTime(arc: arc, planeZ: TableModel.netHeight, descending: true))
        let ascending = try XCTUnwrap(BallisticFitter.crossingTime(arc: arc, planeZ: TableModel.netHeight, descending: false))
        XCTAssertGreaterThan(descending, ascending)
        XCTAssertLessThan(arc.velocity(at: descending).z, 0)
        XCTAssertGreaterThan(arc.velocity(at: ascending).z, 0)
        XCTAssertEqual(arc.position(at: descending).z, TableModel.netHeight, accuracy: 1e-6)
    }

    func testCrossingTimeXForNetPlane() throws {
        let origin = Vector3(x: -1.0, y: 0, z: 0.3)
        let velocity = Vector3(x: 5.0, y: 0, z: 1.0)
        var samples = [(t: Double, position: Vector3)]()
        for index in 0..<80 {
            let t = Double(index) / 240
            samples.append((t, truePosition(t, origin: origin, velocity: velocity)))
        }
        let arc = try BallisticFitter.fit(samples: samples)

        // Ravnina mreže je x = 0; presjek je na t ≈ 0.2 s.
        let crossing = try XCTUnwrap(BallisticFitter.crossingTimeX(arc: arc, planeX: 0))
        XCTAssertEqual(crossing, 0.2, accuracy: 0.01)
        let position = arc.position(at: crossing)
        XCTAssertEqual(position.x, 0, accuracy: 1e-6)
        // Visina u trenutku prelaska mreže mora biti iznad visine mreže.
        XCTAssertGreaterThan(position.z, TableModel.netHeight)
    }

    func testCrossingTimeXReturnsNilOutsideWindow() throws {
        let origin = Vector3(x: -1.0, y: 0, z: 0.3)
        let velocity = Vector3(x: 1.0, y: 0, z: 1.0)
        var samples = [(t: Double, position: Vector3)]()
        for index in 0..<24 {
            let t = Double(index) / 240
            samples.append((t, truePosition(t, origin: origin, velocity: velocity)))
        }
        let arc = try BallisticFitter.fit(samples: samples)
        // Ravnina x = 0 je tek na t = 1 s, daleko izvan uzoraka.
        XCTAssertNil(BallisticFitter.crossingTimeX(arc: arc, planeX: 0))
    }

    func testRejectsTooFewSamples() {
        let samples = [(t: 0.0, position: Vector3.zero), (t: 0.01, position: Vector3(x: 1, y: 0, z: 0))]
        XCTAssertThrowsError(try BallisticFitter.fit(samples: samples)) { error in
            XCTAssertEqual(error as? BallisticFitError, .tooFewSamples(needed: 4, got: 2))
        }
    }

    func testApexTimeIsWhereVerticalVelocityIsZero() throws {
        let origin = Vector3(x: 0, y: 0, z: 0.3)
        let velocity = Vector3(x: 4.0, y: 0, z: 2.0)
        var samples = [(t: Double, position: Vector3)]()
        for index in 0..<30 {
            let t = Double(index) / 240
            samples.append((t, truePosition(t, origin: origin, velocity: velocity)))
        }
        let arc = try BallisticFitter.fit(samples: samples)
        XCTAssertEqual(arc.velocity(at: arc.apexTime).z, 0, accuracy: 1e-9)
    }
}

final class SpeedEstimatorTests: XCTestCase {

    private struct SeededNoise {
        private var state: UInt64
        init(seed: UInt64 = 99) { state = seed }
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) % 10000) / 10000.0 * 2 - 1
        }
    }

    private let frameRate = 240.0

    private func camera() -> PinholeCamera {
        PinholeCamera(
            intrinsics: CameraIntrinsics.centered(focalLength: 1280, width: 1920, height: 1080),
            pose: CameraPose.looking(
                from: Vector3(x: 0, y: -2.6, z: 1.21),
                at: Vector3(x: 0, y: 0, z: 0.81)
            )
        )
    }

    /// Simuliraj mjerenja: projiciraj 3D točku i izračunaj prividni radijus.
    private func observe(
        _ world: Vector3,
        frameIndex: Int,
        time: Double,
        camera: PinholeCamera,
        radiusNoise: Double,
        noise: inout SeededNoise
    ) -> ScaledObservation? {
        let cameraSpace = camera.pose.worldToCamera(world)
        guard cameraSpace.z > 0.2 else { return nil }
        let pixel = Vector2(
            x: camera.intrinsics.fx * cameraSpace.x / cameraSpace.z + camera.intrinsics.cx,
            y: camera.intrinsics.fy * cameraSpace.y / cameraSpace.z + camera.intrinsics.cy
        )
        let radius = camera.intrinsics.fx * BallSpec.radius / cameraSpace.z
            + radiusNoise * noise.next()
        guard radius > 1 else { return nil }
        return ScaledObservation(frameIndex: frameIndex, time: time, pixel: pixel, radiusPixels: radius)
    }

    private func syntheticObservationSet(
        origin: Vector3,
        velocity: Vector3,
        count: Int,
        radiusNoise: Double,
        horizontalSpeedScale: Double = 1.0
    ) -> [ScaledObservation] {
        var noise = SeededNoise()
        let camera = camera()
        let gravity = Vector3(x: 0, y: 0, z: -9.81)
        var observations = [ScaledObservation]()
        for index in 0..<count {
            let t = Double(index) / frameRate
            let world = origin
                + Vector3(x: velocity.x * horizontalSpeedScale, y: velocity.y, z: velocity.z) * t
                + gravity * (0.5 * t * t)
            if let observation = observe(world, frameIndex: index, time: t, camera: camera, radiusNoise: radiusNoise, noise: &noise) {
                observations.append(observation)
            }
        }
        return observations
    }

    func testDepthFromRadiusIsInverse() throws {
        let near = try XCTUnwrap(SpeedEstimator.depth(radiusPixels: 16, focalPixels: 1280))
        let far = try XCTUnwrap(SpeedEstimator.depth(radiusPixels: 8, focalPixels: 1280))
        XCTAssertEqual(near, 1.6, accuracy: 1e-9)
        XCTAssertEqual(far, 3.2, accuracy: 1e-9)
        XCTAssertEqual(far / near, 2, accuracy: 1e-9)
    }

    func testDepthRejectsDegenerateRadius() {
        XCTAssertNil(SpeedEstimator.depth(radiusPixels: 0, focalPixels: 1280))
        XCTAssertNil(SpeedEstimator.depth(radiusPixels: 16, focalPixels: 0))
    }

    func testRadiusAtDepthRoundTrips() throws {
        let radius = try XCTUnwrap(SpeedEstimator.radiusPixels(atDepth: 2.0, focalPixels: 1280))
        let depth = try XCTUnwrap(SpeedEstimator.depth(radiusPixels: radius, focalPixels: 1280))
        XCTAssertEqual(depth, 2.0, accuracy: 1e-9)
    }

    func testCameraPointPlacesBallOnPrincipalAxis() {
        let intrinsics = CameraIntrinsics.centered(focalLength: 1000, width: 1000, height: 1000)
        let point = SpeedEstimator.cameraPoint(
            pixel: Vector2(x: 500, y: 500),
            radiusPixels: 10,
            intrinsics: intrinsics
        )
        XCTAssertEqual(point?.x ?? .nan, 0, accuracy: 1e-9)
        XCTAssertEqual(point?.y ?? .nan, 0, accuracy: 1e-9)
        XCTAssertEqual(point?.z ?? .nan, 2.0, accuracy: 1e-9)
    }

    func testEstimatesSpeedWithinFivePercentWithoutNoise() throws {
        let origin = Vector3(x: -1.2, y: 0.0, z: 0.35)
        let velocity = Vector3(x: 5.0, y: 0.0, z: 1.0)
        let observations = syntheticObservationSet(origin: origin, velocity: velocity, count: 24, radiusNoise: 0)

        let estimate = try SpeedEstimator.estimateSpeed(
            observations: observations,
            camera: camera(),
            at: 0.0
        )
        let analytic = velocity.length
        XCTAssertEqual(estimate.metersPerSecond, analytic, accuracy: analytic * 0.05)
        XCTAssertGreaterThan(estimate.confidence, 0.5)
    }

    func testEstimatesSpeedWithinTenPercentWithHalfPixelRadiusNoise() throws {
        let origin = Vector3(x: -1.2, y: 0.0, z: 0.35)
        let velocity = Vector3(x: 5.0, y: 0.0, z: 1.0)
        let observations = syntheticObservationSet(origin: origin, velocity: velocity, count: 30, radiusNoise: 0.5)

        let estimate = try SpeedEstimator.estimateSpeed(
            observations: observations,
            camera: camera(),
            at: 0.0
        )
        let analytic = velocity.length
        XCTAssertEqual(estimate.metersPerSecond, analytic, accuracy: analytic * 0.10)
    }

    func testFastBallIsStillMeasurableButLessAccurate() throws {
        // 25 m/s: loptica prijeđe 10 cm između frameova — dokumentirana granica.
        let origin = Vector3(x: -1.2, y: 0.0, z: 0.4)
        let velocity = Vector3(x: 24.5, y: 0.0, z: 5.0)
        let observations = syntheticObservationSet(origin: origin, velocity: velocity, count: 12, radiusNoise: 0.5)

        let estimate = try SpeedEstimator.estimateSpeed(
            observations: observations,
            camera: camera(),
            at: 0.0
        )
        XCTAssertEqual(estimate.metersPerSecond, velocity.length, accuracy: velocity.length * 0.15)
    }

    func testTooFewObservationsThrows() {
        let observations = syntheticObservationSet(
            origin: Vector3(x: -1.0, y: 0, z: 0.4),
            velocity: Vector3(x: 4, y: 0, z: 1),
            count: 3,
            radiusNoise: 0
        )
        XCTAssertThrowsError(
            try SpeedEstimator.estimateSpeed(observations: observations, camera: camera(), at: 0)
        ) { error in
            guard case SpeedEstimatorError.tooFewObservations = error else {
                return XCTFail("očekivana greška tooFewObservations, dobiveno \(error)")
            }
        }
    }

    func testSmoothedRadiiReducesNoise() {
        var noise = SeededNoise()
        var observations = [ScaledObservation]()
        for index in 0..<30 {
            let t = Double(index) / frameRate
            let trueRadius = 12.0
            observations.append(ScaledObservation(
                frameIndex: index,
                time: t,
                pixel: Vector2(x: 500, y: 300),
                radiusPixels: trueRadius + 1.0 * noise.next()
            ))
        }
        let smoothed = SpeedEstimator.smoothedRadii(observations)
        let rawError = observations.map { abs($0.radiusPixels - 12) }.reduce(0, +) / 30
        let smoothError = smoothed.map { abs($0 - 12) }.reduce(0, +) / 30
        XCTAssertLessThan(smoothError, rawError * 0.5, "zaglađivanje mora prepoloviti grešku radijusa")
    }

    func testZeroRadiusObservationsAreIgnoredNotCrashed() throws {
        var observations = syntheticObservationSet(
            origin: Vector3(x: -1.0, y: 0, z: 0.4),
            velocity: Vector3(x: 4, y: 0, z: 1),
            count: 20,
            radiusNoise: 0
        )
        // Ubaci nemoguća mjerenja.
        observations.insert(ScaledObservation(frameIndex: 999, time: 0.001, pixel: Vector2(x: 0, y: 0), radiusPixels: 0), at: 0)
        observations.append(ScaledObservation(frameIndex: 1000, time: 0.08, pixel: Vector2(x: 0, y: 0), radiusPixels: 0.1))

        let estimate = try SpeedEstimator.estimateSpeed(observations: observations, camera: camera(), at: 0)
        XCTAssertGreaterThan(estimate.metersPerSecond, 1)
    }
}
