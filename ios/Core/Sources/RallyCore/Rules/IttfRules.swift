import Foundation

/// Stanje rezultata po ITTF pravilima za igru na 11 poena.
public struct ScoreState: Equatable, Sendable {

    /// Poeni u tekućoj igri.
    public var near: Int
    public var far: Int

    /// Tko servira sljedeći.
    public var server: Player

    /// Dobivene igre.
    public var gamesNear: Int
    public var gamesFar: Int

    /// Indeks igre (0 = prva).
    public var gameIndex: Int

    /// Najbolji od `bestOf` igara (5 ili 7).
    public let bestOf: Int

    /// Tko je prvi servirao u tekućoj igri.
    public var initialServer: Player

    /// Je li završena promjena strana u tekućoj igri.
    public var endsChangedThisGame: Bool

    public init(
        near: Int = 0,
        far: Int = 0,
        initialServer: Player = .near,
        bestOf: Int = 5
    ) {
        self.near = near
        self.far = far
        self.server = initialServer
        self.gamesNear = 0
        self.gamesFar = 0
        self.gameIndex = 0
        self.bestOf = bestOf
        self.initialServer = initialServer
        self.endsChangedThisGame = false
    }

    public var pointsInGame: Int { near + far }

    /// Igre potrebne za pobjedu u meču.
    public var gamesToWinMatch: Int { bestOf / 2 + 1 }

    public var gameWinner: Player? {
        IttfRules.gameWinner(near: near, far: far)
    }

    public var matchWinner: Player? {
        if gamesNear >= gamesToWinMatch { return .near }
        if gamesFar >= gamesToWinMatch { return .far }
        return nil
    }

    /// Je li ovo odlučujuća igra u meču.
    public var isDecidingGame: Bool {
        gamesNear == gamesToWinMatch - 1 && gamesFar == gamesToWinMatch - 1
    }

    public var scoreLine: String { "\(near)-\(far)" }

    public var gamesLine: String { "\(gamesNear)-\(gamesFar) (igra \(gameIndex + 1))" }
}

/// ITTF pravila za igru na 11 poena.
///
/// Pokriveno testovima 100%: pogrešno dosuđen servis ili zamijenjena strana su
/// greške koje igrači odmah primijete, i koje unište povjerenje u aplikaciju.
public enum IttfRules {

    /// Broj poena za dobiti igru.
    public static let pointsToWin = 11

    /// Razlika potrebna za pobjedu kad je 10-10.
    public static let requiredLead = 2

    /// Poeni nakon kojih se mijenja server.
    public static let serveRotation = 2

    /// Poeni kod kojih se mijenjaju strane (prvi igrač do 5).
    public static let endsChangePoint = 5

    /// Je li igra dobivena.
    public static func gameWinner(near: Int, far: Int) -> Player? {
        if near >= pointsToWin && near - far >= requiredLead { return .near }
        if far >= pointsToWin && far - near >= requiredLead { return .far }
        return nil
    }

    /// Je li 10-10 ili više (naizmjence svaki poen).
    public static func isDeuce(near: Int, far: Int) -> Bool {
        near >= pointsToWin - 1 && far >= pointsToWin - 1
    }

    /// Tko servira za poen s rednim brojem `pointIndex` (0-based) u igri.
    ///
    /// Pravilo: prvi server servira 2 poena, pa drugi 2, i tako dalje; kad je
    /// 10-10 (odnosno 10-10 pa nadalje), servis se mijenja svaki poen.
    public static func server(
        forPointIndex pointIndex: Int,
        initialServer: Player,
        nearScore: Int,
        farScore: Int
    ) -> Player {
        if isDeuce(near: nearScore, far: farScore) {
            // Naizmjence svaki poen; parnost određuje ukupan broj poena.
            let total = nearScore + farScore
            return total % 2 == 0 ? initialServer : initialServer.opposite
        }
        let block = pointIndex / serveRotation
        return block % 2 == 0 ? initialServer : initialServer.opposite
    }

    /// Tko servira u sljedećoj igri: primatelj je servirao prvi u prethodnoj.
    public static func firstServerOfNextGame(previousInitialServer: Player) -> Player {
        previousInitialServer.opposite
    }

    /// Primijeni osvojeni poen i vrati novo stanje.
    public static func apply(point winner: Player, to state: ScoreState) -> ScoreState {
        var next = state
        switch winner {
        case .near: next.near += 1
        case .far: next.far += 1
        }

        // Završena igra?
        if let gameWinner = gameWinner(near: next.near, far: next.far) {
            switch gameWinner {
            case .near: next.gamesNear += 1
            case .far: next.gamesFar += 1
            }
            // U novoj igri prvi servira onaj koji je u prethodnoj primao.
            next.initialServer = state.initialServer.opposite
            next.server = next.initialServer
            next.gameIndex += 1
            next.near = 0
            next.far = 0
            next.endsChangedThisGame = false
            return next
        }

        // Server za sljedeći poen.
        next.server = server(
            forPointIndex: next.near + next.far,
            initialServer: state.initialServer,
            nearScore: next.near,
            farScore: next.far
        )
        return next
    }

    /// Trebaju li se igrači zamijeniti stranama pri ovom rezultatu.
    public static func shouldChangeEnds(state: ScoreState) -> Bool {
        guard !state.endsChangedThisGame else { return false }
        // Promjena je kad prvi igrač dođe do 5 poena, tj. kad je ukupno 5.
        return state.pointsInGame == endsChangePoint
    }

    /// Zabilježi da su strane promijenjene (da se ne mijenjaju dvaput).
    public static func markEndsChanged(_ state: ScoreState) -> ScoreState {
        var next = state
        next.endsChangedThisGame = true
        return next
    }

    /// Servis za let (mreža pa legalno) se ponavlja i ne mijenja stanje.
    public static func isLet(events: [RallyEvent]) -> Bool {
        guard events.contains(where: \.isNetHit) else { return false }
        let netHitIndex = events.firstIndex(where: \.isNetHit) ?? 0
        // Nakon mreže loptica je morala skočiti na protivnikovoj strani.
        return events[(netHitIndex + 1)...].contains { $0.isBounce && $0.isBounceOnTable }
    }
}
