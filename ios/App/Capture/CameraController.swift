import AVFoundation
import Combine
import Foundation
import Photos
import RallyCore
import UIKit

/// Sažetak jednog bursta — ono što korisnik vidi nakon snimanja.
struct BurstReport: Equatable, Sendable {
    var frames: Int
    var durationSeconds: Double
    var measuredFPS: Double
    var droppedFrames: Int
    var medianLuma: Double
    /// Udio frameova u kojima je slika zasićena (previše svjetla) — tada je
    /// loptica izgorjela i mjerenje nije moguće.
    var saturatedFraction: Double

    var summary: String {
        String(
            format: "%d frameova · %.2f s · %.1f fps · drop %d · luma %.0f · zasićeno %.1f%%",
            frames, durationSeconds, measuredFPS, droppedFrames, medianLuma, saturatedFraction * 100
        )
    }
}

/// Sigurnosna zastavica koja se čita na video redu i piše s glavnog reda.
final class BufferingFlag: @unchecked Sendable {

    private let lock = NSLock()
    private var value = false

    var isOn: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        set {
            lock.lock()
            value = newValue
            lock.unlock()
        }
    }
}

/// Prenosi log-liniju s video reda na glavni red bez hvatanja `self` u
/// ugniježđenim closureima.
///
/// Zašto postoji: `Task { @MainActor [weak self] in ... }` **unutar** drugog
/// closurea (npr. `queue.async { ... }`) Swift 6 prijavljuje kao neslaganje
/// vlasništva — vanjski closure implicitno drži `self` jako, unutrašnji ga
/// hvata slabo. Ovaj sanduk je nositelj tog prijenosa: closure hvata samo
/// `relay` (Sendable), a `self` je unutra slab i na glavnom redu.
final class LogRelay: @unchecked Sendable {

    private weak var target: CameraController?

    init(target: CameraController) {
        self.target = target
    }

    func send(_ line: String) {
        Task { @MainActor [weak target] in
            target?.appendLog(line)
        }
    }
}

/// Delegat za `AVCaptureMovieFileOutput` — završetak snimanja prenosi na glavni red.
final class MovieRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {

    var onFinish: (@Sendable (URL, Error?) -> Void)?

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        onFinish?(outputFileURL, error)
    }
}

/// Upravlja kamerom: konfigurira 240 fps, drži frameove u prstenu i objavljuje
/// zdravlje snimanja.
///
/// **Swift 6 arhitektura.** Sve što UI vidi je `@MainActor`. Sve što dolazi s
/// video reda ide kroz tri mala `Sendable` sanduka s lockom
/// (`CaptureTelemetry`, `ISOServo`, `BufferingFlag`) i kroz `CameraHardware`
/// kao jedini eksplicitni AVFoundation kompromis. Time nema dijeljenog
/// mutabilnog stanja bez dogovora.
@MainActor
final class CameraController: NSObject, ObservableObject {

    // MARK: - Stanje koje vidi UI

    @Published private(set) var report: CaptureConfigurationReport?
    @Published private(set) var health = CaptureHealthSnapshot()
    @Published private(set) var isRunning = false
    @Published private(set) var isBuffering = false
    @Published private(set) var log: [String] = []
    @Published private(set) var lastError: String?
    @Published private(set) var lastBurst: BurstReport?
    @Published private(set) var intrinsics: CameraIntrinsics?
    @Published private(set) var rotationDescription = "—"
    @Published private(set) var focusDescription = "auto"
    /// Sprječava preklapanje dvaju burstova (drugi bi obrisao prsten prvome).
    @Published private(set) var isBurstRunning = false

    /// Zaključana ekspozicija, promjenjiva kroz UI (1/500 … 1/2000).
    @Published var shutterDenominator: Int32 = CaptureConfigurator.defaultShutterDenominator {
        didSet {
            guard oldValue != shutterDenominator else { return }
            servo.setShutter(shutterDenominator)
            reconfigureExposure()
        }
    }

    /// Popuštanje shuttera kad je pretamno — vidi `adaptShutterIfNeeded`.
    private var lastShutterAdapt = Date.distantPast
    private let adaptiveShutterMinimum: Int32 = 250

    let session: AVCaptureSession

    // MARK: - Sanduci (Sendable, s lockom) i redovi

    let hardware = CameraHardware()
    let telemetry = CaptureTelemetry(nominalFrameRate: 240, capacity: 0)
    let servo = ISOServo()
    let buffering = BufferingFlag()
    /// Živo praćenje loptice (low-res pozadina + tracker) — crta loptu s repom.
    let liveEngine = LiveTrackingEngine()

    /// YOLO detekcija igrača na Neural Engineu (isti pristup kao Hailo primjer
    /// na Raspberry Pi). `nil` ako model nije u bundlu.
    /// Model za igrače, sto, mrežu i reket — **naš** YOLO26n fine-tunan na
    /// stolnoteniskom datasetu (7 klasa).
    ///
    /// Prije je ovdje bio COCO (`yolo26s`): on poznaje osobu i „dining table",
    /// ali **ne** poznaje stolnoteniski reket ni mrežu. Zato je mreža bila
    /// izvedena iz sredine stola, a pravilo „igrač je onaj koji drži reket"
    /// nije moglo raditi. S ovim modelom sve četiri stvari dolaze iz vlastitih
    /// klasa, a mreža iz prave detekcije.
    let yoloDetector = YOLODetector(model: .tableTennis)
    /// Sto se **detektira** segmentacijskim modelom.
    ///
    /// **Isključeno**: koristilo se samo za kapiju loptice, a kapija je uklonjena
    /// (loptica se prati gdje je model nađe). Isključeno znači da se model ni ne
    /// učitava, a Neural Engine je slobodan za lopticu.
    static let detectsTable = false

    /// Crta li se sto kao četverokut po ivicama ploče.
    ///
    /// **Isključeno** na zahtjev korisnika: crtež ivica još nije dovoljno lijep,
    /// a loptica je važnija. Uključi se jednom riječju kad crtež bude bolji.
    static let drawsTableOutline = false

    /// Sto kao **četverokut po ivicama ploče** (segmentacijski model).
    let tableSegmentation = detectsTable ? TableSegmentationDetector() : nil

