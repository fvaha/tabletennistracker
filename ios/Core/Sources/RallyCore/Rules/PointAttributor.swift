import Foundation

/// Razlog odluke. Svaka odluka mora imati razlog koji korisnik može provjeriti
/// na frameovima-dokazu — inače je aplikacija crna kutija kojoj se ne vjeruje.
public enum PointReason: String, Equatable, Sendable {

    /// Servis nije prvo skočio na serviserovoj strani.
    case serveNoBounceOwn

    /// Servis je dodirnuo mrežu, ali je ipak pao legalno → servis se ponavlja.
    case letNetServe

    /// Servis je dodirnuo mrežu i nije pao legalno.
    case faultNetServe

    /// Loptica je dva puta skočila na istoj strani.
    case doubleBounce

    /// Loptica nije pala na protivnikovu stranu (izvan stola ili s stola).
    case ballOutNoBounce

    /// Return je dodirnuo mrežu i nije prešao.
    case faultNetReturn

    /// Nema returna nakon legalnog skoka.
    case noReturnTimeout

    /// Loptica je dodirnula igrača ili opremu.
    case ballTouchesPlayer

    /// Sekvenca događaja nije dovoljna za odluku — traži se čovjek.
    case undetermined

    public var description: String {
        switch self {
        case .serveNoBounceOwn: return "servis nije skočio na vlastitoj strani"
        case .letNetServe: return "servis kroz mrežu — ponavlja se"
        case .faultNetServe: return "servis u mrežu"
        case .doubleBounce: return "dvostruki skok"
        case .ballOutNoBounce: return "loptica izvan stola"
        case .faultNetReturn: return "return u mrežu"
        case .noReturnTimeout: return "nema returna"
        case .ballTouchesPlayer: return "loptica je dodirnula igrača"
        case .undetermined: return "nedovoljno podataka za odluku"
        }
    }
}

public struct PointDecision: Equatable, Sendable {

    /// `nil` znači da se ne dosuđuje poen (let) ili da odluka nije donesena.
    public let winner: Player?

    public let reason: PointReason

    /// Pouzdanost odluke 0–1 (najmanja pouzdanost događaja na kojima počiva).
    public let confidence: Double

    /// Frameovi za prikaz dokaza.
    public let evidenceFrames: [Int]

    /// Je li servis za ponavljanje (let).
    public let isLet: Bool

    /// Mora li čovjek potvrditi odluku.
    public var needsReview: Bool {
        winner == nil && !isLet || confidence < 0.8 || reason == .undetermined
    }

    public var summary: String {
        if isLet {
            return "LET — \(reason.description) (\(Int(confidence * 100))%)"
        }
        guard let winner else {
            return "BEZ ODLUKE — \(reason.description) (za provjeru)"
        }
        return "poen za \(winner.rawValue) — \(reason.description) (\(Int(confidence * 100))%)"
    }
}

public struct RallyInput: Equatable, Sendable {

    /// Tko servira ovaj rally.
    public let server: Player

    /// Događaji sortirani po vremenu.
    public let events: [RallyEvent]

    public init(server: Player, events: [RallyEvent]) {
        self.server = server
        self.events = events.sorted { $0.time < $1.time }
    }
}

/// Dosuđivanje poena iz sekvence događaja.
///
/// Namjerno deterministički i objašnjivo: nigdje nema "modela koji je naučio".
/// Ako sekvenca nije dovoljna, odluka je `undetermined` i ide čovjeku.
public enum PointAttributor {

