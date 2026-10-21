import Foundation

/// Kako loptica izgleda u odnosu na podlogu.
///
/// `auto` prihvaća oboje — bijelu lopticu (neutralna kroma, velika promjena
/// svjetline) i narančastu (topla kroma). Time ista detekcija radi i u dvorani
/// s bijelim lopticama i na snimkama s narančastima.
public struct BallAppearancePolicy: Equatable, Sendable {

    public enum Mode: String, Equatable, Sendable {
        case orange
        case white
        case auto
    }

    public var mode: Mode

    /// Najmanja "toplina" Δ(R−G) da piksel smatramo narančastim.
    public var warmthThreshold: Double

    /// Najmanji Δ(R−B) — razlikuje narančasto od ljubičastog odsjaja.
    public var orangeThreshold: Double

    /// Najmanja ukupna promjena u odnosu na pozadinu.
    public var changeThreshold: Double

    /// Najmanja promjena svjetline za bijelu lopticu.
    public var whiteChangeThreshold: Double

    /// Najveća dozvoljena apsolutna kroma za "bijelo" (neutralno).
    public var neutralChromaLimit: Double

    /// Pragovi za "jaki" kromatski dokaz (koristi se pri akviziciji tracka).
    public var strongWarmthThreshold: Double
    public var strongOrangeThreshold: Double

    public static let orangeBall = BallAppearancePolicy(
        mode: .orange,
        warmthThreshold: 12, orangeThreshold: 12, changeThreshold: 35,
        whiteChangeThreshold: 25, neutralChromaLimit: 8,
        strongWarmthThreshold: 25, strongOrangeThreshold: 15
    )

    public static let whiteBall = BallAppearancePolicy(
        mode: .white,
        warmthThreshold: 8, orangeThreshold: -8, changeThreshold: 25,
        whiteChangeThreshold: 30, neutralChromaLimit: 10,
        strongWarmthThreshold: 18, strongOrangeThreshold: 0
    )

    /// Prihvaća i bijelu i narančastu lopticu.
    ///
    /// Pragovi su namjerno čvršći od v1: u toploj, svijetloj dvorani (drveni
    /// parket, bijeli zidovi) labavi pragovi pale detektor na sve — ~350
    /// kandidata po frameu. Čvršći pragovi traže izraženu promjenu i izraženu
    /// toplinu, pa se drži samo prava loptica.
    public static let auto = BallAppearancePolicy(
        mode: .auto,
        warmthThreshold: 18, orangeThreshold: 15, changeThreshold: 42,
        whiteChangeThreshold: 45, neutralChromaLimit: 12,
        strongWarmthThreshold: 35, strongOrangeThreshold: 20
    )
}

/// Kandidat za lopticu na jednom frameu.
public struct BallCandidate: Equatable, Sendable {

    /// Centar mase komponente, sub-pixel (u pikselima radne rezolucije).
    public let pixel: Vector2

    public let area: Int
    public let boundingWidth: Int
    public let boundingHeight: Int

    /// Srednja "toplina" preko komponente — koliko je objekt izraženo narančast.
    public let warmthScore: Double

    /// Broj piksela s jakim kromatskim dokazom. Ovo je glavni kriterij
    /// pouzdanosti: odsjaj na stolu ima veliku površinu, ali slab dokaz.
    public let strongSupport: Int

    /// Radijus iz površine: r = √(A/π). Nositelj je dubine (Z = f·R/r).
    public var radiusPixels: Double {
        (Double(area) / .pi).squareRoot()
    }

    public init(
        pixel: Vector2,
        area: Int,
        boundingWidth: Int,
        boundingHeight: Int,
        warmthScore: Double,
        strongSupport: Int
    ) {
        self.pixel = pixel
        self.area = area
        self.boundingWidth = boundingWidth
        self.boundingHeight = boundingHeight
        self.warmthScore = warmthScore
        self.strongSupport = strongSupport
    }
}

public struct BallDetectionConfig: Equatable, Sendable {

    public var minimumArea: Int
    public var maximumArea: Int
    public var maximumDimension: Int
    public var maximumAspectRatio: Double
    public var aspectRatioSlack: Double

    public init(
        minimumArea: Int = 8,
        maximumArea: Int = 6000,
        maximumDimension: Int = 110,
        maximumAspectRatio: Double = 5,
        aspectRatioSlack: Double = 2
    ) {
        self.minimumArea = minimumArea
        self.maximumArea = maximumArea
        self.maximumDimension = maximumDimension
        self.maximumAspectRatio = maximumAspectRatio
        self.aspectRatioSlack = aspectRatioSlack
    }
}

