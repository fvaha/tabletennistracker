import Foundation

/// 2D točka / vektor. Namjerno vlastiti tip umjesto CGPoint da jezgro ostane
/// neovisno o grafičkim frameworkima i da se ponašanje može testirati.
public struct Vector2: Equatable, Sendable {

    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vector2(x: 0, y: 0)

    public static func + (a: Vector2, b: Vector2) -> Vector2 { Vector2(x: a.x + b.x, y: a.y + b.y) }
    public static func - (a: Vector2, b: Vector2) -> Vector2 { Vector2(x: a.x - b.x, y: a.y - b.y) }
    public static func * (a: Vector2, s: Double) -> Vector2 { Vector2(x: a.x * s, y: a.y * s) }
    public static func * (s: Double, a: Vector2) -> Vector2 { a * s }

    public var length: Double { (x * x + y * y).squareRoot() }

    public func distance(to other: Vector2) -> Double { (self - other).length }

    public var isFinite: Bool { x.isFinite && y.isFinite }
}