    /// Režim praćenja loptice.
    ///
    /// Dva problema, dva modela: u ruci se kamera pomiče pa loptica vrijedi kao
    /// **oblik u jednom kadru** (YOLO, 1280); na stativu je pogled fiksan pa se
    /// loptica traži **po tragu kroz tri kadra** (WASB) — to je jedino što
    /// preživi razmazanu lopticu.
    enum BallMode: String, CaseIterable, Sendable {
        case handheld
        case `static`

        var title: String {
            switch self {
            case .handheld: "ruka"
            case .static: "stativ"
            }
        }
    }

    /// Koji je režim aktivan. Promjena prazni prsten statičnog modela.
    ///
    /// Zadano je **stativ**: model s tri kadra je izmjereno točniji (medijan
    /// 2,8 px, 100 % unutar 10 px) i preživljava razmazanu lopticu, dok YOLO po
    /// kadru pogađa samo oštre loptice. Režim „ruka" ostaje za slučaj da se
    /// telefon stvarno pomiče.
    @Published var ballMode: BallMode = .static {
        didSet {
            guard ballMode != oldValue else { return }
            // Zrcalo za video red: obrada kadra nije na glavnom aktu, pa ne
            // smije čitati `@Published` svojstvo.
            currentBallMode = ballMode
            staticBall?.reset()
            liveEngine.invalidate()
            liveOverlay = nil
            appendLog("loptica: režim → \(ballMode.title)")
        }
    }

    /// Režim kakav vidi obrada kadra (vidi `ballMode`).
    nonisolated(unsafe) private var currentBallMode: BallMode = .handheld

    /// Loptica na stativu — tri kadra kroz WASB.
    let staticBall = StaticBallDetector()
    /// Koliko je frameova prošlo — segmentacija ide svaki treći.
    ///
    /// `nonisolated(unsafe)` jer se brojač dira **samo** iz obrade kadra, a ona
    /// ide s jedne serijske red čekanja kamere (isti obrazac kao i ostala
    /// obrada, koja nije na glavnom aktu). Glavni akt nikad ne čita ovu
    /// vrijednost, pa nema dijeljenog stanja.
    nonisolated(unsafe) private var segmentationFrame = 0
    /// Koliko je frameova prošlo — detekcija igrača ide svaki drugi.
    nonisolated(unsafe) private var playersFrame = 0
    /// Sto se drži preko frameova u kojima ga model preskoči (~18 % frameova).
    private var tableLock = TableLock()
    /// Dosuđivanje poena i rezultat (dvostruki skok + ručno).
    let pointEngine = LivePointEngine()

    private let sessionQueue = DispatchQueue(label: "net.vaha.rallyref.session")
    private let outputQueue = DispatchQueue(label: "net.vaha.rallyref.output", qos: .userInteractive)

    private var healthMonitor = CaptureHealthMonitor()
    private var rotation: CaptureRotationController?
    /// Sanduk s prstenom — video red ga dohvaća bez skoka na glavni red.
    let storeHolder = FrameStoreHolder()
    private var store: FrameStore? {
        get { storeHolder.store }
        set { storeHolder.store = newValue }
    }
    private var healthTask: Task<Void, Never>?
    private var rotationKeepAliveTask: Task<Void, Never>?

    /// Koliko sekundi snimke držimo u prstenu.
    ///
    /// Kratko je namjerno: 960×540 × 3 ravnine = 1,55 MB po frameu, pa 1 s na
    /// 240 fps zauzima ~370 MB. Duži prozor traži bržu detekciju (Faza 4:
    /// Core ML), koja onda čuva samo mjerenja, a ne frameove.
    private let bufferSeconds: Double = 1.0
    /// Radna rezolucija analize: pola od 1080p. Na ovoj rezoluciji loptica u
    /// dvorani ima ~4–8 px radijusa, što je minimum za pouzdanu detekciju.
    private let workingWidth = 960
    private let workingHeight = 540
    /// ISO servo uzorkuje svakih N frameova dok se snima.
    private let servoStride = 24
    /// Živo praćenje: svaki N-ti frame, na N-toj rezoluciji (240×135).
    /// U idle modu kamera je na 60 fps, pa je stride 1 = 60 Hz.
    /// Svaki frame ide u detektor loptice — inferencija sama određuje tempo
    /// (`beginWork`), pa nema smisla preskakati frameove unaprijed.
    private let liveStride = 1

    /// Frame rate dok kamera miruje (idle) — 120 fps je dovoljno brzo za
    /// praćenje i pola topline u odnosu na 240.
    private let idleFPS: Double = 120
    /// Frame rate tijekom snimanja (burst) — trenutno neiskorišteno.
    private let burstFPS: Double = 240

    override init() {
        session = hardware.session
        super.init()
    }

    var bufferedFrames: Int { telemetry.snapshot().bufferedFrames }

    /// Kapacitet prstena. Prije konfiguracije vraća planirani kapacitet
    /// (240 fps × 3 s = 720 frameova) da HUD ima smisla i prije prvog framea.
    var bufferCapacity: Int {
        let reported = telemetry.snapshot().capacity
        if reported > 0 { return reported }
        return Int(((report?.frameRate ?? 240) * bufferSeconds).rounded())
    }

    /// Zauzeće prstena u MB. Radi i prije nego što prsten postoji.
    var bufferMemoryMB: Double {
        if let store { return Double(store.memoryFootprint) / (1024 * 1024) }
        let bytes = bufferCapacity * workingWidth * workingHeight * 3
        return Double(bytes) / (1024 * 1024)
    }

    // MARK: - Analiza rallyja

