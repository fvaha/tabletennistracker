import Foundation

/// Rezultat analize jednog bursta: putanja loptice i lukovi leta.
///
/// Koordinate su **normalizirane (0–1) u radnom frameu**. To je namjerno: tako
/// se putanja može nacrtati preko previewa bez obzira na rezoluciju ekrana i
/// na to kako je preview rotiran ili obrezan.
public struct RallyAnalysis: Equatable, Sendable {

    public struct Point: Equatable, Sendable {
        /// Frame u kojem je loptica izmjerena (u originalnoj numeraciji).
        public let frameIndex: Int
        /// Normalizirana x koordinata (0–1) u radnom frameu.
        public let x: Double
        /// Normalizirana y koordinata (0–1).
        public let y: Double
        /// Prividni radijus u pikselima radne rezolucije (nositelj dubine).
        public let radiusPixels: Double
        public var isMeasured: Bool { radiusPixels > 1.5 }
    }

    public struct Arc: Equatable, Sendable {
        public let startFrame: Int
        public let endFrame: Int
        public let measuredCount: Int
        public let medianStepPixels: Double
    }

    public let frameCount: Int
    public let analysedFrames: Int
    public let workingWidth: Int
    public let workingHeight: Int
    public let candidateCount: Int
    public let path: [Point]
    public let arcs: [Arc]

    /// Kratki sažetak za HUD.
    public var summary: String {
        let measured = path.filter(\.isMeasured).count
        return "\(arcs.count) lukova · \(measured) mjerenja · \(analysedFrames) frameova"
    }

    public var isEmpty: Bool { path.isEmpty }
}

/// Analiza burstа: detekcija loptice → praćenje → lukovi leta.
///
/// Ovo je isti lanac koji je provjeren na pravoj 240 fps snimci u `rallyctl`
/// (skok detektiran na istom frameu kao u neovisnoj referentnoj
/// implementaciji), samo pozvan nad frameovima iz prstena.
public enum RallyAnalyzer {

    /// Parametri analize. Namjerno izloženi da se na uređaju mogu štimati bez
    /// ponovnog builda logike.
    public struct Configuration: Sendable {
        /// Uzorkuj svaki N-ti frame. Detekcija na svakom frameu je preskupa na
        /// 240 fps za jedan telefon; svaki drugi daje 120 Hz i upola manje posla.
        public var frameStride: Int
        /// Koliko frameova uzeti za model pozadine.
        public var backgroundSamples: Int
        /// Izgled loptice (narančasta, bijela ili oboje).
        public var policy: BallAppearancePolicy

        public init(
            frameStride: Int = 2,
            backgroundSamples: Int = 41,
            policy: BallAppearancePolicy = .auto
        ) {
            self.frameStride = max(1, frameStride)
            self.backgroundSamples = max(3, backgroundSamples)
            self.policy = policy
        }
    }

    public static func analyze(
        frames: [YCbCrImage],
        frameRate: Double,
        configuration: Configuration = Configuration()
    ) -> RallyAnalysis? {
        guard let first = frames.first, frames.count >= 8 else { return nil }
        let width = first.width
        let height = first.height

        // Model pozadine iz cijelog bursta (igrači se miču, stol ostaje).
        guard let background = BackgroundModel.build(from: frames, sampleLimit: configuration.backgroundSamples) else {
            return nil
        }

        let stride = configuration.frameStride
        var sampledFrames = [YCbCrImage]()
        var sampledIndices = [Int]()
        var index = 0
        while index < frames.count {
            sampledFrames.append(frames[index])
            sampledIndices.append(index)
            index += stride
        }
        guard sampledFrames.count >= 8 else { return nil }

        var perFrame = [[BallCandidate]]()
        perFrame.reserveCapacity(sampledFrames.count)
        var candidateCount = 0
        for frame in sampledFrames {
            let candidates = BallCandidateDetector.detect(
                in: frame,
                background: background,
                policy: configuration.policy
            )
            candidateCount += candidates.count
            perFrame.append(candidates)
        }

        // Vremenska baza je uzorkovana, pa se i pragovi skaliraju s njom.
        let effectiveFrameRate = frameRate / Double(stride)
        let speedScale = effectiveFrameRate / 30.0

        let dead = BallTracker.deadZones(
            perFrame: perFrame,
            width: width,
            height: height,
            speedScale: speedScale
        )
        let tracked = BallTracker.track(
            perFrame: perFrame,
            dead: dead,
            frameWidth: width,
            frameHeight: height,
            speedScale: speedScale
        )
        let filtered = ArcSegmenter.postFilter(tracked, speedScale: speedScale)
        var rawArcs = [[TrackedObservation]]()
        for segment in ArcSegmenter.segments(filtered) {
            rawArcs.append(contentsOf: ArcSegmenter.splitAtBounces(segment))
        }

        // Pretvori uzorkovane indekse natrag u originalne frameove.
        func originalFrame(_ sampled: Int) -> Int {
            sampled < sampledIndices.count ? sampledIndices[sampled] : sampled * stride
        }

        let points = filtered.map { observation -> RallyAnalysis.Point in
            RallyAnalysis.Point(
                frameIndex: originalFrame(observation.frameIndex),
                x: observation.pixel.x / Double(width),
                y: observation.pixel.y / Double(height),
                radiusPixels: observation.isMeasured ? observation.radiusPixels : 0
            )
        }

        let arcs = rawArcs.map { arc -> RallyAnalysis.Arc in
            let frames = arc.map { originalFrame($0.frameIndex) }
            return RallyAnalysis.Arc(
                startFrame: frames.first ?? 0,
                endFrame: frames.last ?? 0,
                measuredCount: arc.filter(\.isMeasured).count,
                medianStepPixels: RallyArc(observations: arc).medianStepPixels
            )
        }

        return RallyAnalysis(
            frameCount: frames.count,
            analysedFrames: sampledFrames.count,
            workingWidth: width,
            workingHeight: height,
            candidateCount: candidateCount,
            path: points,
            arcs: arcs
        )
    }
}
