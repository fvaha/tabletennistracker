import AVFoundation
import CoreVideo
import Foundation
import RallyCore

/// CLI harness: pusti cijeli lanac (detekcija → praćenje → lukovi → brzina)
/// na .mov datoteci i ispiši što je izmjereno.
///
/// Postoji zato što se algoritam mora moći provjeriti na pravoj snimci prije
/// nego što ga stavimo u aplikaciju — i zato što je jedini način da provjerimo
/// radi li isto kao referentna implementacija.
///
/// Upotreba:
///   swift run -c release rallyctl <video.mov> [--half] [--policy orange|white|auto]

// MARK: - Čitanje snimke

struct VideoFrameSource {
    let url: URL

    /// Pročitaj sve frameove i pozovi `handle` za svaki.
    /// Vraća broj frameova i izmjereni fps.
    @discardableResult
    func read(
        targetWidth: Int,
        targetHeight: Int,
        handle: (Int, Double, YCbCrImage) -> Void
    ) throws -> (frames: Int, fps: Double) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw CLIError.noVideoTrack
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            ]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CLIError.cannotReadTrack }
        reader.add(output)
        reader.startReading()

        var index = 0
        var previousTime: Double?
        var deltas = [Double]()

        while let sampleBuffer = output.copyNextSampleBuffer() {
            defer { index += 1 }
            let time = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            if let previousTime {
                deltas.append(time - previousTime)
            }
            previousTime = time

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            guard let frame = PlaneResampler.workingFrame(
                from: pixelBuffer,
                targetWidth: targetWidth,
                targetHeight: targetHeight
            ) else { continue }
            handle(index, time, frame)
        }

        if reader.status == .failed {
            throw CLIError.readerFailed(reader.error?.localizedDescription ?? "nepoznato")
        }

        let fps: Double
        if deltas.count >= 5 {
            let sorted = deltas.sorted()
            let median = sorted[sorted.count / 2]
            fps = median > 0 ? 1 / median : 30
        } else {
            fps = 30
        }
        return (index, fps)
    }
}

enum CLIError: Error, CustomStringConvertible {
    case noVideoTrack
    case cannotReadTrack
    case readerFailed(String)
    case noFrames

    var description: String {
        switch self {
        case .noVideoTrack: return "snimka nema video track"
        case .cannotReadTrack: return "ne mogu dodati izlaz čitača"
        case .readerFailed(let detail): return "čitanje nije uspjelo: \(detail)"
        case .noFrames: return "nijedan frame nije pročitan"
        }
    }
}

// MARK: - Argumenti

struct Arguments {
    var videoPath: String
    var halfResolution = true
    /// Ručna radna širina (za provjeru live rezolucije, npr. 480).
    var customWidth: Int?
    var policy: BallAppearancePolicy = .auto
    /// Donji prag pouzdanosti za akviziciju (strongSupport).
    var shouldDumpJSON = false

    static func parse() throws -> Arguments {
        var arguments = Array(CommandLine.arguments.dropFirst())
        guard !arguments.isEmpty else {
            print("""
            upotreba: rallyctl <video.mov> [--full] [--policy orange|white|auto] [--json]

              --full     radi na punoj rezoluciji (1920×1080) umjesto pola
              --policy   izgled loptice: orange (narančasta), white (bijela), auto
              --json     ispiši strojno čitljiv sažetak
            """)
            exit(2)
        }
        var parsed = Arguments(videoPath: arguments.removeFirst())
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--full":
                parsed.halfResolution = false
            case "--policy":
                index += 1
                guard index < arguments.count else { throw CLIError.noFrames }
                switch arguments[index] {
                case "orange": parsed.policy = .orangeBall
                case "white": parsed.policy = .whiteBall
                default: parsed.policy = .auto
                }
            case "--json":
                parsed.shouldDumpJSON = true
            case "--width":
                index += 1
                guard index < arguments.count, let w = Int(arguments[index]) else { throw CLIError.noFrames }
                parsed.customWidth = w
            default:
                break
            }
            index += 1
        }
        return parsed
    }
}

func format(_ value: Double, _ digits: Int = 2) -> String {
    String(format: "%.\(digits)f", value)
}

// MARK: - Glavni tok

// CLI mora ispisivati odmah: ako program padne, izgubljeni buffered stdout
// sakrije uzrok pada.
setvbuf(stdout, nil, _IONBF, 0)

let arguments = try Arguments.parse()
let url = URL(fileURLWithPath: arguments.videoPath)
guard FileManager.default.fileExists(atPath: url.path) else {
    FileHandle.standardError.write("nema datoteke: \(url.path)\n".data(using: .utf8)!)
    exit(1)
}

let targetWidth = arguments.customWidth ?? (arguments.halfResolution ? 960 : 1920)
let targetHeight = targetWidth * 9 / 16
let source = VideoFrameSource(url: url)

let started = Date()

// Prolaz 1: pročitaj snimku, zadrži svaki deseti frame za model pozadine,
// i izbroj frameove.
nonisolated(unsafe) var backgroundFrames = [YCbCrImage]()
nonisolated(unsafe) var totalFrames = 0
nonisolated(unsafe) var measuredFPS = 30.0

let passOne = try source.read(targetWidth: targetWidth, targetHeight: targetHeight) { index, _, frame in
    totalFrames = index + 1
    if index % 10 == 0 {
        backgroundFrames.append(frame)
    }
}
measuredFPS = passOne.fps

guard totalFrames > 0, !backgroundFrames.isEmpty else { throw CLIError.noFrames }
guard let background = BackgroundModel.build(from: backgroundFrames, sampleLimit: 41) else {
    throw CLIError.noFrames
}

