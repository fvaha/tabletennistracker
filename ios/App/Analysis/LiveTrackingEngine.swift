import CoreGraphics
import CoreVideo
import Foundation
import RallyCore

/// Živo praćenje loptice — **isti put kao igrači**: YOLO model i `BoxTracker`
/// s identitetima.
///
/// Prije je loptica imala vlastiti lanac (prag boje → vlastiti tracker s EMA-om
/// i detekcijom skoka). To je uklonjeno: jedan detektor (`YOLODetector`) i
/// jedan tracker (`BoxTracker`) služe i igračima i loptici, a razlika je samo
/// u konfiguraciji (`YOLOModel`).
///
/// Ono što ostaje specifično za lopticu je u `BoxTracker.Config` za `.ball`:
/// **`requiresMotion`** — model lažno detektira statične objekte (zid, odsjaj,
/// bijela mrlja na stolu) i oni se po preklapanju drže zauvijek, pa se loptica
/// nikad ne prati. Traka koja 15 frameova miruje se odbacuje. Igrač smije
/// stajati, pa je tamo ta provjera isključena.
///
/// Ovdje ostaje samo posao **crtanja**: rep (zadnjih N pozicija) i pamćenje
/// kojoj traci rep pripada.
///
/// Stanje živi pod jednim lockom; van idu samo nepromjenjive kopije.
final class LiveTrackingEngine: @unchecked Sendable {

    /// Normalizirane točke (0–1, ishodište gore-lijevo) spremne za crtanje.
    struct Overlay: Equatable, Sendable {
        var position: CGPoint?
        var tail: [CGPoint]
        var isTracking: Bool
        /// Cijeli lanac loptice: dekoder → veličina → boja → tracker.
        ///
        /// Ovo je jedino što razlikuje „model je ne vidi" od „vidi je, ali je
        /// filtar odbija" — na ekranu oboje izgleda isto: ništa se ne crta.
        var stats: YOLODetector.Stats?

        static let empty = Overlay(position: nil, tail: [], isTracking: false)

        /// Kratko stanje za statusnu traku.
        ///
        /// Uz broj detekcija ide i **pouzdanost**: ona razlikuje lažnu detekciju
        /// (0,3–0,4) od prave (0,7+) — bez toga se na ekranu oboje vidi isto.
        /// Lanac „veličina → boja" je izbačen jer tih filtara više nema.
        var statusLine: String {
            guard let stats else { return "loptica —" }
            let confidence = String(format: "%.2f", stats.bestBallConfidence)
            if isTracking { return "loptica ✓ \(stats.decoded)→\(stats.tracked) · \(confidence)" }
            if stats.decoded == 0 { return "loptica — (model 0)" }
            return "loptica \(confidence)·ne prati"
        }
    }

    private let lock = NSLock()

    /// Detektor loptice na Neural Engineu. `nil` ako model nije u bundlu.
    private let detector: YOLODetector?

    /// Rep koji se crta za praćenom lopticom.
    private var tail: [CGPoint] = []
    private let tailLength = 60
    /// Kojoj traci rep pripada — kad se identitet promijeni, rep kreće ispočetka.
    private var tailTrackID: Int?
    /// Koliko frameova bez detekcije još držimo rep prije nego ga očistimo.
    private var misses = 0
    private let maxMisses = 12

    init() {
        detector = YOLODetector(model: .ball)
    }

    /// Je li detektor loptice dostupan (model u bundlu).
    var isAvailable: Bool { detector?.isAvailable ?? false }

    /// Odbaci tracker i rep — koristi se pri resetu i rotaciji.
    func invalidate() {
        lock.lock()
        tail.removeAll()
        tailTrackID = nil
        misses = 0
        lock.unlock()
        detector?.resetTracking()
    }

    /// Odbaci jedan kadar i vrati overlay za crtanje.
    ///
    /// Vraća `nil` kad model nije dostupan, kad je prethodna inferencija još u
    /// letu (tempo sama određuje inferencija), ili kad nema što crtati.
    func process(pixelBuffer: CVPixelBuffer) -> Overlay? {
        guard let detector, detector.beginWork() else { return nil }
        defer { detector.endWork() }

        // Detekcije su sortirane po pouzdanosti, a model ima jednu klasu
        // (loptica) — najbolja detekcija je loptica.
        let found = detector.detectAndTrack(pixelBuffer: pixelBuffer)
        let best = found.first
        let stats = detector.statsSnapshot()

        lock.lock()
        defer { lock.unlock() }

        guard let best, let trackID = best.trackID else {
            misses += 1
            if misses > maxMisses {
                tail.removeAll()
                tailTrackID = nil
            }
            // Vraćamo overlay i kad nemamo što crtati: `nil` znači samo „nisam
            // radio" (model je zauzet), pa bi se inače stara loptica zamrznula
            // na slici zauvijek.
            return Overlay(position: nil, tail: tail, isTracking: false, stats: stats)
        }

        let center = CGPoint(x: best.rect.midX, y: best.rect.midY)

        // Novi identitet = nova loptica (stara traka je odbačena zbog mirovanja
        // ili izgubljena) — rep kreće ispočetka, da ne vuče crtu preko kadra.
        if trackID != tailTrackID {
            tail.removeAll()
            tailTrackID = trackID
        }
        misses = 0
        tail.append(center)
        if tail.count > tailLength {
            tail.removeFirst(tail.count - tailLength)
        }

        return Overlay(position: center, tail: tail, isTracking: true, stats: stats)
    }
}
