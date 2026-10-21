import Foundation

/// 3×3 matrica, red-po-red (row-major) u ravnom polju od 9 elemenata.
public struct Matrix3: Equatable, Sendable {

    /// Red-po-red: [m00, m01, m02, m10, m11, m12, m20, m21, m22]
    public private(set) var values: [Double]

    public init(values: [Double]) {
        precondition(values.count == 9, "Matrix3 traži točno 9 elemenata")
        self.values = values
    }

    public init(rows: [[Double]]) {
        precondition(rows.count == 3 && rows.allSatisfy { $0.count == 3 })
        self.values = rows.flatMap { $0 }
    }

    public static let identity = Matrix3(values: [1, 0, 0, 0, 1, 0, 0, 0, 1])

    public subscript(row: Int, column: Int) -> Double {
        get { values[row * 3 + column] }
        set { values[row * 3 + column] = newValue }
    }

    public func row(_ index: Int) -> [Double] {
        [self[index, 0], self[index, 1], self[index, 2]]
    }

    public static func * (a: Matrix3, b: Matrix3) -> Matrix3 {
        var out = [Double](repeating: 0, count: 9)
        for row in 0..<3 {
            for column in 0..<3 {
                var sum = 0.0
                for k in 0..<3 { sum += a[row, k] * b[k, column] }
                out[row * 3 + column] = sum
            }
        }
        return Matrix3(values: out)
    }

    /// Množenje matricom na vektor s homogenom koordinatom (w = 1).
    public func transform(point: Vector3) -> Vector3 {
        Vector3(
            x: self[0, 0] * point.x + self[0, 1] * point.y + self[0, 2] * point.z,
            y: self[1, 0] * point.x + self[1, 1] * point.y + self[1, 2] * point.z,
            z: self[2, 0] * point.x + self[2, 1] * point.y + self[2, 2] * point.z
        )
    }

    /// Rotacija bez translacije.
    public func rotate(vector: Vector3) -> Vector3 { transform(point: vector) }

    /// Transponirana matrica (za rotacije = inverz).
    public func transposed() -> Matrix3 {
        Matrix3(rows: [
            [self[0, 0], self[1, 0], self[2, 0]],
            [self[0, 1], self[1, 1], self[2, 1]],
            [self[0, 2], self[1, 2], self[2, 2]]
        ])
    }

    public var determinant: Double {
        self[0, 0] * (self[1, 1] * self[2, 2] - self[1, 2] * self[2, 1])
            - self[0, 1] * (self[1, 0] * self[2, 2] - self[1, 2] * self[2, 0])
            + self[0, 2] * (self[1, 0] * self[2, 1] - self[1, 1] * self[2, 0])
    }

    public func inverted() -> Matrix3? {
        let det = determinant
        guard abs(det) > 1e-12 else { return nil }
        let cofactors = [
            self[1, 1] * self[2, 2] - self[1, 2] * self[2, 1],
            self[0, 2] * self[2, 1] - self[0, 1] * self[2, 2],
            self[0, 1] * self[1, 2] - self[0, 2] * self[1, 1],
            self[1, 2] * self[2, 0] - self[1, 0] * self[2, 2],
            self[0, 0] * self[2, 2] - self[0, 2] * self[2, 0],
            self[0, 2] * self[1, 0] - self[0, 0] * self[1, 2],
            self[1, 0] * self[2, 1] - self[1, 1] * self[2, 0],
            self[0, 1] * self[2, 0] - self[0, 0] * self[2, 1],
            self[0, 0] * self[1, 1] - self[0, 1] * self[1, 0]
        ]
        return Matrix3(values: cofactors.map { $0 / det })
    }

    /// Rotacija oko X osi (pitch).
    public static func rotationX(_ angle: Double) -> Matrix3 {
        let c = cos(angle), s = sin(angle)
        return Matrix3(values: [1, 0, 0, 0, c, -s, 0, s, c])
    }

    /// Rotacija oko Y osi (yaw).
    public static func rotationY(_ angle: Double) -> Matrix3 {
        let c = cos(angle), s = sin(angle)
        return Matrix3(values: [c, 0, s, 0, 1, 0, -s, 0, c])
    }

    /// Rotacija oko Z osi (roll).
    public static func rotationZ(_ angle: Double) -> Matrix3 {
        let c = cos(angle), s = sin(angle)
        return Matrix3(values: [c, -s, 0, s, c, 0, 0, 0, 1])
    }
}
