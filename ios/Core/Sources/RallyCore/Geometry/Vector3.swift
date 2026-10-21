import Foundation

/// 3D vektor u metrima. Konvencija svijeta stola:
///   X = duža os stola (2.74 m), Y = kraća os (1.525 m), Z = visina.
/// Za mjerenja iznad ploče koristi Z u odnosu na površinu ploče.
public struct Vector3: Equatable, Sendable {

    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vector3(x: 0, y: 0, z: 0)

    public static func + (a: Vector3, b: Vector3) -> Vector3 {
        Vector3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z)
    }

    public static func - (a: Vector3, b: Vector3) -> Vector3 {
        Vector3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z)
    }

    public static func * (a: Vector3, s: Double) -> Vector3 {
        Vector3(x: a.x * s, y: a.y * s, z: a.z * s)
    }

    public static func * (s: Double, a: Vector3) -> Vector3 { a * s }

    public static func / (a: Vector3, s: Double) -> Vector3 {
        Vector3(x: a.x / s, y: a.y / s, z: a.z / s)
    }

    public func dot(_ other: Vector3) -> Double {
        x * other.x + y * other.y + z * other.z
    }

    public func cross(_ other: Vector3) -> Vector3 {
        Vector3(
            x: y * other.z - z * other.y,
            y: z * other.x - x * other.z,
            z: x * other.y - y * other.x
        )
    }

    public var length: Double { (x * x + y * y + z * z).squareRoot() }

    public func normalized() -> Vector3 {
        let length = self.length
        guard length > 0 else { return .zero }
        return self / length
    }

    public func distance(to other: Vector3) -> Double { (self - other).length }

    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
}
