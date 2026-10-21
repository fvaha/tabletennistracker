import CoreGraphics
import Foundation

/// Tragač putanje loptice — pretvara niz pojedinačnih detekcija u **jednu putanju**.
///
/// Zašto: model po kadru vraća vrh toplinske mape, ali vrhova ima i tamo gdje
/// loptica nije (odsjaj, rub stola, dres). Bez tragača se na ekranu vidi
/// „zmijica od loptica" — oznaka skače između pravog vrha i lažnih.
///
/// Tri pravila to rješavaju, i sva tri su mjerljiva:
///
/// 1. **Kapija** — loptica ne teleportira. Detekcija koja je dalje od
///    predviđene pozicije (iz zadnje brzine) od `maxStep` se **odbacuje**, a ne
///    prihvaća kao nova loptica.
/// 2. **Potvrda** — nova se putanja priznaje tek nakon `confirmations`
///    uzastopnih detekcija blizu jedne drugoj. Jedan bljesak ne pokreće putanju.
/// 3. **Nastavljanje** — kad detekcije nema, pozicija se **predviđa** iz brzine
///    (do `maxCoast` kadrova). Zato oznaka ne kasni za lopticom nego ide s njom,
///    a putanja ne puca na svakom izgubljenom kadru.
public struct BallTrajectoryTracker: Sendable {

    public struct Config: Sendable {
        /// Najveći pomak između kadrova, kao udio širine kadra.
        ///
        /// Loptica od 20 m/s pri 60 fps prijeđe ~0,06 širine kadra; 0,12 daje
        /// dvostruku rezervu za brže udarce, a još uvijek odbacuje skokove na
        /// drugi kraj kadra.
        public var maxStep: Double = 0.12
        /// Koliko kadrova smije proći bez detekcije prije nego putanja umre.
        public var maxCoast: Int = 8
        /// Koliko uzastopnih detekcija potvrđuje novu putanju.
        public var confirmations: Int = 2

        /// Najmanji pomak pri **potvrdi** nove putanje.
        ///
        /// Loptica se u igri kreće; svijetla točka na zidu stoji. Bez ovoga bi
        /// mirna lažna detekcija (odsjaj, rub stola) pokrenula putanju koja se
        /// nikad ne miče i „ukrala" bi ekran od prave loptice. Ne dira
        /// nastavljanje već pokrenute putanje, pa loptica u vrhuncu luka
        /// (gdje joj je brzina gotovo nula) ne ispada.
        public var minimumMotion: Double = 0.004

        /// Zaglađivanje: 0 = vjeruj samo detekciji, 1 = samo predviđanju.
        public var smoothing: Double = 0.4

        public init(
            maxStep: Double = 0.12,
            maxCoast: Int = 8,
            confirmations: Int = 2,
            minimumMotion: Double = 0.004,
            smoothing: Double = 0.4
        ) {
            self.maxStep = maxStep
            self.maxCoast = maxCoast
            self.confirmations = confirmations
            self.minimumMotion = minimumMotion
            self.smoothing = smoothing
        }
    }

    public struct Output: Sendable, Equatable {
        /// Zaglađena pozicija (normalizirano).
        public var position: CGPoint
        /// Je li pozicija **predviđena** (u ovom kadru nije bilo detekcije).
        public var isPredicted: Bool
        /// Koliko kadrova zaredom nema detekcije.
        public var misses: Int
    }

    public let config: Config

    /// Zadnja potvrđena pozicija i brzina (po kadru).
    private var position: CGPoint?
    private var velocity: CGPoint = .zero
    private var misses = 0

    /// Kandidat putanje koji još nije potvrđen.
    private var candidate: CGPoint?
    private var candidateHits = 0

    public init(config: Config = Config()) {
        self.config = config
    }

    /// Trenutna putanja (ako postoji).
    public var current: Output? {
        guard let position else { return nil }
        return Output(position: position, isPredicted: misses > 0, misses: misses)
    }

    public mutating func reset() {
        position = nil
        velocity = .zero
        misses = 0
        candidate = nil
        candidateHits = 0
    }

