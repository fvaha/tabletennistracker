import Foundation

/// Značajka stola s poznatim položajem u metrima — kalibracijski objekt.
///
/// Stol je savršen kalibracijski objekt: dimenzije su propisane (2.74 × 1.525 m,
/// visina 0.76 m, mreža 0.1525 m) i nalazi se u svakom kadru. Zato nam ne treba
/// šahovska ploča — korisnik samo označi 4 kuta i vrhove mreže.
public struct TableFeature: Equatable, Sendable {

    public enum Kind: String, Sendable, Equatable {
        case nearLeftCorner
        case nearRightCorner
        case farLeftCorner
        case farRightCorner
        case netTopNear
        case netTopFar
        case netBaseNear
        case netBaseFar
    }

    public let kind: Kind
    public let world: Vector3

    public var name: String { kind.rawValue }
}

public enum TableGeometry {

    /// Četiri kuta ploče, u smjeru kazaljke na satu gledano odozgo.
    /// "near" = bliži rub (negativan Y), "left" = negativan X.
    public static func corners() -> [TableFeature] {
        [
            TableFeature(kind: .nearLeftCorner, world: Vector3(x: -TableModel.halfLength, y: -TableModel.halfWidth, z: 0)),
            TableFeature(kind: .nearRightCorner, world: Vector3(x: TableModel.halfLength, y: -TableModel.halfWidth, z: 0)),
            TableFeature(kind: .farLeftCorner, world: Vector3(x: -TableModel.halfLength, y: TableModel.halfWidth, z: 0)),
            TableFeature(kind: .farRightCorner, world: Vector3(x: TableModel.halfLength, y: TableModel.halfWidth, z: 0))
        ]
    }

    /// Vrhovi mreže na rubovima ploče — najbolji dubinski oslonac u kadru
    /// jer su jedini poznati objekti koji nisu u ravnini ploče.
    public static func netTops() -> [TableFeature] {
        [
            TableFeature(kind: .netTopNear, world: Vector3(x: 0, y: -TableModel.halfWidth, z: TableModel.netHeight)),
            TableFeature(kind: .netTopFar, world: Vector3(x: 0, y: TableModel.halfWidth, z: TableModel.netHeight))
        ]
    }

    /// Točke gdje mreža siječe plohu ploče (rubovi mreže uz plohu).
    public static func netBases() -> [TableFeature] {
        [
            TableFeature(kind: .netBaseNear, world: Vector3(x: 0, y: -TableModel.halfWidth, z: 0)),
            TableFeature(kind: .netBaseFar, world: Vector3(x: 0, y: TableModel.halfWidth, z: 0))
        ]
    }

    /// Preporučeni set za kalibraciju: 4 kuta + 2 vrha mreže (6 točaka = 12 jednadžbi).
    public static func calibrationFeatures() -> [TableFeature] {
        corners() + netTops()
    }

    /// Redoslijed kojim UI traži od korisnika da tapne točke.
    public static let tapOrder: [TableFeature.Kind] = [
        .nearLeftCorner, .nearRightCorner, .farRightCorner, .farLeftCorner,
        .netTopNear, .netTopFar
    ]

    /// Je li zadana svjetska točka unutar tlocrta ploče.
    public static func isOnTable(_ point: Vector3) -> Bool {
        TableModel.containsOnSurface(x: point.x, y: point.y)
    }
}
