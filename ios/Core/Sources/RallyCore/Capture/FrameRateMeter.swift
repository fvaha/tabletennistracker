import Foundation

/// Snimak stanja frame ratea u tekućem prozoru.
public struct FrameRateSample: Equatable, Sendable {

    /// Izmjereni frame rate u tekućem prozoru (0 dok nema 2 framea).
    public let fps: Double

    /// Broj frameova u prozoru.
    public let frames: Int

    /// Ukupno izgubljenih frameova od zadnjeg reset-a.
    public let droppedFrames: Int

    /// Stvarna širina prozora u sekundama.
    public let windowSeconds: Double

    public var isUsable: Bool { frames >= 2 && windowSeconds > 0 }
}

public enum CaptureWarningKind: Equatable, Sendable {
    /// Stvarni fps je pao ispod prihvatljive granice.
    case lowFrameRate
    /// Previše preskočenih frameova.
    case droppedFrames
}

public struct CaptureWarning: Equatable, Sendable {
    public let kind: CaptureWarningKind
    public let detail: String
}

/// Mjeri stvarni frame rate iz timestampova frameova i prijavljuje odstupanja.
///
/// Zašto postoji: na 240 fps uređaj se pregrije i tiho padne na 120 fps.
/// Kad se to dogodi, cijela analiza brzine postaje besmislena — pa pad
/// mora biti vidljiv u UI-u, a ne zakopan u logu.
public final class FrameRateMeter {

    public let nominalFrameRate: Double

    private let window: Double
    private let dropFactor: Double
    private let minAcceptableFraction: Double
    private let maxDropRatio: Double

    private var timestamps: [Double] = []
    private var totalFrames = 0
    private var dropped = 0

    /// - Parameters:
    ///   - nominalFrameRate: frame rate koji smo tražili (npr. 240).
    ///   - window: duljina kliznog prozora za mjerenje, u sekundama.
    ///   - dropFactor: razmak veći od `dropFactor / nominal` računa se kao drop.
    ///   - minAcceptableFraction: ispod kojeg se dijela nominalnog fps-a javlja upozorenje.
    ///   - maxDropRatio: najveći dopušteni udio izgubljenih frameova.
    public init(
        nominalFrameRate: Double = 240,
        window: Double = 1.0,
        dropFactor: Double = 1.5,
        minAcceptableFraction: Double = 0.96,
        maxDropRatio: Double = 0.01
    ) {
        precondition(nominalFrameRate > 0)
        precondition(window > 0)
        self.nominalFrameRate = nominalFrameRate
        self.window = window
        self.dropFactor = dropFactor
        self.minAcceptableFraction = minAcceptableFraction
        self.maxDropRatio = maxDropRatio
    }

    /// Zabilježi frame. `timestamp` je u sekundama (monotono rastući).
    public func record(timestamp: Double) {
        if let last = timestamps.last {
            let dt = timestamp - last
            if dt > dropFactor / nominalFrameRate {
                let expected = Int((dt * nominalFrameRate).rounded())
                dropped += max(0, expected - 1)
            }
        }
        timestamps.append(timestamp)
        totalFrames += 1
        prune(before: timestamp - window)
    }

    public var sample: FrameRateSample {
        guard let first = timestamps.first,
              let last = timestamps.last,
              timestamps.count >= 2,
              last > first
        else {
            return FrameRateSample(fps: 0, frames: timestamps.count, droppedFrames: dropped, windowSeconds: 0)
        }
        let span = last - first
        return FrameRateSample(
            fps: Double(timestamps.count - 1) / span,
            frames: timestamps.count,
            droppedFrames: dropped,
            windowSeconds: span
        )
    }

    /// Upozorenja koja UI mora prikazati. Prazna lista = sve u redu.
    public var warnings: [CaptureWarning] {
        let s = sample
        guard s.isUsable else { return [] }

        var result: [CaptureWarning] = []

        let floor = nominalFrameRate * minAcceptableFraction
        if s.fps < floor {
            result.append(CaptureWarning(
                kind: .lowFrameRate,
                detail: String(format: "izmjereno %.0f fps, očekivano %.0f fps", s.fps, nominalFrameRate)
            ))
        }

        let denominator = Double(totalFrames + dropped)
        if denominator > 0, Double(dropped) / denominator > maxDropRatio {
            result.append(CaptureWarning(
                kind: .droppedFrames,
                detail: "\(dropped) izgubljenih frameova od \(totalFrames + dropped)"
            ))
        }

        return result
    }

    public func reset() {
        timestamps.removeAll(keepingCapacity: true)
        totalFrames = 0
        dropped = 0
    }

    private func prune(before cutoff: Double) {
        guard let firstKept = timestamps.firstIndex(where: { $0 >= cutoff }), firstKept > 0 else { return }
        timestamps.removeFirst(firstKept)
    }
}