/// Detekcija loptice na jednom frameu.
///
/// Postupak: pragovi po kromi i svjetlini u odnosu na pozadinu → maska →
/// povezane komponente → filtri (površina, dimenzije, izduženost) → centroid i
/// radijus po komponenti.
public enum BallCandidateDetector {

    public static func detect(
        in frame: YCbCrImage,
        background: BackgroundModel,
        policy: BallAppearancePolicy = .auto,
        config: BallDetectionConfig = BallDetectionConfig()
    ) -> [BallCandidate] {
        let width = frame.width
        let height = frame.height
        guard background.width == width, background.height == height else { return [] }

        var mask = [UInt8](repeating: 0, count: width * height)

        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                let dcb = Double(frame.cb[index]) - Double(background.cb[index])
                let dcr = Double(frame.cr[index]) - Double(background.cr[index])
                let dluma = Double(frame.luma[index]) - Double(background.luma[index])

                let warmth = 0.344 * dcb + 2.116 * dcr
                let orangeContrast = -1.772 * dcb + 1.402 * dcr
                let change = abs(dluma) + 0.5 * (abs(dcb) + abs(dcr))

                let matchesOrange = warmth > policy.warmthThreshold
                    && orangeContrast > policy.orangeThreshold
                    && change > policy.changeThreshold

                let neutralChroma = abs(dcb) < policy.neutralChromaLimit && abs(dcr) < policy.neutralChromaLimit
                let matchesWhite = abs(dluma) > policy.whiteChangeThreshold && neutralChroma

                let matches: Bool
                switch policy.mode {
                case .orange: matches = matchesOrange
                case .white: matches = matchesWhite
                case .auto: matches = matchesOrange || matchesWhite
                }
                mask[index] = matches ? 1 : 0
            }
        }

        return components(in: mask, width: width, height: height, frame: frame, background: background, policy: policy, config: config)
    }

    /// Povezane komponente (8-susjedstvo) s iterativnim flood fillom.
    private static func components(
        in mask: [UInt8],
        width: Int,
        height: Int,
        frame: YCbCrImage,
        background: BackgroundModel,
        policy: BallAppearancePolicy,
        config: BallDetectionConfig
    ) -> [BallCandidate] {
        var visited = [UInt8](repeating: 0, count: mask.count)
        var stack = [Int]()
        stack.reserveCapacity(1024)
        var result = [BallCandidate]()

        for start in 0..<mask.count where mask[start] == 1 && visited[start] == 0 {
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            visited[start] = 1

            var area = 0
            var sumX = 0.0
            var sumY = 0.0
            var warmthSum = 0.0
            var strong = 0
            var minX = width, maxX = -1, minY = height, maxY = -1

            while let index = stack.popLast() {
                let x = index % width
                let y = index / width

                area += 1
                sumX += Double(x)
                sumY += Double(y)
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }

                let dcb = Double(frame.cb[index]) - Double(background.cb[index])
                let dcr = Double(frame.cr[index]) - Double(background.cr[index])
                let warmth = 0.344 * dcb + 2.116 * dcr
                warmthSum += warmth
                let orangeContrast = -1.772 * dcb + 1.402 * dcr
                if warmth > policy.strongWarmthThreshold && orangeContrast > policy.strongOrangeThreshold {
                    strong += 1
                }

                for dy in -1...1 {
                    let neighborY = y + dy
                    guard neighborY >= 0, neighborY < height else { continue }
                    for dx in -1...1 where !(dx == 0 && dy == 0) {
                        let neighborX = x + dx
                        guard neighborX >= 0, neighborX < width else { continue }
                        let neighborIndex = neighborY * width + neighborX
                        if mask[neighborIndex] == 1 && visited[neighborIndex] == 0 {
                            visited[neighborIndex] = 1
                            stack.append(neighborIndex)
                        }
                    }
                }
            }

            let boundingWidth = maxX - minX + 1
            let boundingHeight = maxY - minY + 1

            guard area >= config.minimumArea, area <= config.maximumArea else { continue }
            guard boundingWidth <= config.maximumDimension, boundingHeight <= config.maximumDimension else { continue }

            // Odsjaji na rubu stola su tanke, dugačke pruge.
            let longer = max(boundingWidth, boundingHeight)
            let shorter = max(1, min(boundingWidth, boundingHeight))
            guard Double(longer) <= config.maximumAspectRatio * Double(shorter) + config.aspectRatioSlack else { continue }

            result.append(BallCandidate(
                pixel: Vector2(x: sumX / Double(area), y: sumY / Double(area)),
                area: area,
                boundingWidth: boundingWidth,
                boundingHeight: boundingHeight,
                warmthScore: warmthSum / Double(area),
                strongSupport: strong
            ))
        }

        return result
    }
}
