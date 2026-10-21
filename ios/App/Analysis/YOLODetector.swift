import CoreML
import CoreVideo
import Foundation
import ImageIO
import RallyCore
import Vision

/// Koji se model koristi i kako mu se čita izlaz.
///
/// Igrači i loptica idu **istim putem**: Core ML model → `VNCoreMLRequest` →
/// dekoder u Core → `BoxTracker` s identitetima. Razlika je samo u modelu,
/// načinu skaliranja ulaza i dekoderu izlaza.
enum YOLOModel {

    /// Igrači, sto i reket: COCO YOLO26s, NMS-free izlaz `[1, 300, 6]`.
    case players

    /// Loptica: vlastiti YOLOv5s (klasa `ping_pong_ball`), izlaz
    /// `[1, 25200, 6]` = `[cx, cy, w, h, objectness, classScore]`.
    case ball

    /// Naš trenirani stolnoteniski model (7 klasa) — igrači, sto, mreža, reket.
    ///
    /// Dataset `yolo-class-delww/tabletennis-nbcdc` (CC BY 4.0), YOLO26n
    /// fine-tunan. Redoslijed klasa je iz `data.yaml`:
    /// `ball, net, player, racket, scoreboard, table, umpire`.
    case tableTennis

    /// Klase koje model vraća — **indeksi se ne smiju hardkodirati u logici**.
    ///
    /// COCO i naš model imaju različit indeks za istu stvar (sto je 60 u COCO-u
    /// i 5 u stolnoteniskom modelu). Hardkodiran indeks tiho pokvari sve nakon
    /// zamjene modela — zato mapiranje živi na jednom mjestu, uz model.
    struct ClassMap: Sendable, Equatable {
        var person: Int
        var table: Int
        /// Mreža. COCO je **nema** (tada se izvodi iz stola).
        var net: Int?
        /// Reket. Bez njega nema pravila „igrač je onaj koji drži reket".
        var racket: Int?
        var ball: Int?

        /// Indeksi koje dekoder pušta — sve ostalo se odbaci prije trackera.
        var filtered: Set<Int> {
            Set([person, table, net, racket].compactMap { $0 })
        }
    }

    var classMap: ClassMap {
        switch self {
        case .players:
            // COCO: person 0, dining table 60. Mreže ni stolnoteniskog reketa
            // nema — zato se mreža izvodi iz stola, a igrači po geometriji.
            ClassMap(person: YOLOClasses.person, table: YOLOClasses.diningTable, net: nil, racket: nil, ball: nil)

        case .tableTennis:
            ClassMap(person: 2, table: 5, net: 1, racket: 3, ball: 0)

        case .ball:
            // Jednoklasni model: dekoder loptice ima svoj put.
            ClassMap(person: -1, table: -1, net: nil, racket: nil, ball: 0)
        }
    }

    /// Stranica kvadratnog ulaza **po modelu**.
    ///
    /// Nije konstanta za sve: loptica je 0,94 % širine kadra (izmjereno iz
    /// anotacija), pa je na 640 px visoka ~6 px — premalo za detektor. Zato
    /// model loptice radi na **1280** (~12 px), dok igrači/sto ostaju na 640.
    /// Ulaz **mora** odgovarati onome na čemu je model učio, inače koordinate
    /// ispadnu krivo skalirane.
    var inputSize: Double {
        switch self {
        case .players, .tableTennis: 640
        case .ball: 1280
        }
    }

    var resource: String {
        switch self {
        case .players: "yolo26s"
        case .ball: "ttball"
        case .tableTennis: "tt7"
        }
    }

    /// Kako Vision skalira kadar na kvadratni ulaz.
    ///
    /// Izmjereno na 71 frameu: sto se **jednako dobro** vidi i rastegnut i
    /// letterboxom (67 prema 68 detekcija, pouzdanost 0,46 prema 0,48), pa
    /// ovdje odluka ne mijenja ishod. **Za lopticu mijenja**: na rastezanje se
    /// model raspadne i najbolja detekcija se zamrzne na statičnoj lažnoj
    /// poziciji.
    ///
    /// Trenirani model se **rasteže** (`.scaleFill`) jer je njegov dataset
    /// tako pripremljen (Roboflow „Stretch to 640×640") — ulaz mora izgledati
    /// kao ono na čemu je učio.
    var cropAndScale: VNImageCropAndScaleOption {
        switch self {
        case .players, .tableTennis: .scaleFill
        case .ball: .scaleFit
        }
    }

