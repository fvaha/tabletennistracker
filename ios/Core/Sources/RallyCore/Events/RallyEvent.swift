import Foundation

/// Strana stola. `near` = strana bliža kameri (negativan Y), `far` = suprotna.
public enum TableSide: String, Equatable, Sendable {
    case near
    case far

    public var opposite: TableSide { self == .near ? .far : .near }

    /// Strana na kojoj se nalazi zadana točka (x je duža os).
    public static func of(_ point: Vector3) -> TableSide {
        point.x < 0 ? .near : .far
    }
}

/// Igrač = strana stola na kojoj stoji.
public typealias Player = TableSide

/// Događaj u rallyju, s vremenom i pouzdanošću.
public enum EventKind: Equatable, Sendable {
    /// Reket je udario lopticu.
    case stroke(side: TableSide)
    /// Loptica je dodirnula plohu stola (ili nešto izvan nje).
    case bounce(side: TableSide, onTable: Bool, position: Vector3)
    /// Loptica je dodirnula mrežu.
    case netHit(height: Double)
    /// Loptica je napustila igru (pala s stola ili prošla kraj).
    case ballLeftPlay
}

public struct RallyEvent: Equatable, Sendable {

    public let kind: EventKind

    /// Vrijeme u sekundama od početka snimke.
    public let time: Double

    /// Frame na kojem je događaj prepoznat (za prikaz dokaza).
    public let frameIndex: Int

    /// Pouzdanost 0–1. Sve ispod 0,8 traži ljudsku potvrdu.
    public let confidence: Double

    public init(kind: EventKind, time: Double, frameIndex: Int, confidence: Double) {
        self.kind = kind
        self.time = time
        self.frameIndex = frameIndex
        self.confidence = min(1, max(0, confidence))
    }

    public var isBounce: Bool {
        if case .bounce = kind { return true }
        return false
    }

    public var isStroke: Bool {
        if case .stroke = kind { return true }
        return false
    }

    public var isNetHit: Bool {
        if case .netHit = kind { return true }
        return false
    }

    public var bounceSide: TableSide? {
        if case .bounce(let side, _, _) = kind { return side }
        return nil
    }

    public var isBounceOnTable: Bool {
        if case .bounce(_, let onTable, _) = kind { return onTable }
        return false
    }

    public var description: String {
        switch kind {
        case .stroke(let side):
            return "udarac (\(side.rawValue))"
        case .bounce(let side, let onTable, let position):
            return String(format: "skok (%@%@ x=%.2f y=%.2f)", side.rawValue, onTable ? "" : " IZVAN STOLA", position.x, position.y)
        case .netHit(let height):
            return String(format: "mreža (h=%.3f m)", height)
        case .ballLeftPlay:
            return "loptica izvan igre"
        }
    }
}
