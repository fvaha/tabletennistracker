import Foundation

/// Mjerenje loptice na jednoj snimci, u obliku potrebnom za metriku:
/// vrijeme, centar u pikselima i prividni radijus.
///
/// Radijus je nositelj dubine: Z = f · R / r. Zato detekcija MORA vratiti
/// radijus, a ne samo centar — bez njega nema brzine u m/s.
public struct ScaledObservation: Equatable, Sendable {

    /// Redni broj framea u sesiji.
    public let frameIndex: Int

    /// Vrijeme u sekundama od početka sesije.
    public let time: Double

    /// Centar loptice u pikselima radne rezolucije.
    public let pixel: Vector2

    /// Prividni radijus loptice u pikselima radne rezolucije.
    public let radiusPixels: Double

    public init(frameIndex: Int, time: Double, pixel: Vector2, radiusPixels: Double) {
        self.frameIndex = frameIndex
        self.time = time
        self.pixel = pixel
        self.radiusPixels = radiusPixels
    }
}

public struct SpeedEstimate: Equatable, Sendable {

    /// Brzina u m/s.
    public let metersPerSecond: Double

    /// Ista brzina u km/h — ono što korisnik želi vidjeti.
    public var kilometersPerHour: Double { metersPerSecond * 3.6 }

    /// Vrijeme na koje se brzina odnosi.
    public let atTime: Double

    /// Rezidual balističkog fita u metrima — koliko vjerujemo ovom broju.
    public let rms: Double

    public let sampleCount: Int

    /// Udio mjerenja čiji radijus odstupa više od 50% od medijana. Visoka
    /// vrijednost znači djelomično zaklonjenu lopticu ili spojena mjerenja.
    public let radiusOutlierFraction: Double

    /// Gruba ocjena pouzdanosti 0–1.
    public var confidence: Double {
        guard sampleCount >= 5 else { return 0 }
        let sampleFactor = min(1, Double(sampleCount) / 12)
        let fitFactor = max(0, 1 - rms / 0.05)        // 5 cm reziduala = nula povjerenja
        let outlierFactor = max(0, 1 - radiusOutlierFraction * 2)
        return min(1, sampleFactor * fitFactor * outlierFactor)
    }
}

public enum SpeedEstimatorError: Error, Equatable {
    case tooFewObservations(needed: Int, got: Int)
    case degenerateRadii
    case fitFailed
}

/// Pretvara piksele u metre i mjeri brzinu.
///
/// Lanac: piksel + radijus → 3D točka u koordinatama kamere → svjetske
/// koordinate stola → balistički fit → brzina u traženom trenutku.
///
/// Iskreno o točnosti: dubina dolazi iz prividnog radijusa loptice, pa greška
/// radijusa od ±1 px daje ±10% u dubini, a time i u brzini. Zato se radijus
/// nikad ne koristi sirovo — fitamo ga kroz luk (`smoothedRadii`), i mjerimo
/// koliko mjerenja odskaču (`radiusOutlierFraction`).
public enum SpeedEstimator {

    /// Dubina loptice iz prividnog radijusa: Z = f · R / r.
    public static func depth(
        radiusPixels: Double,
        focalPixels: Double,
        ballRadius: Double = BallSpec.radius
    ) -> Double? {
        guard radiusPixels > 0.2, focalPixels > 0 else { return nil }
        return focalPixels * ballRadius / radiusPixels
    }

    /// Radijus koji odgovara zadanoj dubini — inverz gornje formule.
    public static func radiusPixels(
        atDepth depth: Double,
        focalPixels: Double,
        ballRadius: Double = BallSpec.radius
    ) -> Double? {
        guard depth > 1e-6, focalPixels > 0 else { return nil }
        return focalPixels * ballRadius / depth
    }

    /// 3D točka loptice u koordinatama kamere iz piksela i prividnog radijusa.
    public static func cameraPoint(
        pixel: Vector2,
        radiusPixels: Double,
        intrinsics: CameraIntrinsics,
        ballRadius: Double = BallSpec.radius
    ) -> Vector3? {
        guard let z = depth(radiusPixels: radiusPixels, focalPixels: intrinsics.fx, ballRadius: ballRadius) else {
            return nil
        }
        return Vector3(
            x: (pixel.x - intrinsics.cx) * z / intrinsics.fx,
            y: (pixel.y - intrinsics.cy) * z / intrinsics.fy,
            z: z
        )
    }

