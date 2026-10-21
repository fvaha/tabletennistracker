import Foundation

/// Udarac reketom: promjena smjera leta koja se NE događa na plohi stola.
///
/// Razlikovanje udarca od skoka je ključno i radi se geometrijski:
///   - skok: prekid putanje na plohi (z ≈ 0)
///   - udarac: prekid putanje u zraku
/// Zato se oba detektiraju iz istih lukova — luk između dva događaja je
/// slobodan let, a prekid između lukova je ili skok ili udarac.
public enum StrokeDetector {

    public struct Configuration: Equatable, Sendable {
        /// Najmanja promjena vertikalne brzine (m/s) da prekid bude događaj.
        public var minimumVelocityChange: Double
        /// Najmanja visina iznad plohe da prekid bude udarac, ne skok.
        public var minimumHeightAboveTable: Double
        /// Najveća udaljenost od plohe na kojoj prekid još može biti skok.
        public var bounceHeightTolerance: Double

        public init(
            minimumVelocityChange: Double = 0.8,
            minimumHeightAboveTable: Double = 0.15,
            bounceHeightTolerance: Double = 0.04
        ) {
            self.minimumVelocityChange = minimumVelocityChange
            self.minimumHeightAboveTable = minimumHeightAboveTable
            self.bounceHeightTolerance = bounceHeightTolerance
        }
    }

    /// Detektiraj udarce iz parova uzastopnih lukova.
    ///
    /// - Parameter bounces: već detektirani skokovi; prekidi koji odgovaraju
    ///   skoku ne smiju se prijaviti i kao udarac.
    public static func detect(
        arcs: [RallyArc],
        bounces: [RallyEvent],
        camera: PinholeCamera,
        frameRate: Double,
        configuration: Configuration = Configuration()
    ) -> [RallyEvent] {
        guard arcs.count >= 2 else { return [] }

        var events = [RallyEvent]()

        for index in 0..<(arcs.count - 1) {
            guard let previous = fit(arcs[index], camera: camera, frameRate: frameRate),
                  let next = fit(arcs[index + 1], camera: camera, frameRate: frameRate)
            else { continue }

            // Vrijeme prekida: između kraja prvog i početka drugog luka.
            let breakTime = (previous.tRange.upperBound + next.tRange.lowerBound) / 2

            // Ako je u blizini već detektiran skok, ovo nije udarac.
            let isNearBounce = bounces.contains { abs($0.time - breakTime) < 0.02 }
            if isNearBounce { continue }

            let velocityBefore = previous.velocity(at: breakTime)
            let velocityAfter = next.velocity(at: breakTime)

            let verticalChange = abs(velocityAfter.z - velocityBefore.z)
            guard verticalChange >= configuration.minimumVelocityChange else { continue }

            let breakPosition = previous.position(at: breakTime)
            guard breakPosition.z >= configuration.minimumHeightAboveTable else { continue }

            let side = TableSide.of(breakPosition)
            let confidence = min(fitQuality(previous), fitQuality(next))

            events.append(RallyEvent(
                kind: .stroke(side: side),
                time: breakTime,
                frameIndex: Int((breakTime * frameRate).rounded()),
                confidence: confidence
            ))
        }

        return events.sorted { $0.time < $1.time }
    }

    private static func fit(_ arc: RallyArc, camera: PinholeCamera, frameRate: Double) -> BallisticArc? {
        let samples = SpeedEstimator.worldSamples(observations: arc.observations, camera: camera, frameRate: frameRate)
        guard samples.count >= 5 else { return nil }
        return try? BallisticFitter.fit(samples: samples)
    }

    private static func fitQuality(_ arc: BallisticArc) -> Double {
        if arc.rms <= 0.01 { return 1 }
        if arc.rms >= 0.10 { return 0.4 }
        return 1 - 0.6 * (arc.rms - 0.01) / 0.09
    }
}

/// Dodir mreže.
public enum NetHitDetector {

    public struct Configuration: Equatable, Sendable {
        /// Koliko iznad visine mreže loptica još "kači" mrežu (pletivo).
        public var heightTolerance: Double
        /// Najmanji gubitak brzine (m/s) koji potvrđuje dodir mreže.
        public var minimumSpeedLoss: Double

        public init(heightTolerance: Double = 0.02, minimumSpeedLoss: Double = 1.0) {
            self.heightTolerance = heightTolerance
            self.minimumSpeedLoss = minimumSpeedLoss
        }
    }

    /// Je li luk presjekao ravninu mreže ispod razine pletiva, ili je uz
    /// presjek izgubio brzinu (mreža "pojede" energiju).
    public static func detect(
        arc: RallyArc,
        camera: PinholeCamera,
        frameRate: Double,
        configuration: Configuration = Configuration()
    ) -> RallyEvent? {
        let samples = SpeedEstimator.worldSamples(observations: arc.observations, camera: camera, frameRate: frameRate)
        guard samples.count >= 5, let ballistic = try? BallisticFitter.fit(samples: samples) else { return nil }

        guard let crossingTime = BallisticFitter.crossingTimeX(arc: ballistic, planeX: 0) else { return nil }
        let position = ballistic.position(at: crossingTime)

        let hitsMesh = position.z <= TableModel.netHeight + configuration.heightTolerance
            && abs(position.y) <= TableModel.netTotalWidth / 2
        guard hitsMesh else { return nil }

        // Dodatna potvrda: brzina prije presjeka mora biti veća od brzine poslije.
        let speedBefore = ballistic.speed(at: crossingTime - 0.01)
        let speedAfter = ballistic.speed(at: crossingTime + 0.01)
        let speedLoss = speedBefore - speedAfter
        let confirmed = speedLoss >= configuration.minimumSpeedLoss

        return RallyEvent(
            kind: .netHit(height: position.z),
            time: crossingTime,
            frameIndex: Int((crossingTime * frameRate).rounded()),
            confidence: confirmed ? 0.9 : 0.55
        )
    }

    public static func detectAll(
        arcs: [RallyArc],
        camera: PinholeCamera,
        frameRate: Double
    ) -> [RallyEvent] {
        arcs.compactMap { detect(arc: $0, camera: camera, frameRate: frameRate) }
            .sorted { $0.time < $1.time }
    }
}
