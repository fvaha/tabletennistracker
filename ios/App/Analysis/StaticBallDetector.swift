import CoreImage
import CoreML
import CoreVideo
import Foundation
import RallyCore

/// Loptica u **statičnom** režimu — model gleda **tri kadra** odjednom.
///
/// Zašto drugi model: kad telefon stoji, kamera je fiksna, pa se loptica može
/// tražiti po **tragu kroz vrijeme**, a ne po obliku u jednom kadru. To je
/// jedino što radi na razmazanoj loptici od 100 km/h — oblik je izdužen i
/// neprepoznatljiv, ali trag kroz tri kadra je jasan.
///
/// Model je WASB (HRNet, 2,6 MB) izučen na stolnoteniskim snimkama s anotiranim
/// zamućenjem. Izmjereno na 40 stvarnih anotiranih kadrova: **medijan pogreške
/// 2,8 px, 100 % unutar 10 px, pouzdanost vrha 0,94, 23,4 ms/kadar**.
///
/// Ulaz je `[1, 9, 288, 512]` (tri RGB kadra, vrijednosti 0–1) — **ImageNet
/// normalizacija je ugrađena u model**, pa se ovdje ne dira. Izlaz je toplinska
/// mapa `[1, 3, 288, 512]`, po jedna za svaki kadar; uzima se **zadnja**.
final class StaticBallDetector: @unchecked Sendable {

    /// Ulaz modela (širina × visina).
    static let modelWidth = 512
    static let modelHeight = 288

    /// Koliko kadrova model traži.
    static let frameCount = 3

    /// Najmanja pouzdanost vrha toplinske mape.
    ///
    /// Ispod ovoga je „ništa", ne „slabo": na stvarnim kadrovima vrh je 0,9+ kad
    /// je loptica vidljiva, a ispod 0,5 su prazni kadrovi i odsjaji. Prag je
    /// zato podignut s 0,3 na 0,45 — tragač nadoknađuje rijetke propuste
    /// predviđanjem, pa ne moramo primati svaki slabi vrh.
    static let minPeak: Float = 0.45

    struct Shape: Equatable, Sendable {
        /// Zaglađena pozicija (0–1) u koordinatama kadra.
        var position: CGPoint
        /// Vrijednost vrha toplinske mape (0–1); 0 kad je pozicija predviđena.
        var confidence: Double
        /// Je li pozicija **predviđena** (u ovom kadru nije bilo vrha).
        var isPredicted: Bool
    }

    private let lock = NSLock()
    private let model: MLModel?
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    /// Zadnja tri kadra, već skalirana na ulaz modela (RGB, 0–1).
    private var ring: [[Float]] = []
    private var busy = false

    /// Tragač putanje — pretvara pojedinačne vrhove u **jednu putanju**.
    ///
    /// Živi ovdje, iza iste brave kao i inferencija: obrada kadra ide iz više
    /// Taskova, pa tragač ne smije biti dijeljeno stanje izvan brave.
    private var tracker = BallTrajectoryTracker()

    init?(resource: String = "ttnet") {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "mlmodelc") else {
            return nil
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        guard let model = try? MLModel(contentsOf: url, configuration: configuration) else {
            return nil
        }
        self.model = model
    }

    var isAvailable: Bool { model != nil }

    /// Odbaci prsten kadrova i putanju (pri promjeni režima ili rotaciji).
    func reset() {
        lock.lock()
        ring.removeAll()
        tracker.reset()
        lock.unlock()
    }

