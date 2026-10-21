import Foundation

/// Mjerenje loptice kroz vrijeme, nakon praćenja.
public struct TrackedObservation: Equatable, Sendable {

    public let frameIndex: Int
    public let pixel: Vector2
    public let area: Int

    /// 0 = stvarno mjerenje; >0 = interpolirano premoštenje (coasting).
    public let coast: Int

    public var isMeasured: Bool { coast == 0 }

    public var radiusPixels: Double {
        (Double(max(area, 60)) / .pi).squareRoot()
    }

    public init(frameIndex: Int, pixel: Vector2, area: Int, coast: Int) {
        self.frameIndex = frameIndex
        self.pixel = pixel
        self.area = area
        self.coast = coast
    }
}

public struct BallTrackerConfig: Equatable, Sendable {

    /// Veličina ćelije za "mrtve zone" (gustoća kandidata).
    public var deadZoneCellSize: Int
    public var deadZoneDensityCap: Double
    public var deadZoneSpeedFactor: Double

    /// Vrata za asocijaciju, skalirana s fps/30.
    public var acquisitionGate: Double
    public var minimumGate: Double
    public var gateSpeedFactor: Double
    public var coastGateBonus: Double

    /// Pragovi "jakog dokaza" za akviziciju novog tracka.
    public var acquisitionStrong: Int
    public var acquisitionVeryStrong: Int

    /// Crna lista: mjesta gdje je track zapeo (igrač, torba, refleksija).
    public var blacklistRadius: Double
    public var blacklistDurationFrames: Int

    public var velocitySmoothing: Double
    public var maxCoastFrames: Int

    /// Statički latch: track koji se ne miče je lažni pozitivan.
    public var staticLatchHistory: Int
    public var staticLatchStep: Double

    public var segmentTrimStep: Double
    public var minimumSegmentMeasurementsFactor: Double
    public var minimumSegmentMeasurementsFloor: Int
    public var segmentRejectStep: Double

    public init(
        deadZoneCellSize: Int = 24,
        deadZoneDensityCap: Double = 0.15,
        deadZoneSpeedFactor: Double = 0.05,
        acquisitionGate: Double = 200,
        minimumGate: Double = 60,
        gateSpeedFactor: Double = 2.2,
        coastGateBonus: Double = 35,
        acquisitionStrong: Int = 60,
        acquisitionVeryStrong: Int = 250,
        blacklistRadius: Double = 30,
        blacklistDurationFrames: Int = 60,
        velocitySmoothing: Double = 0.7,
        maxCoastFrames: Int = 5,
        staticLatchHistory: Int = 12,
        staticLatchStep: Double = 6,
        segmentTrimStep: Double = 3,
        minimumSegmentMeasurementsFactor: Double = 1.32,
        minimumSegmentMeasurementsFloor: Int = 3,
        segmentRejectStep: Double = 6
    ) {
        self.deadZoneCellSize = deadZoneCellSize
        self.deadZoneDensityCap = deadZoneDensityCap
        self.deadZoneSpeedFactor = deadZoneSpeedFactor
        self.acquisitionGate = acquisitionGate
        self.minimumGate = minimumGate
        self.gateSpeedFactor = gateSpeedFactor
        self.coastGateBonus = coastGateBonus
        self.acquisitionStrong = acquisitionStrong
        self.acquisitionVeryStrong = acquisitionVeryStrong
        self.blacklistRadius = blacklistRadius
        self.blacklistDurationFrames = blacklistDurationFrames
        self.velocitySmoothing = velocitySmoothing
        self.maxCoastFrames = maxCoastFrames
        self.staticLatchHistory = staticLatchHistory
        self.staticLatchStep = staticLatchStep
        self.segmentTrimStep = segmentTrimStep
        self.minimumSegmentMeasurementsFactor = minimumSegmentMeasurementsFactor
        self.minimumSegmentMeasurementsFloor = minimumSegmentMeasurementsFloor
        self.segmentRejectStep = segmentRejectStep
    }
}