    public static func decide(rally: RallyInput) -> PointDecision {
        let events = rally.events
        guard !events.isEmpty else {
            return PointDecision(winner: nil, reason: .undetermined, confidence: 0, evidenceFrames: [], isLet: false)
        }

        let receiver = rally.server.opposite

        // MARK: Faza servisa
        //
        // Granica servisa je drugi skok. Skokovi prije toga su servisni; nakon
        // toga je rally. Ovo je bitno jer mreža na servisu i mreža u rallyju
        // imaju različita pravila.

        let bounceIndices = events.enumerated().filter { $0.element.isBounce }.map(\.offset)
        let secondBounceIndex = bounceIndices.count >= 2 ? bounceIndices[1] : Int.max

        // Servis kroz mrežu: let ako je nakon toga loptica pala legalno na
        // protivnikovu stranu, inače greška.
        if let netIndex = events.firstIndex(where: \.isNetHit), netIndex < secondBounceIndex {
            let afterNet = events[(netIndex + 1)...]
            let landedLegally = afterNet.contains {
                $0.isBounce && $0.isBounceOnTable && $0.bounceSide == receiver
            }
            let involved = Array(events.prefix(netIndex + 1))
            return PointDecision(
                winner: landedLegally ? nil : receiver,
                reason: landedLegally ? .letNetServe : .faultNetServe,
                confidence: confidence(involved),
                evidenceFrames: involved.map(\.frameIndex),
                isLet: landedLegally
            )
        }

        // Servis nije dovršen (nema drugog skoka): ako je loptica prvo skočila
        // na krivoj strani — greška; inače nedovoljno za odluku.
        guard bounceIndices.count >= 2 else {
            if let firstBounce = events.first(where: \.isBounce),
               firstBounce.bounceSide != rally.server || !firstBounce.isBounceOnTable {
                return PointDecision(
                    winner: receiver, reason: .serveNoBounceOwn,
                    confidence: confidence([firstBounce]),
                    evidenceFrames: [firstBounce.frameIndex],
                    isLet: false
                )
            }
            return PointDecision(
                winner: nil, reason: .undetermined,
                confidence: confidence(events),
                evidenceFrames: events.map(\.frameIndex),
                isLet: false
            )
        }

        let firstBounce = events[bounceIndices[0]]
        let secondBounce = events[bounceIndices[1]]

        // Servis u singlu: prvi skok na serviserovoj strani, drugi na protivnikovoj.
        if firstBounce.bounceSide != rally.server || !firstBounce.isBounceOnTable {
            return PointDecision(
                winner: receiver, reason: .serveNoBounceOwn,
                confidence: confidence([firstBounce]),
                evidenceFrames: [firstBounce.frameIndex],
                isLet: false
            )
        }
        if secondBounce.bounceSide != receiver || !secondBounce.isBounceOnTable {
            return PointDecision(
                winner: receiver, reason: .serveNoBounceOwn,
                confidence: confidence([firstBounce, secondBounce]),
                evidenceFrames: [firstBounce.frameIndex, secondBounce.frameIndex],
                isLet: false
            )
        }

        // MARK: Faza rallyja
        //
        // Nakon legalnog servisa loptica je na protivnikovoj strani i return
        // se očekuje — to je početno stanje rallyja.

        var lastStriker: Player = rally.server
        var bouncesOnLastReceiverSide = 0
        var awaitingReturn = true
        var consideredEvents = [firstBounce, secondBounce]
        var netHitSinceStroke: RallyEvent?

        for event in events[(secondBounceIndex + 1)...] {
            consideredEvents.append(event)

            switch event.kind {
            case .stroke(let side):
                lastStriker = side
                bouncesOnLastReceiverSide = 0
                awaitingReturn = false
                netHitSinceStroke = nil

            case .bounce(let side, let onTable, _):
                if !onTable {
                    // Loptica nije pala na stol → udarač je izgubio poen.
                    return decision(
                        winner: lastStriker.opposite,
                        reason: netHitSinceStroke != nil ? .faultNetReturn : .ballOutNoBounce,
                        events: consideredEvents
                    )
                }
                if side == lastStriker {
                    // Skok na vlastitoj strani nakon udarca = udarac nije prešao.
                    return decision(
                        winner: lastStriker.opposite,
                        reason: .doubleBounce,
                        events: consideredEvents
                    )
                }
                bouncesOnLastReceiverSide += 1
                if bouncesOnLastReceiverSide >= 2 {
                    // Protivnik nije vratio → poen udaraču.
                    return decision(winner: lastStriker, reason: .doubleBounce, events: consideredEvents)
                }
                awaitingReturn = true

            case .netHit(let height):
                netHitSinceStroke = event
                _ = height

            case .ballLeftPlay:
                if awaitingReturn {
                    return decision(winner: lastStriker, reason: .noReturnTimeout, events: consideredEvents)
                }
                return decision(
                    winner: lastStriker.opposite,
                    reason: netHitSinceStroke != nil ? .faultNetReturn : .ballOutNoBounce,
                    events: consideredEvents
                )
            }
        }

        if awaitingReturn {
            return decision(winner: lastStriker, reason: .noReturnTimeout, events: consideredEvents)
        }

        return PointDecision(
            winner: nil, reason: .undetermined,
            confidence: confidence(consideredEvents),
            evidenceFrames: consideredEvents.map(\.frameIndex),
            isLet: false
        )
    }