    /// Doda kadar i vrati poziciju loptice ako je ima.
    func detect(pixelBuffer: CVPixelBuffer) -> Shape? {
        lock.lock()
        defer { lock.unlock() }

        guard let model, !busy else { return nil }
        guard let frame = scaledRGB(from: pixelBuffer) else { return nil }

        ring.append(frame)
        if ring.count > Self.frameCount {
            ring.removeFirst(ring.count - Self.frameCount)
        }
        // Model traži tri kadra; do tada nema što vratiti (drži prsten pun).
        guard ring.count == Self.frameCount else { return nil }

        busy = true
        defer { busy = false }

        guard let input = try? MLMultiArray(
            shape: [1, NSNumber(value: Self.frameCount * 3),
                    NSNumber(value: Self.modelHeight), NSNumber(value: Self.modelWidth)],
            dataType: .float32
        ) else { return nil }

        // Kanali idu uzastopno: kadar0 R,G,B, kadar1 R,G,B, kadar2 R,G,B.
        let channelSize = Self.modelWidth * Self.modelHeight
        let pointer = input.dataPointer.bindMemory(to: Float.self, capacity: input.count)
        for (index, frame) in ring.enumerated() {
            let offset = index * 3 * channelSize
            for pixel in 0..<channelSize {
                pointer[offset + pixel] = frame[pixel * 3]
                pointer[offset + channelSize + pixel] = frame[pixel * 3 + 1]
                pointer[offset + 2 * channelSize + pixel] = frame[pixel * 3 + 2]
            }
        }

        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["frames": input]),
              let output = try? model.prediction(from: provider),
              let heatmaps = output.featureValue(for: "heatmaps")?.multiArrayValue else {
            // Model nije vratio mapu — putanja se nastavlja po brzini.
            guard let tracked = tracker.update(detection: nil) else { return nil }
            return Shape(position: tracked.position, confidence: 0, isPredicted: true)
        }

        let peak = Self.peak(in: heatmaps)
        guard let tracked = tracker.update(detection: peak?.position) else { return nil }
        return Shape(
            position: tracked.position,
            confidence: peak?.confidence ?? 0,
            isPredicted: tracked.isPredicted
        )
    }

    /// Vrh zadnje toplinske mape → pozicija u normaliziranim koordinatama.
    private static func peak(in heatmaps: MLMultiArray) -> (position: CGPoint, confidence: Double)? {
        let shape = heatmaps.shape.map(\.intValue)
        guard shape.count == 4 else { return nil }
        let height = shape[2]
        let width = shape[3]
        let channelSize = width * height
        guard heatmaps.count >= 3 * channelSize else { return nil }

        let pointer = heatmaps.dataPointer.bindMemory(to: Float.self, capacity: heatmaps.count)
        // Zadnji kanal = zadnji kadar.
        let base = 2 * channelSize
        var best: Float = -1
        var bestIndex = 0
        for index in 0..<channelSize where pointer[base + index] > best {
            best = pointer[base + index]
            bestIndex = index
        }
        guard best >= minPeak else { return nil }

        let x = bestIndex % width
        let y = bestIndex / width
        return (
            position: CGPoint(
                x: (Double(x) + 0.5) / Double(width),
                y: (Double(y) + 0.5) / Double(height)
            ),
            confidence: Double(best)
        )
    }

    /// Kadar → RGB 0–1 skaliran na ulaz modela, redak-po-redak.
    ///
    /// Skaliranje ide preko CoreImagea (GPU), jer se 288×512 piksela po kadru
    /// ne smije raditi ručno na video redu.
    private func scaledRGB(from pixelBuffer: CVPixelBuffer) -> [Float]? {
        let width = Self.modelWidth
        let height = Self.modelHeight

        var outBuffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ]
        guard CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, attributes as CFDictionary, &outBuffer
        ) == kCVReturnSuccess, let outBuffer else { return nil }

        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let scaled = image.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / image.extent.width,
            y: CGFloat(height) / image.extent.height
        ))
        context.render(
            scaled,
            to: outBuffer,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        guard CVPixelBufferLockBaseAddress(outBuffer, .readOnly) == kCVReturnSuccess else {
            return nil
        }
        defer { CVPixelBufferUnlockBaseAddress(outBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(outBuffer) else { return nil }

        let stride = CVPixelBufferGetBytesPerRow(outBuffer)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var out = [Float](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            let row = y * stride
            for x in 0..<width {
                let p = row + x * 4
                let offset = (y * width + x) * 3
                // BGRA → RGB, 0–1.
                out[offset] = Float(bytes[p + 2]) / 255
                out[offset + 1] = Float(bytes[p + 1]) / 255
                out[offset + 2] = Float(bytes[p]) / 255
            }
        }
        return out
    }
}