    /// Glatki radijus kroz luk: polinom kroz (t, r) umjesto sirovih mjerenja.
    /// Sirovi radijus šumi ±1 px i time izravno ubija dubinu.
    public static func smoothedRadii(_ observations: [ScaledObservation], degree: Int = 2) -> [Double] {
        guard observations.count >= degree + 1 else {
            return observations.map(\.radiusPixels)
        }
        var design = [[Double]]()
        for observation in observations {
            var row = [Double]()
            for power in 0...degree {
                row.append(pow(observation.time, Double(power)))
            }
            design.append(row)
        }
        let rhs = observations.map(\.radiusPixels)
        guard let coefficients = try? LinearSolver.solveLeastSquares(design, rhs) else {
            return observations.map(\.radiusPixels)
        }
        return observations.map { observation in
            var value = 0.0
            for (power, coefficient) in coefficients.enumerated() {
                value += coefficient * pow(observation.time, Double(power))
            }
            return value
        }
    }

    /// Puni lanac: procjena brzine u zadanom trenutku iz niza mjerenja.
    public static func estimateSpeed(
        observations: [ScaledObservation],
        camera: PinholeCamera,
        at time: Double,
        minimumSamples: Int = 5,
        gravity: Vector3 = BallisticFitter.standardGravity
    ) throws -> SpeedEstimate {
        guard observations.count >= minimumSamples else {
            throw SpeedEstimatorError.tooFewObservations(needed: minimumSamples, got: observations.count)
        }

        let radii = smoothedRadii(observations)
        let usable = radii.filter { $0 > 1 }
        guard usable.count >= minimumSamples else {
            throw SpeedEstimatorError.degenerateRadii
        }

        let sorted = usable.sorted()
        let medianRadius = sorted[sorted.count / 2]
        let outliers = usable.filter { abs($0 - medianRadius) / medianRadius > 0.5 }.count
        let outlierFraction = Double(outliers) / Double(usable.count)

        let worldSamples = worldSamples(scaled: observations, camera: camera)
        guard worldSamples.count >= minimumSamples else {
            throw SpeedEstimatorError.degenerateRadii
        }

        let arc: BallisticArc
        do {
            arc = try BallisticFitter.fit(samples: worldSamples, gravity: gravity)
        } catch {
            throw SpeedEstimatorError.fitFailed
        }

        return SpeedEstimate(
            metersPerSecond: arc.speed(at: time),
            atTime: time,
            rms: arc.rms,
            sampleCount: worldSamples.count,
            radiusOutlierFraction: outlierFraction
        )
    }

    /// Pretvori praćena mjerenja u metričke 3D točke u koordinatama stola.
    ///
    /// Radijus se prije pretvorbe zaglađuje kroz luk — sirovi radijus šumi
    /// ±1 px, a to je ±10% dubine, pa bi i brzina imala istu grešku.
    public static func worldSamples(
        observations: [TrackedObservation],
        camera: PinholeCamera,
        frameRate: Double
    ) -> [(t: Double, position: Vector3)] {
        let scaled = observations.map { observation in
            ScaledObservation(
                frameIndex: observation.frameIndex,
                time: Double(observation.frameIndex) / frameRate,
                pixel: observation.pixel,
                radiusPixels: observation.radiusPixels
            )
        }
        return worldSamples(scaled: scaled, camera: camera)
    }

    /// Isto, iz već pripremljenih mjerenja.
    public static func worldSamples(
        scaled observations: [ScaledObservation],
        camera: PinholeCamera
    ) -> [(t: Double, position: Vector3)] {
        guard !observations.isEmpty else { return [] }
        let radii = smoothedRadii(observations)
        var output = [(t: Double, position: Vector3)]()
        output.reserveCapacity(observations.count)
        for (index, observation) in observations.enumerated() {
            let radius = radii[index]
            guard radius > 1 else { continue }
            guard let cameraSpace = cameraPoint(
                pixel: observation.pixel,
                radiusPixels: radius,
                intrinsics: camera.intrinsics
            ) else { continue }
            output.append((observation.time, camera.pose.cameraToWorld(cameraSpace)))
        }
        return output
    }

    /// Brzina u trenutku kontakta reketom: ekstrapolacija fita na vrijeme udara.
    public static func estimateSpeedAtContact(
        observations: [ScaledObservation],
        camera: PinholeCamera,
        contactTime: Double,
        minimumSamples: Int = 5
    ) throws -> SpeedEstimate {
        try estimateSpeed(
            observations: observations,
            camera: camera,
            at: contactTime,
            minimumSamples: minimumSamples
        )
    }
}