print("snimka: \(url.lastPathComponent)")
print("rezolucija radna: \(targetWidth)×\(targetHeight), frameova: \(totalFrames), fps: \(format(measuredFPS))")
print("pozadina: medijan iz \(background.sampleCount) frameova")

// Prolaz 2: detekcija po frameu.
nonisolated(unsafe) var perFrame = [[BallCandidate]]()
perFrame.reserveCapacity(totalFrames)

let passTwo = try source.read(targetWidth: targetWidth, targetHeight: targetHeight) { _, _, frame in
    perFrame.append(BallCandidateDetector.detect(in: frame, background: background, policy: arguments.policy))
}

let detectionTime = Date().timeIntervalSince(started)
let totalCandidates = perFrame.reduce(0) { $0 + $1.count }
let framesWithCandidates = perFrame.filter { !$0.isEmpty }.count

// Praćenje i lukovi.
let speedScale = measuredFPS / 30.0
let dead = BallTracker.deadZones(
    perFrame: perFrame,
    width: targetWidth,
    height: targetHeight,
    speedScale: speedScale
)
let tracked = BallTracker.track(
    perFrame: perFrame,
    dead: dead,
    frameWidth: targetWidth,
    frameHeight: targetHeight,
    speedScale: speedScale
)
let filtered = ArcSegmenter.postFilter(tracked, speedScale: speedScale)
let rawSegments = ArcSegmenter.segments(filtered)
nonisolated(unsafe) var arcs = [[TrackedObservation]]()
for segment in rawSegments {
    arcs.append(contentsOf: ArcSegmenter.splitAtBounces(segment))
}

let measuredTotal = tracked.filter(\.isMeasured).count
let filteredMeasured = filtered.filter(\.isMeasured).count

// Brzina: u koordinatama kamere (vodoravna kamera), kao u referentnoj
// implementaciji. Gravitacija je +9.81 po y osi jer slikovni y raste prema dolje.
let cameraFrameGravity = Vector3(x: 0, y: 9.81, z: 0)
let workingIntrinsics = CameraIntrinsics(
    fx: 1280 * Double(targetWidth) / 1920,
    fy: 1280 * Double(targetWidth) / 1920,
    cx: Double(targetWidth) / 2,
    cy: Double(targetHeight) / 2,
    referenceWidth: targetWidth,
    referenceHeight: targetHeight
)

func speeds(for arc: [TrackedObservation]) -> [Double] {
    let measured = arc.filter(\.isMeasured)
    guard measured.count >= 7 else { return [] }

    var samples = [(t: Double, position: Vector3)]()
    samples.reserveCapacity(measured.count)
    for observation in measured {
        guard let cameraPoint = SpeedEstimator.cameraPoint(
            pixel: observation.pixel,
            radiusPixels: observation.radiusPixels,
            intrinsics: workingIntrinsics
        ) else { continue }
        samples.append((Double(observation.frameIndex) / measuredFPS, cameraPoint))
    }
    guard samples.count >= 7 else { return [] }

    // Balistički fit kroz cijeli luk — brzina u svakoj točki dolazi iz modela,
    // ne iz razlike dvaju susjednih frameova (koja na 240 fps jako šumi).
    guard let arcFit = try? BallisticFitter.fit(samples: samples, gravity: cameraFrameGravity) else {
        return []
    }
    return samples.map { arcFit.speed(at: $0.t) }
}

// MARK: - Izvještaj

print("")
print("detekcija: \(detectionTime > 0 ? format(detectionTime, 1) : "?") s ukupno")
print("kandidati: \(totalCandidates) u \(framesWithCandidates)/\(perFrame.count) frameova")
print("praćenje: mjerenja \(measuredTotal), nakon filtriranja \(filteredMeasured)")
print("")
print("lukovi (\(arcs.count)):")

nonisolated(unsafe) var cutFrames = [Int]()
for arc in arcs {
    let measured = arc.filter(\.isMeasured).count
    let arcSpeeds = speeds(for: arc)
    let meanSpeed = arcSpeeds.isEmpty ? 0 : arcSpeeds.reduce(0, +) / Double(arcSpeeds.count)
    let topSpeed = arcSpeeds.max() ?? 0
    print("  \(String(format: "%4d", arc.first?.frameIndex ?? 0))-\(String(format: "%4d", arc.last?.frameIndex ?? 0))"
          + "  mjereno=\(String(format: "%3d", measured))"
          + "  brzina \(format(meanSpeed * 3.6, 1)) km/h (max \(format(topSpeed * 3.6, 1)))")
}

// Skokovi = granice između lukova unutar istog segmenta.
for (index, arc) in arcs.enumerated() where index + 1 < arcs.count {
    if let end = arc.last?.frameIndex, let nextStart = arcs[index + 1].first?.frameIndex {
        if nextStart - end <= 6 {
            cutFrames.append(nextStart)
        }
    }
}

print("")
print("skokovi (rezovi): \(cutFrames.map(String.init).joined(separator: ", "))")
print("ukupno mjerenja: \(filteredMeasured)")

if arguments.shouldDumpJSON {
    let payload: [String: Any] = [
        "video": url.lastPathComponent,
        "width": targetWidth,
        "height": targetHeight,
        "frames": totalFrames,
        "fps": measuredFPS,
        "candidates": totalCandidates,
        "measured": filteredMeasured,
        "arcs": arcs.map { [$0.first?.frameIndex ?? 0, $0.last?.frameIndex ?? 0] },
        "cuts": cutFrames
    ]
    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
        print(String(data: data, encoding: .utf8) ?? "")
    }
}
