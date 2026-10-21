import Foundation
import RallyCore

/// Živo dosuđivanje poena i rezultat.
///
/// Spaja žive skokove (strana iz `netX` kalibracije) s gotovim rules engineom
/// (`IttfRules`, `ScoreState`). Automatski otkriva najpouzdaniji završetak —
/// **dvostruki skok na istoj strani** — a sve ostalo (mreža, aut, igrač) se
/// dosuđuje gumbom. To je namjerno: čista inferencija poena iz događaja nije
/// dovoljno pouzdana ni kod TTNet-a, koji zato čita semafor.
final class LivePointEngine: @unchecked Sendable {

    struct PointUpdate: Equatable, Sendable {
        var winner: Player
        var reason: String
        var score: ScoreState
    }

    private let lock = NSLock()
    private var score = ScoreState(near: 0, far: 0)
    /// Strane zadnjih skokova (za detekciju dvostrukog skoka).
    private var recentSides: [TableSide] = []
    private var netX: Double?

    /// Postavi x-poziciju mreže (iz kalibracije). nil = nema mreže → bez automata.
    func setNetX(_ x: Double?) {
        lock.lock()
        defer { lock.unlock() }
        netX = x
    }

    var scoreSnapshot: ScoreState {
        lock.lock()
        defer { lock.unlock() }
        return score
    }

    /// Novi skok loptice (normalizirani x). Vraća poen ako je detektiran
    /// dvostruki skok (dva skoka zaredom na istoj strani).
    @discardableResult
    func onBounce(normalizedX: Double) -> PointUpdate? {
        lock.lock()
        defer { lock.unlock() }

        guard let netX else { return nil }
        let side: TableSide = normalizedX < netX ? .near : .far
        recentSides.append(side)
        if recentSides.count > 4 { recentSides.removeFirst(recentSides.count - 4) }

        guard recentSides.count >= 2 else { return nil }
        let last = recentSides[recentSides.count - 1]
        let previous = recentSides[recentSides.count - 2]
        guard last == previous else { return nil }

        // Dva skoka na istoj strani = igrač nije vratio → poen za suprotnu.
        let winner = last.opposite
        score = IttfRules.apply(point: winner, to: score)
        recentSides.removeAll()
        return PointUpdate(winner: winner, reason: "dvostruki skok", score: score)
    }

    /// Ručno dosuđen poen (mreža, aut, igrač — sve što automat ne pokrije).
    @discardableResult
    func manualPoint(_ winner: Player) -> ScoreState {
        lock.lock()
        defer { lock.unlock() }
        score = IttfRules.apply(point: winner, to: score)
        recentSides.removeAll()
        return score
    }

    /// Resetiraj cijeli meč (0-0, prva igra).
    func reset() {
        lock.lock()
        defer { lock.unlock() }
        score = ScoreState(near: 0, far: 0)
        recentSides.removeAll()
    }
}