    /// Zadnja analiza bursta: putanja loptice i lukovi leta.
    @Published private(set) var lastAnalysis: RallyAnalysis?
    /// Oznake objekata u kadru (igrači) — "Scene Map".
    @Published private(set) var sceneLabels: [SceneLabel] = []
    /// Obris stola po **ivicama ploče** (normalizirane točke, zatvoren poligon).
    ///
    /// Dolazi iz segmentacijskog modela; prazno kad stola nema ili model nije
    /// učitan. Crtanje okvira za sto je napušteno jer okvir ne prati
    /// perspektivu.
    @Published private(set) var tablePolygon: [CGPoint] = []
    /// Rezultat pročitan sa semafora (neovisna provjera našeg rezultata).
    /// Status detekcije — vidi se što model **stvarno** nađe.
    ///
    /// Bez ovoga se na uređaju ne može razlikovati „model ne vidi
    /// lopticu" od „tracker je odbija" ili „nema stola".
    @Published private(set) var detectorStatus: String = "sto —"
    @Published private(set) var ballStatus: String = "loptica —"
    /// Živa pozicija loptice (normalizirane koordinate) — "lopta s repom".
    @Published private(set) var liveOverlay: LiveTrackingEngine.Overlay?
    /// Rezultat meča (izračunat + ručno korigiran).
    @Published private(set) var score = ScoreState(near: 0, far: 0)
    /// Snima li se normalan video u galeriju.
    @Published private(set) var isRecording = false
    /// Scena je pretamna i na maksimalnom ISO-u — loptica se ne vidi.
    @Published private(set) var isTooDark = false
    /// Kalibracija stola (4 kuta) — ROI za praćenje + mreža za poene.
    @Published private(set) var calibration = TableCalibrationStore.load() ?? .empty
    /// Je li kalibracija u tijeku.
    @Published private(set) var calibrationMode = false
    /// Koliko je kutova tapkano (0–4).
    @Published private(set) var calibrationPlacedCount = 0
    @Published private(set) var isAnalyzing = false

    /// Sažetak za HUD.
    var analysisSummary: String? {
        if isAnalyzing { return "analiziram…" }
        guard let lastAnalysis, !lastAnalysis.isEmpty else { return nil }
        return lastAnalysis.summary
    }

    // MARK: - Životni ciklus