/// Praćenje loptice kroz frameove.
///
/// Pravila su preuzeta iz referentne implementacije jer su svako od njih
/// "kupljena" stvarnim kvarom na pravoj snimci:
///   - mrtve ćelije i crna lista vrata vrijede SAMO za akviziciju;
///   - vrata se prilagođavaju brzini (2.2 × brzina);
///   - bootstrap iz jednog mjerenja bira NAJJAKŠEG kandidata;
///   - neuspjeli bootstrap ponovno sije isti frame;
///   - coasting tek nakon 2 mjerenja;
///   - statički latch ubija track koji se ne miče (igrač, torba).
public enum BallTracker {

    /// Ćelije pretrpane kandidatima = statični objekti koji daju lažne pozitive.
    public static func deadZones(
        perFrame: [[BallCandidate]],
        width: Int,
        height: Int,
        speedScale: Double,
        config: BallTrackerConfig = BallTrackerConfig()
    ) -> [Bool] {
        let gridWidth = width / config.deadZoneCellSize + 1
        let gridHeight = height / config.deadZoneCellSize + 1
        var counts = [Int](repeating: 0, count: gridWidth * gridHeight)

        for candidates in perFrame {
            var seen = Set<Int>()
            for candidate in candidates {
                let cellY = Int(candidate.pixel.y) / config.deadZoneCellSize
                let cellX = Int(candidate.pixel.x) / config.deadZoneCellSize
                guard cellY >= 0, cellY < gridHeight, cellX >= 0, cellX < gridWidth else { continue }
                let index = cellY * gridWidth + cellX
                if seen.insert(index).inserted {
                    counts[index] += 1
                }
            }
        }

        let threshold = min(config.deadZoneDensityCap, config.deadZoneSpeedFactor * speedScale)
            * Double(perFrame.count)
        var dead = counts.map { Double($0) > threshold }

        // Dilatacija 3×3 — loptica često prolazi tik uz statični objekt.
        let source = dead
        for row in 0..<gridHeight {
            for column in 0..<gridWidth where !source[row * gridWidth + column] {
                var touched = false
                for dy in -1...1 {
                    let neighborRow = row + dy
                    guard neighborRow >= 0, neighborRow < gridHeight else { continue }
                    for dx in -1...1 {
                        let neighborColumn = column + dx
                        guard neighborColumn >= 0, neighborColumn < gridWidth else { continue }
                        if source[neighborRow * gridWidth + neighborColumn] { touched = true }
                    }
                }
                if touched { dead[row * gridWidth + column] = true }
            }
        }
        return dead
    }

