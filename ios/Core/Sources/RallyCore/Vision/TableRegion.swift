import CoreGraphics
import Foundation

/// Stol i mreža za crtanje.
///
/// Sto dolazi iz **istog modela i istog prolaza kao igrači** (COCO klasa
/// `dining table`), pa ga i prati isti tracker. Izmjereno na snimci: nađen u
/// 58/71 frameova, vrlo stabilan — std 0,012 preko širine 0,528.
///
/// **Mrežica ne postoji ni u jednoj COCO klasi**, pa se izvodi iz stola: mreža
/// stoji na sredini stola (gledano sa strane), dakle na `rect.midX`. Prava
/// detekcija mreže traži vlastiti model — dataset `tabletennis-nbcdc` ima klasu
/// `net`, pa dolazi s fine-tunom.
public struct TableRegion: Equatable, Sendable {

    /// Normalizirano na kadar.
    public var rect: CGRect
    public var confidence: Double
    public var trackID: Int?

    public init(rect: CGRect, confidence: Double, trackID: Int? = nil) {
        self.rect = rect
        self.confidence = confidence
        self.trackID = trackID
    }

    /// Mreža stoji na sredini stola.
    public var netX: Double { rect.midX }

    /// Sidro natpisa „sto“ — ispod stola, ulijevo od sredine.
    public var tableLabelAnchor: CGPoint {
        CGPoint(x: rect.minX + 0.22 * rect.width, y: rect.maxY)
    }

    /// Sidro natpisa „mreža“ — ispod stola, na sredini.
    public var netLabelAnchor: CGPoint {
        CGPoint(x: netX, y: rect.maxY)
    }

    /// Okvir mreže kad je model **nema** kao klasu (COCO je nema).
    ///
    /// Mreža stoji na sredini stola i okomita je: u kadru je uzak pojas od vrha
    /// do dna ploče. Širina je najmanje 3 % kadra — uži okvir bi na telefonu bio
    /// svega nekoliko piksela, pa bi ga crtanje preskočilo (dok se ne crta
    /// ništa, korisnik ne može znati je li mreža nađena).
    public var netRect: CGRect {
        let width = max(0.03, 0.06 * rect.width)
        return CGRect(
            x: rect.midX - width / 2,
            y: rect.minY,
            width: width,
            height: rect.height
        )
    }
}

/// Drži zadnji poznati sto, da natpis ne treperi kad model koji frame preskoči.
///
/// Sto je statičan, pa je jedino što treba: zapamti zadnju dobru detekciju i
/// drži je dok ne prođe `holdFrames` frameova bez nove.
public struct TableLock: Sendable {

    /// Koliko frameova bez detekcije još držimo zadnji sto.
    public var holdFrames: Int

    private var region: TableRegion?
    private var misses = 0

    public init(holdFrames: Int = 30) {
        self.holdFrames = holdFrames
    }

    public var current: TableRegion? { region }

    public mutating func reset() {
        region = nil
        misses = 0
    }

    /// Uzmi najpouzdaniju detekciju stola iz ovog framea.
    ///
    /// - Returns: sto za crtanje (novi ili zadržani), ili `nil` ako ga nema.
    public mutating func update(table detections: [YOLODetection]) -> TableRegion? {
        if let best = detections.max(by: { $0.confidence < $1.confidence }) {
            region = TableRegion(
                rect: best.rect,
                confidence: best.confidence,
                trackID: best.trackID
            )
            misses = 0
            return region
        }

        misses += 1
        if misses > holdFrames {
            region = nil
        }
        return region
    }
}

/// Filtar igrača: **samo oni za stolom**.
///
/// Model vraća 4,6 osoba po frameu — igrače i gledatelje zajedno. Pravilo je
/// geometrijsko i oštro razdvaja, jer se mjerene vrijednosti ne preklapaju:
///
/// | osoba | pojavljuje se | x-preklapanje sa stolom |
/// |---|---|---|
/// | za stolom (obje strane) | 58× / 51× | **1,00 / 0,27** |
/// | gledatelji lijevo/desno | 47× / 46× / 42× | **0,00** |
///
/// Dakle: igrač je onaj čije se tijelo vodoravno preklapa s rasponom stola, a
/// stoji dovoljno blizu da mu tijelo seže barem do vrha stola. Gledatelji u
/// dubokom planu (visoko u kadru) time otpadaju.
///
/// `sideMargin` je bitan: model stola obrube **samo plohu stola**, a igrač na
/// kraju stola stoji uz sam rub, pa mu je preklapanje granično (0,27). Bez
/// margine bliži igrač treperi — a to je gore od pokojeg gledatelja viška.
public enum PlayersAtTable {

    /// Koliko se raspon stola širi lijevo i desno (udio širine stola).
    ///
    /// Izmjereno na snimci: s 0,05 oba igrača ostaju (58/58 i 50/58 frameova),
    /// a gledatelji lijevo i desno (preklapanje 0,00) **nikad** ne ulaze. S 0,10
    /// počinju ulaziti (gledatelj lijevo u 18, desno u 9 frameova).
    public static let defaultSideMargin = 0.05

    /// Koliki dio širine osobe mora pasti unutar (proširenog) raspona stola.
    public static let defaultMinOverlap = 0.30

    /// Najviše igrača — dva na dva.
    public static let defaultMaximum = 4

    public static func filter(
        _ persons: [YOLODetection],
        table: CGRect?,
        sideMargin: Double = defaultSideMargin,
        minOverlap: Double = defaultMinOverlap,
        maximum: Int = defaultMaximum
    ) -> [YOLODetection] {
        guard let table else { return Array(persons.prefix(maximum)) }

        let margin = sideMargin * table.width
        let left = table.minX - margin
        let right = table.maxX + margin

        let kept = persons.filter { person in
            let overlap = max(0, min(person.rect.maxX, right) - max(person.rect.minX, left))
            guard overlap >= minOverlap * person.rect.width else { return false }
            // Tijelo mora sezati barem do vrha stola: gledatelj u dubokom planu
            // (visoko u kadru) time otpada.
            return person.rect.maxY >= table.minY
        }

        // Detekcije su već sortirane po pouzdanosti.
        return Array(kept.prefix(maximum))
    }
}