    func start() {
        guard healthTask == nil else { return }
        liveEngine.invalidate()
        // Model loptice zna nedostajati iz bundla — to se mora vidjeti.
        if !liveEngine.isAvailable { ballStatus = "loptica: model ✗" }
        yoloDetector?.resetTracking()
        tableLock.reset()
        applyCalibrationROI()

        // Zdravlje se osvježava s glavnog reda u fiksnom ritmu — video red ga
        // samo puni brojkama.
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                self?.refreshHealth()
            }
        }

        Task { [weak self] in
            guard let self else { return }
            let granted = await Self.requestCameraAccess()
            guard granted else {
                self.publish(error: "Pristup kameri je odbijen. Uključi ga u Postavke → vTableTenis.")
                return
            }
            await self.configureAndRun()
        }
    }

    func stop() {
        buffering.isOn = false
        healthTask?.cancel()
        healthTask = nil
        rotationKeepAliveTask?.cancel()
        rotationKeepAliveTask = nil
        let hardware = self.hardware
        sessionQueue.async {
            if hardware.session.isRunning { hardware.session.stopRunning() }
        }
        isRunning = false
        isBuffering = false
    }

    /// Ponovno primijeni rotaciju — zove se kad se aplikacija vrati u prvi plan,
    /// jer AVFoundation zna resetirati kut preview konekcije.
    func reapplyRotation() {
        rotation?.refresh()
        rotationDescription = rotation?.description ?? "—"
    }

    /// Kratko "čuvaj kut": AVFoundation može pregaziti `videoRotationAngle`
    /// nekoliko stotina milisekundi nakon što sesija krene. Bez ovoga slika
    /// ostane u portretu iako je naš kut bio točan.
    private func startRotationKeepAlive() {
        rotationKeepAliveTask?.cancel()
        rotationKeepAliveTask = Task { [weak self] in
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self else { return }
                if self.rotation?.ensureApplied() == true {
                    self.rotationDescription = self.rotation?.description ?? "—"
                }
            }
        }
    }

    /// Izlaz iz aplikacije.
    ///
    /// Ovo je razvojna aplikacija — bez izlaza korisnik ostaje zaključan u
    /// prikazu preko cijelog ekrana (statusna traka i home indikator su skriveni).
    /// U App Storeu je programsko zatvaranje zabranjeno; ovdje je namjerno.
    func exitApp() {
        buffering.isOn = false
        if hardware.session.isRunning { hardware.session.stopRunning() }
        UIApplication.shared.perform(#selector(NSXPCConnection.suspend))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            exit(0)
        }
    }

    /// Snimi prsten i pokreni analizu.
    ///
    /// Snima se unaprijed (od pritiska). Dok se ne snima, delegat ne radi
    /// nikakav skupi posao i kamera drži punih 240 fps.
    func captureBurst(seconds: Double? = nil, analyze: Bool = true, completion: ((BurstReport) -> Void)? = nil) {
        guard store != nil else {
            publish(error: "Kamera još nije spremna.")
            return
        }
        guard health.canCapture else {
            publish(error: "Snimanje je pauzirano — uređaj se hladi. Pokušaj za pola minute.")
            return
        }
        // Dva bursta se ne smiju preklopiti: drugi bi resetirao prsten prvome
        // i oba bi na kraju snimila nekoliko frameova (točno taj kvar je viđen:
        // "3 frameova" u izvještaju).
        guard !isBurstRunning else {
            appendLog("snimanje je već u tijeku")
            return
        }
        isBurstRunning = true

        telemetry.noteBurst()
        isBuffering = true
        let nominalFPS = report?.frameRate ?? 240
        let duration = seconds ?? bufferSeconds
        let buffering = self.buffering

        Task { [weak self] in
            guard let self else { return }
            // Tijelo ovog taska naslijedilo je MainActor izolaciju, pa se
            // `isBurstRunning` smije postaviti izravno. Ugniježđeni `Task` bi
            // uhvatio `self` jako unutar closurea koji ga je uhvatio slabo —
            // Swift 6 to prijavljuje kao neslaganje vlasništva.
            defer {
                self.isBurstRunning = false
                // Vrati kameru na idle fps — čak i ako burst propadne.
                self.setFrameRate(self.idleFPS)
            }

            // 1. Prebaci kameru na 240 fps za burst.
            self.setFrameRate(self.burstFPS)

            // 2. Odmah pauziraj live tracking (buffering on) i pričekaj da se
            //    kamera stvarno ustali na 240 fps (settle) — inače prsten hvata
            //    još idle frameove na 60 fps.
            buffering.isOn = true
            try? await Task.sleep(for: .milliseconds(350))

            // 3. Reset prstena (odbaci settle frameove) i puni.
            await self.withStore { store in
                store.reset()
            }

            // Puni prsten dok stvarno nije pun (ili dok ne istekne rok).
            //
            // Namjerno NE oslanjamo se na jedno dugo `Task.sleep`: ako ono
            // završi prerano (otkazivanje taska, sistemski timer), snimka bi
            // imala 3 framea iako HUD pokazuje 240 fps — točno taj kvar je
            // viđen na uređaju ("3 frameova · 0.01 s"). Kratki koraci + provjera
            // stvarnog broja frameova su otporni na to.
            let capacity = await self.withStore { $0.capacity } ?? Int(nominalFPS * duration)
            let deadline = Date().addingTimeInterval(max(0.3, duration) + 2.0)
            var captured = 0
            while Date() < deadline {
                captured = await self.withStore { $0.count } ?? 0
                if captured >= capacity { break }
                try? await Task.sleep(for: .milliseconds(25))
            }

            // Gašenje snimanja i čitanje prstena također u jednom bloku —
            // tako je snimka konzistentna i ništa ne stigne upasti između.
            let frames = await self.withStore { store -> [YCbCrImage] in
                buffering.isOn = false
                return store.snapshot()
            } ?? []

            let burstReport = Self.summarize(frames: frames, nominalFPS: nominalFPS)

            self.isBuffering = false
            self.lastBurst = burstReport
            self.lastAnalysis = nil
            self.sceneLabels = []
            self.appendLog(burstReport.summary)
            self.refreshHealth()
            completion?(burstReport)

            if analyze {
                await self.runAnalysis(frames: frames, frameRate: nominalFPS)
            }
        }
    }

    /// Analiza bursta: putanja loptice, lukovi leta i Scene Map (oznake).
    private func runAnalysis(frames: [YCbCrImage], frameRate: Double) async {
        guard frames.count >= 16 else {
            appendLog("analiza: premalo frameova (\(frames.count))")
            return
        }
        isAnalyzing = true
        let started = Date()

        // Oznake (igrači, sto, mreža) dolaze **isključivo iz živog prolaza**
        // (`apply`). Stari Vision „Scene Map" prolaz je obrisan: označavao je
        // svakog čovjeka kao igrača (sudac, gledatelji) i nakon svakog bursta
        // prepisivao filtrirane žive oznake.
        let analysis = await Task.detached(priority: .userInitiated) {
            RallyAnalyzer.analyze(frames: frames, frameRate: frameRate)
        }.value

        isAnalyzing = false
        let elapsed = Date().timeIntervalSince(started)

        guard let analysis, !analysis.isEmpty else {
            appendLog(String(format: "analiza: loptica nije nađena (%.1f s, %d frameova)",
                             elapsed, frames.count))
            return
        }
        lastAnalysis = analysis
        appendLog(String(format: "analiza: %@ (%.1f s, %d kandidata)",
                         analysis.summary, elapsed, analysis.candidateCount))
    }

    /// Reset termalnog brojača — korisnik je pustio uređaj da se ohladi.
    func clearCooldown() {
        telemetry.clearCooldown()
        refreshHealth()
    }

    // MARK: - Preview i rotacija

    /// Predaj preview sloj kontroleru.
    ///
    /// - Parameter isInHierarchy: mora biti `true` — Apple vraća 0° iz rotation
    ///   koordinatora dok sloj nije u hijerarhiji prikaza.
    ///
    /// Kontroler rotacije se stvara **odmah**, bez uređaja: on tada već može
    /// primijeniti ručni kut i preuzeti kontrolu od zadanih 90° (portret).
    /// Uređaj se dojavi kasnije, kad kamera bude konfigurirana
    /// (`setDevice` → coordinator se tada stvori).
    func attach(previewLayer: AVCaptureVideoPreviewLayer, isInHierarchy: Bool) {
        // Namjerno bez IIFE closurea: `rotation ?? { ... }()` bi implicitno
        // uhvatio `self` jako, a `onLog` ga hvata slabo — Swift 6 to prijavljuje
        // kao neslaganje vlasništva.
        let controller: CaptureRotationController
        if let existing = rotation {
            controller = existing
        } else {
            let created = CaptureRotationController()
            created.onLog = { [weak self] line in
                Task { @MainActor in self?.appendLog(line) }
            }
            rotation = created
            controller = created
        }

        // Uređaj je možda već poznat (npr. preview se ponovno pojavi).
        controller.setDevice(hardware.device)
        controller.attach(previewLayer: previewLayer, isInHierarchy: isInHierarchy)
        rotationDescription = controller.description
    }

    /// Dodaj 90° na rotaciju previewa (za držače koji ne visi kako Apple misli).
    func cycleRotation() {
        guard let rotation else {
            appendLog("⚠️ rotacija još nije spremna — pričekaj da se kamera pokrene")
            return
        }
        rotation.cycleManualOffset()
        rotationDescription = rotation.description
    }

    func resetRotation() {
        rotation?.resetManualOffset()
        rotationDescription = rotation?.description ?? "—"
    }

    // MARK: - Kalibracija stola

    /// Uđi u kalibraciju: tapni 4 kuta stola redom.
    func enterCalibration() {
        calibration = .empty
        calibrationPlacedCount = 0
        calibrationMode = true
        appendLog("kalibracija: tapni 4 kuta (bližnji-lijevo → bližnji-desno → daljnji-desno → daljnji-lijevo)")
    }

    /// Tap u kalibracijskom modu — postavi sljedeći kut.
    func calibrationTapped(_ normalized: CGPoint) {
        guard calibrationMode, calibrationPlacedCount < 4 else { return }
        switch calibrationPlacedCount {
        case 0: calibration.nearLeft = normalized
        case 1: calibration.nearRight = normalized
        case 2: calibration.farRight = normalized
        case 3:
            calibration.farLeft = normalized
            calibration.isComplete = true
            calibrationPlacedCount = 4
            finishCalibration()
            return
        default: return
        }
        calibrationPlacedCount += 1
    }

    /// Odustani — vrati zadnju spremljenu kalibraciju.
    func cancelCalibration() {
        calibrationMode = false
        calibrationPlacedCount = 0
        calibration = TableCalibrationStore.load() ?? .empty
        applyCalibrationROI()
    }

    /// Spremi kalibraciju i primijeni je kao ROI za praćenje.
    func finishCalibration() {
        guard calibration.isComplete else { return }
        calibrationMode = false
        TableCalibrationStore.save(calibration)
        applyCalibrationROI()
        appendLog(String(format: "kalibracija spremljena · mreža na x=%.2f", calibration.netX))
    }

    /// Obriši kalibraciju (i vrati praćenje na cijeli kadar).
    func resetCalibration() {
        TableCalibrationStore.clear()
        calibration = .empty
        calibrationPlacedCount = 0
        calibrationMode = false
        applyCalibrationROI()
        appendLog("kalibracija obrisana")
    }

    private func applyCalibrationROI() {
        pointEngine.setNetX(calibration.isComplete ? calibration.netX : nil)
    }

    private func sideName(_ side: Player) -> String {
        side == .near ? "lijevo" : "desno"
    }

    /// Ručno: poen za lijevu stranu (mreža/aut koje automat ne vidi).
    func manualPointNear() {
        score = pointEngine.manualPoint(.near)
        appendLog("poen za lijevo (ručno)")
    }

    /// Ručno: poen za desnu stranu.
    func manualPointFar() {
        score = pointEngine.manualPoint(.far)
        appendLog("poen za desno (ručno)")
    }

    /// Resetiraj cijeli meč.
    func resetScore() {
        pointEngine.reset()
        score = pointEngine.scoreSnapshot
        appendLog("rezultat resetiran")
    }

    // MARK: - Snimanje normalnog videa (u galeriju)

    /// Delegat za završetak snimanja — postavlja se ovdje jer treba `self`.
    private lazy var recordingDelegate: MovieRecordingDelegate = {
        let delegate = MovieRecordingDelegate()
        delegate.onFinish = { [weak self] url, error in
            Task { @MainActor [weak self] in self?.finishRecording(url: url, error: error) }
        }
        return delegate
    }()

    /// Uključi/isključi snimanje normalnog videa (idle fps, ne grije).
    func toggleRecording() {
        if isRecording { stopRecording() } else { startRecording() }
    }

    func startRecording() {
        guard isRunning, !isRecording else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rallyref-\(Int(Date().timeIntervalSince1970)).mov")
        hardware.movieOutput.startRecording(to: url, recordingDelegate: recordingDelegate)
        isRecording = true
        appendLog("snimanje videa počelo")
    }

    func stopRecording() {
        guard isRecording else { return }
        hardware.movieOutput.stopRecording()
        // `didFinishRecordingTo` → finishRecording.
    }

    private func finishRecording(url: URL, error: Error?) {
        isRecording = false
        if let error {
            appendLog("snimanje nije uspjelo: \(error.localizedDescription)")
            return
        }
        saveToPhotos(url: url)
    }

    private func saveToPhotos(url: URL) {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .authorized || status == .limited {
            performPhotoSave(url)
        } else {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] newStatus in
                Task { @MainActor in
                    if newStatus == .authorized || newStatus == .limited {
                        self?.performPhotoSave(url)
                    } else {
                        self?.appendLog("nema dozvole za galeriju — video nije spremljen")
                    }
                }
            }
        }
    }

    private func performPhotoSave(_ url: URL) {
        PHPhotoLibrary.shared().performChanges({
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }, completionHandler: { [weak self] success, error in
            Task { @MainActor in
                if success {
                    self?.appendLog("video spremljen u galeriju")
                } else {
                    self?.appendLog("ne mogu spremiti u galeriju: \(error?.localizedDescription ?? "?")")
                }
            }
        })
    }

    /// Zaključaj ili otključaj fokus.
    ///
    /// Trajni autofokus je zadani režim; zaključavanje ima smisla na stativu kad
    /// je kadar fiksan i ne želimo da AF "diše" tijekom snimanja.
    func toggleFocusLock() {
        let wasLocked = hardware.isFocusLocked
        if wasLocked {
            hardware.unlockFocus()
        } else {
            hardware.lockFocus()
        }
        focusDescription = hardware.isFocusLocked ? "zaključan" : "auto"
        appendLog("fokus: \(focusDescription)")
    }

    func logPreviewDiagnostics(_ line: String) {
        appendLog(line)
    }

    // MARK: - Konfiguracija

    private func configureAndRun() async {
        let shutter = shutterDenominator
        let hardware = self.hardware

        do {
            let configuration = try await Task.detached(priority: .userInitiated) {
                try Self.configureSession(hardware, shutterDenominator: shutter)
            }.value

            applyConfiguration(configuration)

            // Delegat se postavlja S GLAVNOG REDA, a ne unutar konfiguracije:
            // `self` je `@MainActor` pa se ne smije prenositi u `Task.detached`.
            // Bez ovoga izlaz postoji, ali nitko ne prima frameove — kamera
            // "radi", a fps je 0 i prsten ostaje prazan.
            hardware.videoOutput.setSampleBufferDelegate(self, queue: outputQueue)

            await Task.detached(priority: .userInitiated) {
                if !hardware.session.isRunning { hardware.session.startRunning() }
            }.value

            isRunning = true
            // Konfiguracija postavlja 240 fps — odmah spusti na idle (60 fps)
            // da senzor ne gori dok se ne snima. 240 fps se vraća u burstu.
            setFrameRate(idleFPS)
            // Sesija je pokrenula — preview konekcija sada sigurno postoji, pa
            // ponovno primijeni kut (prvi pokušaj je mogao biti preran).
            rotation?.refresh()
            rotationDescription = rotation?.description ?? "—"
            startRotationKeepAlive()
            refreshHealth()
        } catch {
            publish(error: error.localizedDescription)
        }
    }

    private func applyConfiguration(_ result: SessionConfiguration) {
        let configuration = result.report
        report = configuration
        log = configuration.log + result.connectionLog

        let frameStore = FrameStore(
            frameRate: configuration.frameRate,
            seconds: bufferSeconds,
            workingWidth: workingWidth,
            workingHeight: workingHeight
        )
        store = frameStore
        telemetry.reconfigure(nominalFrameRate: configuration.frameRate, capacity: frameStore.capacity)
        servo.configure(
            ISOAutoservoConfig(
                minISO: configuration.isoRange.lowerBound,
                maxISO: configuration.isoRange.upperBound
            ),
            initialISO: (configuration.isoRange.lowerBound + configuration.isoRange.upperBound) / 3,
            shutterDenominator: configuration.shutterDenominator
        )

        // Kamera je konfigurirana — uređaj je sada poznat, pa coordinator
        // rotacije može krenuti i primijeniti ispravan kut.
        rotation?.setDevice(hardware.device)
        rotationDescription = rotation?.description ?? "—"

        appendLog(String(format: "prsten %d frameova, %.0f MB",
                         frameStore.capacity, Double(frameStore.memoryFootprint) / (1024 * 1024)))
    }

    private func reconfigureExposure() {
        // Auto-ekspozicija: shutter/ISO vodi sustav, ništa se ne mijenja ručno.
    }

    // MARK: - Pomoćno

    /// Pročitaj/promijeni prsten na izlaznom redu koji ga posjeduje.
    private func withStore<T: Sendable>(_ body: @escaping @Sendable (FrameStore) -> T) async -> T? {
        guard let store else { return nil }
        return await withCheckedContinuation { continuation in
            outputQueue.async {
                continuation.resume(returning: body(store))
            }
        }
    }

    private static func requestCameraAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .video) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private static func summarize(frames: [YCbCrImage], nominalFPS: Double) -> BurstReport {
        guard let first = frames.first, let last = frames.last, frames.count >= 2 else {
            return BurstReport(
                frames: frames.count, durationSeconds: 0, measuredFPS: 0,
                droppedFrames: 0, medianLuma: 0, saturatedFraction: 0
            )
        }
        // Svaki frame je jedan vremenski korak na nominalnom fps-u.
        let duration = Double(frames.count - 1) / nominalFPS
        let median = frames
            .map { LumaExtractor.medianLuma($0.luma) }
            .sorted()[frames.count / 2]
        let saturated = frames.reduce(0) { partial, frame in
            partial + (frame.luma.contains(240) ? 1 : 0)
        }
        _ = first
        _ = last
        return BurstReport(
            frames: frames.count,
            durationSeconds: duration,
            measuredFPS: duration > 0 ? Double(frames.count - 1) / duration : 0,
            droppedFrames: 0,
            medianLuma: median,
            saturatedFraction: Double(saturated) / Double(frames.count)
        )
    }

    func refreshHealth() {
        let snapshot = telemetry.snapshot()
        var healthSnapshot = healthMonitor.snapshot(
            measuredFPS: snapshot.measuredFPS,
            warnings: snapshot.warnings,
            bufferedFrames: snapshot.bufferedFrames,
            droppedFrames: snapshot.droppedFrames,
            burstsSinceCooldown: snapshot.burstsSinceCooldown,
            thermalState: ProcessInfo.processInfo.thermalState,
            pressureLevel: hardware.pressureLevel
        )
        healthSnapshot.iso = snapshot.iso
        healthSnapshot.bufferMemoryMB = bufferMemoryMB
        healthSnapshot.nominalFrameRate = snapshot.nominalFrameRate
        isTooDark = servo.isTooDark
        health = healthSnapshot
        adaptShutterIfNeeded()
    }

    /// Prebaci kameru na drugi frame rate i ažuriraj metar (60 ↔ 240).
    private func setFrameRate(_ fps: Double) {
        hardware.setFrameRate(fps)
        telemetry.setNominalFrameRate(fps)
        refreshHealth()
    }

    /// Automatsko popuštanje shuttera kad je pretamno.
    ///
    /// Na zaključanih 1/1000 s u slabom svjetlu ISO udari u maksimum, a na
    /// maksimalnom ISO-u senzor fizički ne može držati 240 fps — padne na ~40.
    /// Popuštanjem shuttera (duža ekspozicija) u svaki frame uđe više svjetla,
    /// ISO padne i fps se oporavi. Cijena je malo zamućenja lopte — ali vidljiva
    /// lopta na 240 fps vrijedi više nego crna slika na 1/1000 s.
    private func adaptShutterIfNeeded() {
        guard isTooDark, shutterDenominator > adaptiveShutterMinimum else { return }
        guard Date().timeIntervalSince(lastShutterAdapt) > 1.5 else { return }
        lastShutterAdapt = Date()
        let next = max(adaptiveShutterMinimum, shutterDenominator / 2)
        let previous = shutterDenominator
        shutterDenominator = next
        appendLog("premalo svjetla — shutter popušten s 1/\(previous) na 1/\(next) s (za vratiti: podigni u traci)")
    }

    func intrinsicsReport() -> String? {
        guard let intrinsics else { return nil }
        return String(format: "fx %.0f, fy %.0f, c(%.0f, %.0f) @ %dx%d",
                      intrinsics.fx, intrinsics.fy, intrinsics.cx, intrinsics.cy,
                      intrinsics.referenceWidth, intrinsics.referenceHeight)
    }

    /// Sanduk za prijenos log-linija s video reda (vidi `LogRelay`).
    lazy var logRelay = LogRelay(target: self)

    fileprivate func appendLog(_ line: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.appendLog(line) }
            return
        }
        log.append(line)
        if log.count > 140 { log.removeFirst(log.count - 140) }
    }

    private func publish(error message: String) {
        lastError = message
        appendLog("greška: \(message)")
        refreshHealth()
    }

    // MARK: - Konfiguracija sesije (izvan glavnog reda)

    struct SessionConfiguration: Sendable {
        var report: CaptureConfigurationReport
        var connectionLog: [String]
    }

    private nonisolated static func configureSession(
        _ hardware: CameraHardware,
        shutterDenominator: Int32
    ) throws -> SessionConfiguration {
        let session = hardware.session
        let videoOutput = hardware.videoOutput
        var connectionFormatLog: String?

        // .inputPriority je obavezan: zadani preset .high sili 1080p30 i tiho
        // pregazi naš activeFormat s 240 fps.
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        session.sessionPreset = .inputPriority

        if session.inputs.isEmpty {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                throw CaptureSetupError.noHighSpeedFormat(available: ["nema stražnje širokokutne kamere"])
            }
            hardware.device = device

            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                throw CaptureSetupError.cannotLockDevice("ne mogu dodati ulaz kamere")
            }
            session.addInput(input)
        }

        guard let device = hardware.device else {
            throw CaptureSetupError.noHighSpeedFormat(available: ["uređaj nije pronađen"])
        }

        if session.outputs.isEmpty {
            let requestedFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: requestedFormat
            ]
            // Kasni frameovi se bacaju, ne čekaju — bolje izgubiti frame nego
            // zaglaviti red i lažno prijaviti 240 fps.
            videoOutput.alwaysDiscardsLateVideoFrames = true
            guard session.canAddOutput(videoOutput) else {
                throw CaptureSetupError.cannotLockDevice("ne mogu dodati video izlaz")
            }
            session.addOutput(videoOutput)

            // Provjeri je li traženi format uopće podržan: ako nije, cijela
            // analiza radi na nuli, a HUD i dalje pokazuje 240 fps.
            let supported = videoOutput.availableVideoPixelFormatTypes
            connectionFormatLog = supported.contains(requestedFormat)
                ? "izlaz: 420f (bi-planar) podržan"
                : "⚠️ izlaz: 420f NIJE podržan — dostupno: \(supported)"

            // Drugi izlaz za snimanje normalnog videa u galeriju.
            if session.canAddOutput(hardware.movieOutput) {
                session.addOutput(hardware.movieOutput)
            }
        }

        let configuration = try CaptureConfigurator.configure(device, shutterDenominator: shutterDenominator)

        // EIS mora pasti prije analize geometrije; intrinsics idu s tim u paketu.
        var connectionLog = CaptureConfigurator.configureOutputConnections(videoOutput.connections)
        if let connectionFormatLog { connectionLog.insert(connectionFormatLog, at: 0) }

        hardware.startContinuousAutoFocus()

        return SessionConfiguration(report: configuration, connectionLog: connectionLog)
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

