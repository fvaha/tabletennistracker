import Foundation

/// Jedan luk leta između dva događaja na stolu (udarac → skok → udarac).
public struct RallyArc: Equatable, Sendable {

    public let observations: [TrackedObservation]

    public init(observations: [TrackedObservation]) {
        self.observations = observations
    }

    public var startFrame: Int { observations.first?.frameIndex ?? 0 }
    public var endFrame: Int { observations.last?.frameIndex ?? 0 }
    public var measuredCount: Int { observations.filter(\.isMeasured).count }

    /// Medijan pomaka između uzastopnih mjerenja (px) — mjera je li luk stvaran.
    public var medianStepPixels: Double {
        var steps = [Double]()
        for index in 0..<max(0, observations.count - 1) {
            steps.append(observations[index].pixel.distance(to: observations[index + 1].pixel))
        }
        guard !steps.isEmpty else { return 0 }
        steps.sort()
        return steps[steps.count / 2]
    }

    public var duration: Double {
        Double(endFrame - startFrame)
    }
}

/// Dijeljenje praćene putanje u lukove leta.
///
/// Zašto u lukove: modeli brzine pretpostavljaju slobodan let. Skok na stol
/// mijenja i smjer i spin, pa svaki model koji prelazi preko skoka daje
/// besmislenu brzinu. Zato se reže na svakom skoku.
public enum ArcSegmenter {

    /// Podijeli na dijelove gdje ima praznina u praćenju.
    public static func segments(_ observations: [TrackedObservation]) -> [[TrackedObservation]] {
        var result = [[TrackedObservation]]()
        var current = [TrackedObservation]()
        for observation in observations {
            if let last = current.last, observation.frameIndex - last.frameIndex > 1 {
                result.append(current)
                current = []
            }
            current.append(observation)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Odbaci šum: odreži krajeve koji su premošteni ili se jedva miču, i
    /// zahtijevaj minimalan broj stvarnih mjerenja i stvarno kretanje.
    public static func postFilter(
        _ observations: [TrackedObservation],
        speedScale: Double,
        config: BallTrackerConfig = BallTrackerConfig()
    ) -> [TrackedObservation] {
        var output = [TrackedObservation]()
        let minimumMeasured = max(
            config.minimumSegmentMeasurementsFloor,
            Int((config.minimumSegmentMeasurementsFactor * speedScale).rounded())
        )
        let trimStep = config.segmentTrimStep / speedScale
        let rejectStep = config.segmentRejectStep / speedScale

        for segment in segments(observations) {
            var trimmed = segment
            while trimmed.count > 1,
                  let last = trimmed.last,
                  (last.coast > 0 || trimmed[trimmed.count - 2].pixel.distance(to: last.pixel) < trimStep) {
                trimmed.removeLast()
            }
            while trimmed.count > 1,
                  (trimmed[0].coast > 0 || trimmed[0].pixel.distance(to: trimmed[1].pixel) < trimStep) {
                trimmed.removeFirst()
            }
            guard trimmed.filter(\.isMeasured).count >= minimumMeasured else { continue }

            var steps = [Double]()
            for index in 0..<(trimmed.count - 1) {
                steps.append(trimmed[index].pixel.distance(to: trimmed[index + 1].pixel))
            }
            guard !steps.isEmpty else { continue }
            steps.sort()
            guard steps[steps.count / 2] >= rejectStep else { continue }

            output.append(contentsOf: trimmed)
        }
        return output
    }

    /// Reži luk na skokovima: skok je lokalni maksimum slike po y (loptica se
    /// prestaje spuštati i počinje dizati), s dovoljnom izraženošću.
    public static func splitAtBounces(
        _ segment: [TrackedObservation],
        minimumSegmentLength: Int = 9,
        prominence: Double = 4,
        window: Int = 3,
        minimumGapFrames: Int = 5
    ) -> [[TrackedObservation]] {
        guard segment.count >= minimumSegmentLength else { return [segment] }

        var cuts = [Int]()
        for index in window..<(segment.count - window) {
            let y = segment[index].pixel.y
            var isMaximum = true
            for neighbor in (index - window)...(index + window) where segment[neighbor].pixel.y > y {
                isMaximum = false
            }
            guard isMaximum else { continue }
            let neighborMin = min(segment[index - window].pixel.y, segment[index + window].pixel.y)
            guard y - neighborMin > prominence else { continue }
            if let lastCut = cuts.last, segment[index].frameIndex - lastCut <= minimumGapFrames { continue }
            cuts.append(segment[index].frameIndex)
        }

        guard !cuts.isEmpty else { return [segment] }

        var arcs = [[TrackedObservation]]()
        var rest = segment
        for cut in cuts {
            let head = rest.filter { $0.frameIndex < cut }
            rest = rest.filter { $0.frameIndex >= cut }
            if !head.isEmpty { arcs.append(head) }
        }
        if !rest.isEmpty { arcs.append(rest) }
        return arcs
    }

    /// Puni lanac: praćenje → filtriranje → rezanje na skokovima.
    public static func arcs(
        from observations: [TrackedObservation],
        speedScale: Double,
        config: BallTrackerConfig = BallTrackerConfig()
    ) -> [RallyArc] {
        segments(postFilter(observations, speedScale: speedScale, config: config))
            .flatMap { splitAtBounces($0) }
            .filter { arc in
                // Samo lukovi s dovoljno stvarnih mjerenja za balistički fit.
                arc.filter(\.isMeasured).count >= 4
            }
            .map { RallyArc(observations: $0) }
    }
}
