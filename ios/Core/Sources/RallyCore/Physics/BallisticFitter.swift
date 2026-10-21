import Foundation

/// Jedan luk leta loptice između dva događaja (udarac → skok → udarac).
///
/// Model je balistički: p(t) = p0 + v0·τ + ½·g·τ², gdje je τ = t − tReference.
/// Referentno vrijeme je težište uzoraka (bolja kondicija sustava).
public struct BallisticArc: Equatable, Sendable {

    /// Položaj u trenutku `tReference`.
    public let origin: Vector3

    /// Brzina u trenutku `tReference`.
    public let velocity: Vector3

    /// Gravitacijski vektor (m/s²), u pravilu (0, 0, −9.81).
    public let gravity: Vector3

    /// Vrijeme na koje se odnose `origin` i `velocity`.
    public let tReference: Double

    /// Rezidual fita u metrima.
    public let rms: Double

    public let sampleCount: Int

    /// Vremenski raspon uzoraka koji su ušli u fit.
    public let tRange: ClosedRange<Double>

    public func position(at t: Double) -> Vector3 {
        let tau = t - tReference
        return origin + velocity * tau + gravity * (0.5 * tau * tau)
    }

    public func velocity(at t: Double) -> Vector3 {
        velocity + gravity * (t - tReference)
    }

    public func speed(at t: Double) -> Double { velocity(at: t).length }

    /// Vrijeme i položaj najveće visine (korisno za prikaz putanje).
    public var apexTime: Double {
        guard abs(gravity.z) > 1e-9 else { return tReference }
        return tReference - velocity.z / gravity.z
    }
}

public enum BallisticFitError: Error, Equatable {
    case tooFewSamples(needed: Int, got: Int)
    case singularFit
}

public enum BallisticFitter {

    /// Standardna gravitacija (m/s²).
    public static let standardGravity = Vector3(x: 0, y: 0, z: -9.81)

    /// Fitiraj luk s poznatom gravitacijom.
    ///
    /// Zbog poznatog `g` model je linearan po (p0, v0) nakon što se član s
    /// gravitacijom prebaci na lijevu stranu:
    ///     p(t) − ½·g·τ² = p0 + v0·τ
    /// pa se rješava najmanjim kvadratima, bez iteracija i bez lokalnih minimuma.
    public static func fit(
        samples: [(t: Double, position: Vector3)],
        gravity: Vector3 = standardGravity,
        minimumSamples: Int = 4
    ) throws -> BallisticArc {
        guard samples.count >= minimumSamples else {
            throw BallisticFitError.tooFewSamples(needed: minimumSamples, got: samples.count)
        }

        let times = samples.map(\.t)
        let reference = times.reduce(0, +) / Double(times.count)

        // Dizajn matrica [1, τ] i desna strana p − ½·g·τ² po osi.
        var design = [[Double]]()
        var rhsX = [Double](), rhsY = [Double](), rhsZ = [Double]()
        design.reserveCapacity(samples.count)

        for sample in samples {
            let tau = sample.t - reference
            design.append([1, tau])
            let correction = 0.5 * tau * tau
            rhsX.append(sample.position.x - gravity.x * correction)
            rhsY.append(sample.position.y - gravity.y * correction)
            rhsZ.append(sample.position.z - gravity.z * correction)
        }

        guard let solutionX = try? LinearSolver.solveLeastSquares(design, rhsX),
              let solutionY = try? LinearSolver.solveLeastSquares(design, rhsY),
              let solutionZ = try? LinearSolver.solveLeastSquares(design, rhsZ)
        else {
            throw BallisticFitError.singularFit
        }

        let arc = BallisticArc(
            origin: Vector3(x: solutionX[0], y: solutionY[0], z: solutionZ[0]),
            velocity: Vector3(x: solutionX[1], y: solutionY[1], z: solutionZ[1]),
            gravity: gravity,
            tReference: reference,
            rms: 0,
            sampleCount: samples.count,
            tRange: (times.min() ?? reference)...(times.max() ?? reference)
        )

        // Rezidual nakon fita.
        var sum = 0.0
        for sample in samples {
            let error = arc.position(at: sample.t).distance(to: sample.position)
            sum += error * error
        }
        let rms = (sum / Double(samples.count)).squareRoot()

        return BallisticArc(
            origin: arc.origin,
            velocity: arc.velocity,
            gravity: arc.gravity,
            tReference: arc.tReference,
            rms: rms,
            sampleCount: arc.sampleCount,
            tRange: arc.tRange
        )
    }