    /// Novi kadar.
    ///
    /// - Parameter detection: vrh toplinske mape ili `nil` ako ga nema.
    /// - Returns: pozicija za crtanje, ili `nil` ako putanje nema.
    @discardableResult
    public mutating func update(detection: CGPoint?) -> Output? {
        guard let detection else {
            return coast()
        }

        guard let current = position else {
            return start(detection)
        }

        // Kapija se širi sa svakim propuštenim kadrom: što duže nema detekcije,
        // to je veća nesigurnost gdje je loptica (ali ne beskonačno).
        let gate = config.maxStep * Double(1 + min(misses, config.maxCoast))
        let predicted = CGPoint(
            x: current.x + velocity.x,
            y: current.y + velocity.y
        )
        let distance = hypot(
            Double(detection.x - predicted.x),
            Double(detection.y - predicted.y)
        )

        guard distance <= gate else {
            // Detekcija je predaleko — to nije naša loptica. Nastavljamo po
            // predviđanju, a kandidata za **novu** putanju skupljamo odvojeno.
            collectCandidate(detection)
            return coast()
        }

        candidate = nil
        candidateHits = 0

        // Zaglađivanje: dio prema detekciji, dio po predviđanju.
        let blend = config.smoothing
        let updated = CGPoint(
            x: predicted.x + (detection.x - predicted.x) * (1 - blend),
            y: predicted.y + (detection.y - predicted.y) * (1 - blend)
        )
        // Brzina se mjeri na zaglađenoj putanji (inače šum detekcija raznosi smjer).
        velocity = CGPoint(x: updated.x - current.x, y: updated.y - current.y)
        position = updated
        misses = 0
        return Output(position: updated, isPredicted: false, misses: 0)
    }

    // MARK: - Pomoćno

    /// Nova putanja se priznaje tek nakon nekoliko bliskih detekcija.
    private mutating func start(_ detection: CGPoint) -> Output? {
        guard let candidate else {
            self.candidate = detection
            candidateHits = 1
            return nil
        }

        let distance = hypot(
            Double(detection.x - candidate.x),
            Double(detection.y - candidate.y)
        )
        guard distance <= config.maxStep else {
            // Novi bljesak na drugom mjestu — stari kandidat otpada.
            self.candidate = detection
            candidateHits = 1
            return nil
        }

        candidateHits += 1
        self.candidate = detection
        guard candidateHits >= config.confirmations else { return nil }

        // Mirna točka nije loptica: u igri se loptica kreće, a odsjaj stoji.
        let travel = hypot(
            Double(detection.x - candidate.x),
            Double(detection.y - candidate.y)
        )
        guard travel >= config.minimumMotion else {
            // Ostaje kandidat, ali putanja ne kreće — čeka stvarni pomak.
            candidateHits = 1
            self.candidate = detection
            return nil
        }

        // Potvrđeno: putanja kreće, brzina iz prve dvije detekcije.
        position = detection
        velocity = CGPoint(x: detection.x - candidate.x, y: detection.y - candidate.y)
        misses = 0
        self.candidate = nil
        candidateHits = 0
        return Output(position: detection, isPredicted: false, misses: 0)
    }

    /// Bez detekcije: nastavi po brzini dok ne istekne `maxCoast`.
    private mutating func coast() -> Output? {
        guard let current = position else { return nil }
        misses += 1
        guard misses <= config.maxCoast else {
            reset()
            return nil
        }
        let predicted = CGPoint(x: current.x + velocity.x, y: current.y + velocity.y)
        position = predicted
        return Output(position: predicted, isPredicted: true, misses: misses)
    }

    /// Bilježi detekciju koja je predaleko za trenutnu putanju.
    private mutating func collectCandidate(_ detection: CGPoint) {
        guard let candidate else {
            self.candidate = detection
            candidateHits = 1
            return
        }
        let distance = hypot(
            Double(detection.x - candidate.x),
            Double(detection.y - candidate.y)
        )
        if distance <= config.maxStep {
            candidateHits += 1
            self.candidate = detection
        } else {
            self.candidate = detection
            candidateHits = 1
        }
    }
}