extension CameraController: AVCaptureVideoDataOutputSampleBufferDelegate {

    /// Ovo se izvršava na izlaznom (video) redu — zato je `nonisolated` i dira
    /// isključivo `Sendable` sanduke. Glavno stanje se mijenja kroz `Task`.
    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timestamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        guard timestamp.isFinite else { return }

        telemetry.recordFrame(timestamp: timestamp)
        let frameIndex = telemetry.nextFrameIndex()

        if buffering.isOn, let store = storeHolder.store {
            // Punjenje prstena je jedini skupi posao i radi se samo dok se snima.
            if let luma = store.ingest(pixelBuffer: pixelBuffer, timestamp: timestamp) {
                telemetry.reportBuffered(frames: store.count)
                if frameIndex % servoStride == 0 {
                    applyServoDecision(measuredLuma: luma, timestamp: timestamp)
                }
            } else if telemetry.shouldLogIngestFailure() {
                // Frame je stigao, ali ga ne možemo pročitati — ispiši točno
                // što je u njemu (format, broj ravnina, dimenzije).
                let description = Self.describe(pixelBuffer)
                Task { @MainActor [weak self] in
                    self?.appendLog("⚠️ frame nije upotrebljiv: \(description)")
                }
            }
        } else if frameIndex % (servoStride * 2) == 0 {
            // Kad se ne snima, za ISO servo je dovoljan mali uzorak (64×64).
            if let small = LumaExtractor.extract(from: pixelBuffer, side: 64) {
                applyServoDecision(measuredLuma: LumaExtractor.meanLuma(small), timestamp: timestamp)
            }
        }