    /// Najmanja pouzdanost da detekcija uđe u dekoder.
    ///
    /// Ovo je prag za **sve** klase; pojedina klasa ima svoj prag niže
    /// (`minPersonConfidence` / `minTableConfidence`).
    var minConfidence: Double {
        switch self {
        // 0,25, a ne 0,35: sto je velik i statičan objekt pa mu je pouzdanost
        // niža od osobe (izmjereno: prosjek 0,46, rep do 0,35, a na živom kadru
        // i niže). Na 0,35 se rezalo točno na rubu i sto je nestajao — a bez
        // stola nema ni igrača ni mreže.
        case .players, .tableTennis: 0.25
        // Model loptice je slab (loptica je ~4 % širine kadra), pa prag ne
        // smije biti visok — ali ni nizak, jer na 0,1 daje 7 lažnih po frameu.
        case .ball: 0.30
        }
    }

    /// Prag **po klasi** — sto smije biti slabije detektiran od osobe.
    ///
    /// Izmjereno na snimci (58 frameova sa stolom): pouzdanost stola min 0,35,
    /// medijan 0,48. Zato sto na 0,25, a osoba ostaje na 0,35 (ispod toga
    /// ulaze sjene i dijelovi tijela).
    static let minPersonConfidence: Double = 0.35
    static let minTableConfidence: Double = 0.25

    var trackerConfig: BoxTracker.Config {
        switch self {
        case .players, .tableTennis:
            // Igrač smije stajati, pa se traka ne odbacuje zbog mirovanja.
            //
            // `minConfidence` **nije** zadani 0,35: tracker je posljednja
            // kapija kroz koju sto prolazi, a sto je slabije detektiran od
            // osobe (prosjek 0,46, rep do 0,35, na živom kadru niže). Sa
            // zadanim pragom sto je nestajao u **svakom** frameu iako ga je
            // model nalazio u 67/71 — provjera po klasi radi se u `apply`, pa
            // tracker ne treba biti strog.
            BoxTracker.Config(minConfidence: YOLOModel.minTableConfidence)

        case .ball:
            // Loptica leti: traka mora tolerirati velik pomak između frameova
            // (zato nizak IoU prag), a **mora se kretati** da bi živjela —
            // inače se model zaključa na statični objekt (zid, odsjaj, bijela
            // mrlja na stolu) i loptica se nikad ne prati.
            BoxTracker.Config(
                iouThreshold: 0.01,
                maxCenterDistance: 0.12,
                maxMissed: 10,
                minConfidence: 0.30,
                maxJump: 0.3,
                requiresMotion: true,
                motionWindow: 15,
                minMotionTravel: 0.01
            )
        }
    }
}

/// Tanka ljuska oko `CVPixelBuffer` za prijenos na drugi thread.
///
/// `CVPixelBuffer` nije `Sendable` u Swift 6, a mi ga predajemo na obradu izvan
/// video reda. Držanje reference u Swift polju **zadržava** buffer (Core
/// Foundation retain) dok inferencija traje, pa je sadržaj valjan i nakon što
/// AVFoundation povuče svoj buffer iz pool-a. Jamčimo da ga nitko drugi ne dira.
struct SendableBuffer: @unchecked Sendable {
    let buffer: CVPixelBuffer
}

/// YOLO detekcija na Neural Engineu, preko Visiona, s trackerom identiteta.
///
/// Isti pristup kao Hailo primjer na Raspberry Pi + Hailo-8 (YOLO detekcija →
/// tracker s identitetima → crtanje okvira), samo što umjesto Hailo čipa radi
/// Apple Neural Engine. **Jedan razred služi i igračima i loptici** — razlika
/// je u `YOLOModel`: koji model, kako se skalira ulaz, koji dekoder i kakva je
/// konfiguracija trackera.
///
/// Sva teška inferencija je serijalizirana lockom, a `busy` zastavica drži
/// pravilo "jedan poziv u letu" — kadar se nikad ne čeka na model.
final class YOLODetector: @unchecked Sendable {

    /// Brojevi iz zadnjeg prolaza — za statusnu traku.
    ///
    /// Bez ovoga se tri različita kvara na uređaju vide **isto** („ništa se ne
    /// crta"): model objekt ne vidi, filtar ga odbija, ili ga tracker ne pušta.
    /// Ovo ih razdvaja.
    struct Stats: Equatable, Sendable {
        /// Koliko je dekoder vratio ukupno, **prije** ikakve kapije.
        var decoded = 0
        /// Koliko je prošlo filtar veličine (samo loptica).
        var sized = 0
        /// Koliko je prošlo filtar boje (samo loptica).
        var colored = 0
        /// Koliko je tracker pustio u rezultat.
        var tracked = 0
        /// Osobe prije trackera.
        var persons = 0
        /// Detekcije stola prije trackera.
        var tables = 0
        /// Najbolja pouzdanost stola prije ikakve kapije — govori je li model
        /// sto vidio slabo (prag) ili nikako (kadar).
        var bestTableConfidence = 0.0
        /// Najbolja pouzdanost loptice **prije** praga — govori je li model
        /// lopticu vidio slabo (prag) ili nikako (kadar/model).
        var bestBallConfidence = 0.0
    }