    public static func track(
        perFrame: [[BallCandidate]],
        dead: [Bool],
        frameWidth: Int,
        frameHeight: Int,
        speedScale: Double,
        config: BallTrackerConfig = BallTrackerConfig()
    ) -> [TrackedObservation] {
        let gridWidth = frameWidth / config.deadZoneCellSize + 1

        func isDead(_ point: Vector2) -> Bool {
            let row = Int(point.y) / config.deadZoneCellSize
            let column = Int(point.x) / config.deadZoneCellSize
            guard row >= 0, column >= 0, row * gridWidth + column < dead.count else { return false }
            return dead[row * gridWidth + column]
        }

        var observations = [TrackedObservation]()
        var blacklist: [(point: Vector2, expiry: Int)] = []
        var history: [Vector2] = []

        var position: Vector2?
        var velocity = Vector2.zero
        var coast = 0
        var measurements = 0

        for (frameIndex, candidates) in perFrame.enumerated() {
            blacklist = blacklist.filter { $0.expiry > frameIndex }

            var pick: BallCandidate?
            var isFreshAcquisition = false

            let predicted = position.map { Vector2(x: $0.x + velocity.x, y: $0.y + velocity.y) }

            if !candidates.isEmpty {
                if let predicted, let current = position {
                    let speed = velocity.length
                    let gate: Double
                    if measurements == 1 {
                        gate = config.acquisitionGate / speedScale
                    } else {
                        gate = max(config.minimumGate / speedScale, config.gateSpeedFactor * speed)
                            + config.coastGateBonus / speedScale * Double(coast)
                    }
                    if measurements == 1 {
                        let inRange = candidates.filter { $0.pixel.distance(to: predicted) <= gate }
                        pick = inRange.max { $0.strongSupport < $1.strongSupport }
                    } else {
                        let best = candidates.min { $0.pixel.distance(to: predicted) < $1.pixel.distance(to: predicted) }
                        if let best, best.pixel.distance(to: predicted) <= gate { pick = best }
                    }
                    _ = current
                }

                if pick == nil && measurements == 1 {
                    // Neuspjeli bootstrap: pusti track i sije iznova u istom frameu.
                    position = nil
                    measurements = 0
                }

                if pick == nil && position == nil {
                    let acquisition = candidates.filter { candidate in
                        candidate.strongSupport >= config.acquisitionStrong
                            && (candidate.strongSupport >= config.acquisitionVeryStrong || !isDead(candidate.pixel))
                            && blacklist.allSatisfy { $0.point.distance(to: candidate.pixel) > config.blacklistRadius }
                    }
                    if let best = acquisition.max(by: {
                        $0.warmthScore * Double(min($0.area, 900)) < $1.warmthScore * Double(min($1.area, 900))
                    }) {
                        pick = best
                        isFreshAcquisition = true
                    }
                }
            }

            if let pick {
                if isFreshAcquisition {
                    velocity = .zero
                    history = []
                    measurements = 0
                } else if let current = position {
                    let k = config.velocitySmoothing
                    velocity = Vector2(
                        x: k * (pick.pixel.x - current.x) + (1 - k) * velocity.x,
                        y: k * (pick.pixel.y - current.y) + (1 - k) * velocity.y
                    )
                }

                position = pick.pixel
                coast = 0
                measurements += 1
                history.append(pick.pixel)
                if history.count > config.staticLatchHistory {
                    history.removeFirst(history.count - config.staticLatchHistory)
                }

                // Statički latch: 12 uzastopnih pozicija koje se jedva miču
                // znače da smo zaključali igrača ili torbu, ne lopticu.
                if history.count == config.staticLatchHistory {
                    var steps = [Double]()
                    for index in 0..<(history.count - 1) {
                        steps.append(history[index].distance(to: history[index + 1]))
                    }
                    steps.sort()
                    if steps[steps.count / 2] < config.staticLatchStep / speedScale {
                        var sumX = 0.0, sumY = 0.0
                        for point in history {
                            sumX += point.x
                            sumY += point.y
                        }
                        let centre = Vector2(x: sumX / Double(history.count), y: sumY / Double(history.count))
                        blacklist.append((centre, frameIndex + config.blacklistDurationFrames))
                        observations.removeAll { observation in
                            observation.pixel.distance(to: centre) < 25 && observation.frameIndex > frameIndex - 15
                        }
                        position = nil
                        velocity = .zero
                        history = []
                        measurements = 0
                        continue
                    }
                }

                observations.append(TrackedObservation(
                    frameIndex: frameIndex,
                    pixel: pick.pixel,
                    area: pick.area,
                    coast: 0
                ))
            } else if let current = position {
                coast += 1
                let next = Vector2(x: current.x + velocity.x, y: current.y + velocity.y)
                let inside = next.x >= -20 && next.x <= Double(frameWidth) + 20
                    && next.y >= -20 && next.y <= Double(frameHeight) + 20
                if coast <= config.maxCoastFrames && inside && measurements >= 2 {
                    position = next
                    observations.append(TrackedObservation(
                        frameIndex: frameIndex,
                        pixel: next,
                        area: 0,
                        coast: coast
                    ))
                } else {
                    position = nil
                    velocity = .zero
                    coast = 0
                    history = []
                    measurements = 0
                }
            }
        }

        return observations
    }
}