        // Intrinsics su konstantni kroz sesiju — dohvatimo ih prvom prilikom.
        if !telemetry.hasIntrinsics, let read = CameraIntrinsicsReader.read(from: sampleBuffer) {
            telemetry.markIntrinsicsRead()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.intrinsics = read
                self.appendLog("intrinsics: \(self.intrinsicsReport() ?? "nepoznato")")
            }
        }

        // Loptica — **dva režima**, ovisno o tome miruje li telefon.
        //
        // U ruci: YOLO po kadru na 1280 (oblik loptice je dovoljan dok je kadar
        // kratak i oštar). Na stativu: model koji gleda **tri kadra odjednom** i
        // traži lopticu po tragu — to je jedino što radi na razmazanoj loptici.
        //
        // Inferencija je **izvan video reda**: prije je blokirala red ~15 ms po
        // kadru (izmjereno), pa je kamera padala na ~60 fps.
        if !buffering.isOn, frameIndex % liveStride == 0 {
            let buffer = SendableBuffer(buffer: pixelBuffer)
            let mode = currentBallMode
            Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else { return }

                switch mode {
                case .handheld:
                    guard let overlay = self.liveEngine.process(pixelBuffer: buffer.buffer) else { return }
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        // **Bez kapije**: loptica se prati gdje je model nađe, na
                        // zahtjev korisnika. Kapija po stolu je uklonjena jer je
                        // skrivala lopticu i dok je u igri — preciznost sada nosi
                        // sam model (mAP50 0,95) i tracker.
                        self.liveOverlay = overlay
                        self.ballStatus = overlay.statusLine
                    }

                case .static:
                    let shape = self.staticBall?.detect(pixelBuffer: buffer.buffer)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        guard let shape else {
                            self.liveOverlay = nil
                            self.ballStatus = (self.staticBall?.isAvailable ?? false)
                                ? "loptica — (statično)"
                                : "loptica — (model statičnog ✗)"
                            return
                        }
                        self.liveOverlay = LiveTrackingEngine.Overlay(
                            position: shape.position,
                            tail: [],
                            isTracking: true
                        )
                        self.ballStatus = shape.isPredicted
                            ? "loptica ~ predviđeno"
                            : String(format: "loptica ✓ statično · %.2f", shape.confidence)
                    }
                }
            }
        }

        // Igrači: YOLO na Neural Engineu (isti pristup kao Hailo primjer na
        // Raspberry Pi). Inferencija sama određuje tempo — pokreće se čim
        // prethodni poziv završi, pa kadar nikad ne čeka na model.
        //
        // Svaki drugi kadar: igrači se ne mijenjaju tako brzo, a Neural Engine
        // je tada slobodan za **lopticu**, koja je jedina vremenski kritična
        // (14,9 ms na 1280 prema 3,3 ms na 640).
        playersFrame += 1
        if !buffering.isOn, playersFrame % 2 == 0, let detector = yoloDetector, detector.beginWork() {
            let buffer = SendableBuffer(buffer: pixelBuffer)
            Task.detached(priority: .userInitiated) { [weak self] in
                let detections = detector.detectAndTrack(pixelBuffer: buffer.buffer)
                let stats = detector.statsSnapshot()
                await MainActor.run { [weak self] in
                    self?.apply(detections, stats: stats)
                }
                detector.endWork()
            }
        }

        // Stol kao poligon: segmentacija je skuplja od detekcije (maska 160×160
        // pa obris), a obris stola se ne mijenja tako brzo — zato svaki treći
        // kadar. Pokreće se neovisno o detekciji igrača, pa `busy` unutar
        // modela sam preskoči kadar ako prethodni još traje.
        segmentationFrame += 1
        if !buffering.isOn, segmentationFrame % 3 == 0, let segmentation = tableSegmentation {
            let buffer = SendableBuffer(buffer: pixelBuffer)
            Task.detached(priority: .utility) { [weak self] in
                let shape = segmentation.detect(pixelBuffer: buffer.buffer)
                await MainActor.run { [weak self] in
                    self?.tablePolygon = shape?.polygon ?? []
                }
            }
        }

        // UI osvježavamo 4× u sekundi, a ne 240×.
        if telemetry.shouldPublishHealth(timestamp: timestamp) {
            Task { @MainActor [weak self] in
                self?.refreshHealth()
            }
        }
    }

    /// Razdvoji detekcije na igrače za stolom i sto, pa sastavi oznake za crtanje.
    ///
    /// Sto i mreža **ne** dobivaju okvir (osno poravnat okvir ne prati
    /// perspektivu ploče) — crta se samo natpis ispod stola, a mreža dolazi iz
    /// vlastite klase modela.
    private func apply(_ detections: [YOLODetection], stats: YOLODetector.Stats) {
        guard let map = yoloDetector?.model.classMap else { return }

        let tables = detections.filter {
            $0.classIndex == map.table && $0.confidence >= YOLOModel.minTableConfidence
        }
        let persons = detections.filter {
            $0.classIndex == map.person && $0.confidence >= YOLOModel.minPersonConfidence
        }
        // Reket i mreža postoje samo u treniranom modelu; COCO ih nema.
        let rackets = map.racket.map { index in detections.filter { $0.classIndex == index } } ?? []
        let nets = map.net.map { index in detections.filter { $0.classIndex == index } } ?? []

        let region = tableLock.update(table: tables)

        guard let region else {
            // **Bez stola nema igrača.** Bez stola se ne zna ko je za stolom, a
            // svaka osoba bi se prikazala kao igrač (sudac, gledatelji) — točno
            // kvar koji je korisnik prijavio. Radije ne prikazujemo ništa i
            // kažemo zašto, nego da lažemo.
            //
            // Uz to se ispisuje najbolja pouzdanost stola **prije** kapije:
            // razlikuje „model sto ne vidi u ovom kadru" (0,00) od „vidi ga
            // preslabo" (npr. 0,22).
            sceneLabels = []
            detectorStatus = String(
                format: "sto ✗ (max %.2f) · osoba %d",
                stats.bestTableConfidence,
                persons.count
            )
            return
        }

        // **Igrač je onaj koji drži reket** — sve ostalo oko stola je nebitno.
        // Reket je dokaz koji geometrija ne može krivotvoriti: sjedeći
        // gledatelj iza stola ima isto preklapanje sa stolom kao igrač.
        //
        // **Nema reketa → nema igrača.** Prije je ovdje bio geometrijski
        // fallback i on je označavao sjedećeg gledatelja kao igrača — točno ono
        // što korisnik ne želi. Lažna oznaka je gora od nikakve: bez oznake se
        // zna da model nije našao reket, a s lažnom se ne zna ništa.
        let players = PlayersWithRacket.filter(persons: persons, rackets: rackets)
        let mode = rackets.isEmpty ? "bez reketa" : "reket"

        var labels = players.map { SceneLabel($0, kind: .player) }

        // Natpisi stola i mreže idu **ispod stola**: sto lijevo od sredine,
        // mreža na svom mjestu. Dosad se natpis mreže crtao ispod **vlastitog**
        // okvira, a mreža je usred stola — pa je padao na ploču.
        labels.append(SceneLabel(
            kind: .table,
            rect: Self.labelPoint(region.tableLabelAnchor),
            trackID: region.trackID,
            confidence: region.confidence
        ))

        if let net = nets.max(by: { $0.confidence < $1.confidence }) {
            // Vodoravno: mjesto mreže od modela (točnije od sredine stola).
            // Okomito: dno stola, da natpis ne prekriva ploču.
            labels.append(SceneLabel(
                kind: .net,
                rect: Self.labelPoint(CGPoint(x: net.rect.midX, y: region.rect.maxY)),
                trackID: net.trackID,
                confidence: net.confidence
            ))
        } else {
            labels.append(SceneLabel(
                kind: .net,
                rect: Self.labelPoint(region.netLabelAnchor),
                confidence: region.confidence
            ))
        }

        sceneLabels = labels
        detectorStatus = "sto ✓ \(Int((region.confidence * 100).rounded()))% "
            + "· igrača \(players.count)/\(persons.count)·\(mode)"
    }

    /// Točka natpisa: pravokutnik **bez površine**.
    ///
    /// Crtanje tada stavlja pločicu po sredini te točke i ispod nje (jer sto i
    /// mreža ne dobivaju okvir), pa se natpis može odvojiti od objekta — što je
    /// nužno kod mreže, koja je usred stola.
    private static func labelPoint(_ anchor: CGPoint) -> CGRect {
        CGRect(origin: anchor, size: .zero)
    }

    private nonisolated static func describe(_ pixelBuffer: CVPixelBuffer) -> String {
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let fourCC = String(format: "%c%c%c%c",
                            (format >> 24) & 0xFF, (format >> 16) & 0xFF,
                            (format >> 8) & 0xFF, format & 0xFF)
        return "format \(fourCC) · \(CVPixelBufferGetPlaneCount(pixelBuffer)) ravnina · "
            + "\(CVPixelBufferGetWidth(pixelBuffer))×\(CVPixelBufferGetHeight(pixelBuffer))"
    }

    private nonisolated func applyServoDecision(measuredLuma: Double, timestamp: Double) {
        // Auto-ekspozicija: servo je isključen — ekspoziciju vodi sustav.
        // Ovdje se ništa ne mijenja (faza mjerenja brzine bi to koristila).
    }
}