    let model: YOLOModel

    private let lock = NSLock()
    private let request: VNCoreMLRequest?
    private var tracker: BoxTracker
    private var busy = false
    private var stats = Stats()

    init?(model: YOLOModel) {
        self.model = model
        self.tracker = BoxTracker(config: model.trackerConfig)

        guard let url = Bundle.main.url(forResource: model.resource, withExtension: "mlmodelc") else {
            return nil
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        guard let coreModel = try? MLModel(contentsOf: url, configuration: configuration),
              let visionModel = try? VNCoreMLModel(for: coreModel) else {
            return nil
        }
        let request = VNCoreMLRequest(model: visionModel)
        request.imageCropAndScaleOption = model.cropAndScale
        self.request = request
    }

    /// Je li model dostupan (u bundlu i učitan).
    var isAvailable: Bool { request != nil }

    /// Zauzmi model za jedan poziv. Vraća `false` ako je već zauzet.
    ///
    /// Ovako inferencija sama određuje tempo: koliko god da traje, kadar se ne
    /// blokira — samo se preskoči dok traje prethodni poziv.
    func beginWork() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard request != nil, !busy else { return false }
        busy = true
        return true
    }

    func endWork() {
        lock.lock()
        busy = false
        lock.unlock()
    }

    /// Brojevi zadnjeg prolaza — za statusnu traku.
    func statsSnapshot() -> Stats {
        lock.lock()
        defer { lock.unlock() }
        return stats
    }

    /// Odbaci trake (pri resetu / rotaciji).
    func resetTracking() {
        lock.lock()
        tracker.reset()
        stats = Stats()
        lock.unlock()
    }

    /// Pokreni detekciju i dodijeli identitete. Zovi samo nakon `beginWork()`.
    ///
    /// - Parameter orientation: orijentacija framea; mora odgovarati onome kako
    ///   je kadar okrenut, inače okviri završe na krivom mjestu.
    func detectAndTrack(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation = .up
    ) -> [YOLODetection] {
        lock.lock()
        defer { lock.unlock() }
        guard let request else { return [] }

        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let observations = request.results as? [VNCoreMLFeatureValueObservation],
              let array = observations.first?.featureValue.multiArrayValue else { return [] }

        let rows = YOLOMultiArray.rows(from: array)
        let detections: [YOLODetection]

        let map = model.classMap

        switch model {
        case .players, .tableTennis:
            detections = YOLODecoder.decode(
                rows: rows,
                inputSize: model.inputSize,
                classes: map.filtered,
                minConfidence: model.minConfidence
            )
            // Bilježimo **prije** trackera: ono što tracker odbaci ne smije
            // sakriti je li model objekt uopće vidio.
            stats.decoded = detections.count
            stats.persons = detections.filter { $0.classIndex == map.person }.count
            let tables = detections.filter { $0.classIndex == map.table }
            stats.tables = tables.count
            stats.bestTableConfidence = tables.map(\.confidence).max() ?? 0

        case .ball:
            // Novi model loptice je **isti tip** kao igrači: yolo26 na 1280, s
            // end-to-end izlazom `[1, 300, 6]` (NMS je ugrađen u izvoz). Zato
            // koristi isti dekoder — stari YOLOv5 dekoder i filtar boje više ne
            // postoje, jer loptica više nije jedina klasa sirovog izlaza.
            //
            // Prag je izmjeren na stvarnim slikama: pouzdanosti 0,38–0,94
            // (medijan 0,76), uz **jednu** detekciju iznad 0,30 po kadru — pa
            // ne treba nikakva dodatna kapija.
            detections = YOLODecoder.decode(
                rows: rows,
                inputSize: model.inputSize,
                classes: map.ball.map { Set([$0]) },
                minConfidence: model.minConfidence
            )
            stats.decoded = detections.count
            stats.bestBallConfidence = detections.map(\.confidence).max() ?? 0
        }

        let tracked = tracker.update(detections)
        stats.tracked = tracked.count
        return tracked
    }
}