    private static func decision(winner: Player, reason: PointReason, events: [RallyEvent]) -> PointDecision {
        let involved = events.suffix(3)
        return PointDecision(
            winner: winner,
            reason: reason,
            confidence: confidence(Array(involved)),
            evidenceFrames: involved.map(\.frameIndex),
            isLet: false
        )
    }

    /// Pouzdanost odluke = najmanja pouzdanost događaja na kojima počiva.
    private static func confidence<S: Sequence>(_ events: S) -> Double where S.Element == RallyEvent {
        var minimum = 1.0
        var count = 0
        for event in events {
            minimum = min(minimum, event.confidence)
            count += 1
        }
        return count == 0 ? 0 : minimum
    }
}

/// Rezultat usporedbe našeg rezultata s rezultatom pročitanim sa semafora.
public struct ReconcileResult: Equatable, Sendable {

    public let computedScore: String
    public let observedScore: String?

    public init(computedScore: String, observedScore: String?) {
        self.computedScore = computedScore
        self.observedScore = observedScore
    }

    /// Je li semafor potvrdio naš rezultat.
    public var agrees: Bool {
        guard let observedScore else { return false }
        return observedScore == computedScore
    }

    /// Nema podataka sa semafora — to ne blokira rad, samo ne potvrđuje.
    public var hasObservedScore: Bool { observedScore != nil }

    /// Traži li rally ljudsku provjeru.
    public var needsReview: Bool {
        hasObservedScore && !agrees
    }

    public var summary: String {
        guard let observedScore else { return "semafor nije pročitan — rezultat nije potvrđen" }
        return agrees
            ? "semafor potvrđuje \(observedScore)"
            : "NESLAGANJE: izračunato \(computedScore), na semaforu \(observedScore) → za provjeru"
    }
}

/// Usporedba izračunatog rezultata s rezultatom sa semafora.
///
/// Ovo je osigurač cijelog sustava. Čak i TTNet — referentni rad za analizu
/// stolnog tenisa — segmentira semafor i čita rezultat s ploče, jer čista
/// inferencija poena iz događaja nije dovoljno pouzdana. Ako se naši brojevi
/// ne slažu s pločom, rally se označava i traži potvrdu.
public enum ScoreReconciler {

    /// Parsira OCR tekst semafora u oblik "3-2".
    ///
    /// Skener brojeva prihvaća "3-2", "3 : 2", "3 2", "03:02", "10 9";
    /// vraća nil ako ne uspije — bolje nego pogoditi pogrešan rezultat.
    public static func parseScoreboardText(_ text: String) -> (near: Int, far: Int)? {
        var numbers = [Int]()
        var current = ""
        for character in text {
            if character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                if let value = Int(current) { numbers.append(value) }
                current = ""
            }
        }
        if !current.isEmpty, let value = Int(current) { numbers.append(value) }
        guard numbers.count >= 2 else { return nil }
        return (numbers[0], numbers[1])
    }

    public static func reconcile(
        state: ScoreState,
        scoreboardText: String?
    ) -> ReconcileResult {
        let computed = state.scoreLine
        guard let scoreboardText, !scoreboardText.isEmpty else {
            return ReconcileResult(computedScore: computed, observedScore: nil)
        }
        guard let parsed = parseScoreboardText(scoreboardText) else {
            return ReconcileResult(computedScore: computed, observedScore: nil)
        }
        return ReconcileResult(computedScore: computed, observedScore: "\(parsed.near)-\(parsed.far)")
    }
}
