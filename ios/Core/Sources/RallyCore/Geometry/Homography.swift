import Foundation

/// Homografija: projektivna transformacija ravnine u ravninu.
///
/// Koristi se za prvi, najgrublji korak kalibracije: 4 kuta ploče u slici →
/// 4 kuta ploče u metrima. Time odmah dobijemo metričke koordinate na ravnini
/// stola, a to je dovoljno za mjesto skoka i za inicijalizaciju fita kamere.
public struct Homography: Equatable, Sendable {

    public let matrix: Matrix3

    public init(matrix: Matrix3) {
        self.matrix = matrix
    }

    /// Homografija iz 4 para korespondencija (DLT).
    ///
    /// Postavlja i rješava 8×8 sustav: za svaki par (x,y) → (u,v) vrijedi
    ///   u = (h0·x + h1·y + h2) / (h6·x + h7·y + 1)
    ///   v = (h3·x + h4·y + h5) / (h6·x + h7·y + 1)
    /// što daje dvije linearne jednadžbe po paru.
    public static func fromFourPoints(source: [Vector2], destination: [Vector2]) -> Homography? {
        guard source.count == 4, destination.count == 4 else { return nil }

        var a = [[Double]]()
        var b = [Double]()

        for index in 0..<4 {
            let s = source[index]
            let d = destination[index]
            a.append([s.x, s.y, 1, 0, 0, 0, -s.x * d.x, -s.y * d.x])
            b.append(d.x)
            a.append([0, 0, 0, s.x, s.y, 1, -s.x * d.y, -s.y * d.y])
            b.append(d.y)
        }

        guard let h = try? LinearSolver.solve(a, b) else { return nil }
        return Homography(matrix: Matrix3(values: [
            h[0], h[1], h[2],
            h[3], h[4], h[5],
            h[6], h[7], 1
        ]))
    }

    /// Preslikaj točku. Vraća nil ako je točka na beskonačnosti (w ≈ 0).
    public func apply(to point: Vector2) -> Vector2? {
        let w = matrix[2, 0] * point.x + matrix[2, 1] * point.y + matrix[2, 2]
        guard abs(w) > 1e-12 else { return nil }
        let u = matrix[0, 0] * point.x + matrix[0, 1] * point.y + matrix[0, 2]
        let v = matrix[1, 0] * point.x + matrix[1, 1] * point.y + matrix[1, 2]
        return Vector2(x: u / w, y: v / w)
    }

    public func inverted() -> Homography? {
        guard let inverse = matrix.inverted() else { return nil }
        return Homography(matrix: inverse)
    }

    /// Lokalno mjerilo u pikselima po metru u okolini točke. Koristi se za
    /// brzu provjeru je li kalibracija razumna (npr. "1 m ≈ 300 px").
    public func pixelsPerMeter(at point: Vector2) -> Double? {
        guard let origin = apply(to: point) else { return nil }
        guard let shifted = apply(to: Vector2(x: point.x + 1, y: point.y)) else { return nil }
        return origin.distance(to: shifted)
    }
}