    /// Trenutak kad putanja presiječe horizontalnu ravninu z = planeZ.
    ///
    /// Za skok na plohu tražimo silazni presjek (loptica pada), pa `descending`
    /// ostaje uključen. Vraća nil ako presjek ne postoji unutar zadanog prozora.
    public static func crossingTime(
        arc: BallisticArc,
        planeZ: Double,
        within window: ClosedRange<Double>? = nil,
        descending: Bool = true,
        tolerance: Double = 0.05
    ) -> Double? {
        let window = window ?? arc.tRange

        // z(τ) = origin.z + velocity.z·τ + ½·g.z·τ²  →  presjek s planeZ
        let a = 0.5 * arc.gravity.z
        let b = arc.velocity.z
        let c = arc.origin.z - planeZ

        if abs(a) < 1e-12 {
            // Bez gravitacije: linearno.
            guard abs(b) > 1e-12 else { return nil }
            let tau = -c / b
            let t = arc.tReference + tau
            return window.contains(t) ? t : nil
        }

        let discriminant = b * b - 4 * a * c
        guard discriminant >= 0 else { return nil }
        let root = discriminant.squareRoot()
        let candidates = [(-b - root) / (2 * a), (-b + root) / (2 * a)]
            .map { arc.tReference + $0 }
            .filter { window.contains($0) }

        let descendingOnes = candidates.filter { arc.velocity(at: $0).z < 0 }
        let ascendingOnes = candidates.filter { arc.velocity(at: $0).z >= 0 }

        let pool = descending ? descendingOnes : ascendingOnes
        guard let best = pool.min(by: { abs($0 - window.lowerBound) < abs($1 - window.lowerBound) }) else {
            // Dopusti malu toleranciju izvan prozora: skok je često točno na
            // granici segmenta, pa strogo rezanje gubi događaj.
            let relaxed = window.lowerBound - tolerance...window.upperBound + tolerance
            let relaxedCandidates = [(-b - root) / (2 * a), (-b + root) / (2 * a)]
                .map { arc.tReference + $0 }
                .filter { relaxed.contains($0) }
                .filter { descending ? arc.velocity(at: $0).z < 0 : arc.velocity(at: $0).z >= 0 }
            return relaxedCandidates.min(by: { abs($0 - window.lowerBound) < abs($1 - window.lowerBound) })
        }
        return best
    }

    /// Presjek putanje s vertikalnom ravninom x = planeX (ravnina mreže je x = 0,
    /// a kraj ploče je x = ±1.37). Vraća nil ako presjek ne postoji.
    public static func crossingTimeX(
        arc: BallisticArc,
        planeX: Double,
        within window: ClosedRange<Double>? = nil
    ) -> Double? {
        let window = window ?? arc.tRange
        let a = 0.5 * arc.gravity.x
        let b = arc.velocity.x
        let c = arc.origin.x - planeX

        if abs(a) < 1e-12 {
            guard abs(b) > 1e-12 else { return nil }
            let t = arc.tReference - c / b
            return window.contains(t) ? t : nil
        }
        let discriminant = b * b - 4 * a * c
        guard discriminant >= 0 else { return nil }
        let root = discriminant.squareRoot()
        let candidates = [(-b - root) / (2 * a), (-b + root) / (2 * a)]
            .map { arc.tReference + $0 }
            .filter { window.contains($0) }
        return candidates.min { abs($0 - window.lowerBound) < abs($1 - window.lowerBound) }
    }
}
