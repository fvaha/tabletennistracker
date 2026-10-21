# RallyRef — iPhone analizator stolnog tenisa (plan implementacije)

> **Za Hermesa:** Plan izvršavaj task-po-task kroz `subagent-driven-development` (svježi subagent po tasku, dvije recenzije: spec-compliance pa code-quality). Taskovi Faze 0 i 1 su spremni za izvršavanje; Faze 2–6 dobivaju detaljnu razradu kad dođemo do njih.

**Cilj:** Jedna precizna iOS aplikacija koja s jednog iPhonea (240 fps) prati lopticu, mjeri brzinu, detektira događaje (skok, mreža, rub), dosuđuje poen i vodi rezultat po ITTF pravilima — uz TTNet-stil "Scene Map" overlay koji označava što je što (loptica, stol, mreža, igrači, semafor).

**Arhitektura (3 sloja):**
1. **Capture** — 1080p240, zaključana ekspozicija 1/1000 s, auto-ISO servo, EIS off, ring buffer.
2. **Percepcija** — detekcija loptice (BlurBall/HRNet, MIT, pretrenirani TT utezi) + blur kao *kalibrirani brzinomjer*; TTNet-stil multi-task glava (segmentacija + event spotting) kao nadogradnja.
3. **Fuzija i pravila** — balistički fit kroz lukove leta (daje pod-frame preciznost), deterministički ITTF rules-engine, i **reconciliacija s OCR-om semafora** (TTNet sam priznaje da čisti score nije pouzdan iz događaja — zato čita semafor).

**Tech stack:** Swift 6.4 / Xcode 27, `RallyCore` Swift Package (platform-neutral, testira se `swift test` bez uređaja), AVFoundation za capture, Core ML + Vision za inferenciju/OCR, Python 3 + PyTorch + `coremltools` za trening i konverziju.

**Ključna odluka:** *assert + review*, nikad tihi pogodak. Svaka odluka o poenu nosi `confidence`, `reason_code` i `evidence_frames`. Neslaganje s OCR-om semafora → rally se označava "za provjeru" i traži potvrdu.

---

## 0. Status (ažurirano nakon izgradnje)

| Faza | Status | Dokaz |
|---|---|---|
| 0 — Capture app | 🟡 kod napisan i builda se; **nije pokrenut na uređaju** | `xcodebuild` 0 grešaka (simulator + uređaj bez potpisa) |
| 1 — Geometrija, praćenje, brzina | ✅ implementirano i testirano; **verificirano na pravoj 240 fps snimci** | 162 testa; skok na frameu 878 = referenca → `docs/VERIFICATION.md` |
| 2 — Događaji i pravila | ✅ logika i testovi gotovi, **nije spojeno na snimku** (treba kalibracija kamere za klip) | 60+ testova pravila i atribucije poena |
| 3 — Statistika i izvoz | ⬜ nije početo | — |
| 4 — BlurBall Core ML | ⬜ nije početo; **blokira živi režim** (14 ms/frame vs 4,2 ms budžet) | mjerenje u `docs/VERIFICATION.md` |
| 5 — TTNet Scene Map | ⬜ nije početo | — |
| 6 — Stereo i spin | ⬜ nije početo | — |

**Stvarni raspored datoteka (odstupanja od prvotnog plana):**

- `RallyCore/Capture/` — `CaptureFormatChooser`, `FrameRateMeter`, `ISOAutoservo`, `LumaRingBuffer`
- `RallyCore/Vision/` — `YCbCrImage` (+ `PlaneResampler`), `BackgroundModel`, `BallCandidateDetector`, `BallTracker` *(plan ih je zvao `Detect/`; `Vision/` je točniji naziv jer sloj radi na slikama, ne samo na detekciji)*
- `RallyCore/Events/` — `RallyEvent`, `BounceDetector`, `StrokeDetector` (+ `NetHitDetector`), `ArcSegmenter`
- `RallyCore/Geometry/` — `Vector2/3`, `TableModel`, `BallSpec`, `CameraIntrinsics`, `Homography`, `CameraPose` (+ `PinholeCamera`), `CameraPoseFitter`, `TableGeometry`
- `RallyCore/Physics/` — `BallisticFitter`, `SpeedEstimator`
- `RallyCore/Rules/` — `IttfRules` (+ `ScoreState`), `PointAttributor` (+ `ScoreReconciler`)
- `RallyCore/Util/` — `Matrix3`, `LinearSolver`, `LevenbergMarquardt`
- `App/Capture/` — `CaptureConfigurator`, `CameraController`, `LumaExtractor`, `FrameStore` *(plan: `FrameRingBuffer`; `FrameStore` je točniji jer drži i prsten i izvlačenje framea)*, `CameraIntrinsicsReader`, `CaptureHealthMonitor`
- `Core/Sources/rallyctl/` — **novo, nije bilo u planu:** CLI harness za offline verifikaciju na snimkama

**Dvije stvari naučene tijekom izgradnje koje mijenjaju plan:**

1. **Kroma je interleaved i boja je jača od svjetline.** Detekcija radi na YCbCr, a razlike koje razlikuju lopticu od podloge su linearne u kromi (`Δ(R−G) = 0.344·ΔCb + 2.116·ΔCr`). Zato `BallAppearancePolicy` ima `.orange`, `.white` i `.auto` — ista detekcija radi za obje boje loptice.
2. **iOS dostavlja `cameraIntrinsicMatrix`** uz frameove dok je EIS isključen. To znači da fokalna duljina nije procjena iz FOV-a (±5%) nego izmjereni podatak — a fokalna duljina izravno skalira dubinu i time brzinu. `CameraIntrinsicsReader` to čita; `CaptureConfigurator.configureOutputConnections` to uključuje zajedno s gašenjem EIS-a.

---

## 1. Što uzimamo iz kojeg projekta

| Projekt | Licenca | Što uzimamo | Kako |
|---|---|---|---|
| **openspin** (`JamesQFreeman/openspin`) | ⚠️ **bez licence** | Capture konfiguracija 1080p240 + zaključana ekspozicija i auto-ISO servo; `LumaRingBuffer` (512² luma, 1.5 s); `CameraController` burst disciplina protiv throttlinga; `BallFinder` (bright disk + edge QC); `BallTrack` (motion candidates, `estimateVelocity`, `splitPasses`); `Rally` (`detect`, `track`, `splitAtBounces`, `speeds`, `polyFitEval`); `camera_pose.py` (kamera iz geometrije stola); `spin_streak.py` (spin iz blur streaka) | **Referentna implementacija** — algoritmi se portaju/pišu vlastito, ne kopiraju verbatim. Kod je dobar i provjeren (parity fixtures), ali nema licencu → vidi Rizike. |
| **TTNet** (`maudzung/TTNet-…-Pytorch`) | ⚠️ **bez licence, NEMA objavljenih utega** | Arhitektura: 9-frame stack → global ball → local ball refine → event spotting (bounce/net) → semantička segmentacija (stol/igrač/semafor). Ideja semafora kao izvora ground-truth score-a. | Uzimamo **dizajn**, ne kod. Treba vlastiti trening (vidi §5). |
| **BlurBall** (`cogsys-tuebingen/blurball`) | MIT ✅ | **Pretrenirani utezi** za stolni tenis (BlurBall + WASB + TrackNetV2 + Monotrack + DeepBall). Joint detekcija pozicije **i** motion blura (orijentacija + duljina) → blur nosi informaciju o brzini. Dataset 64k frameova s blur atributima. | Glavni detektor (Faza 4). Utezi s NextClouda, repo MIT. |
| **WASB-SBDT** (`nttcom/WASB-SBDT`) | MIT ✅ | Heatmap detektor, backbone za BlurBall; `dataset_loader`, `postprocessor` obrasci. | Zajedno s BlurBall. |
| **Extended OpenTTGames** (`moamal01/table_tennis_data`) | CC BY-NC-SA 4.0 ⚠️ | **Frame-accurate oznake udaraca** (forehand/backhand + podtipovi), posture, i **ishod poena (point outcome)** — jedini javni set s labelama "kome je poen". | Trening event/outcome glave (Faza 5). Nekomercijalno. |
| **OpenTTGames** (`lab.osai.ai`, torrent) | CC BY-NC-SA 4.0 ⚠️ | 5 train + 7 test videa, 120 fps full HD, bounce/net eventi, koordinate loptice, maske (ljudi/stol/semafor). 38.7k train / 9.5k val / 7.3k test uzoraka. | Trening + regresijski benchmark. Nekomercijalno. |
| **ckjellson/tt_tracker** | MIT ✅ | 3D track s dvije kamere, trilateracija, analiza udaraca/skokova. | Faza 6 (stereo, drugi iPhone). |
| **PingPongCourt** (`EtaiWilentzik`) | ⚠️ bez licence | UX ideje: heatmap po 8 zona stola, "longest rally", speed overlay, izvještaj. | Samo dizajn UI-a. |

---

## 2. Struktura repozitorija

> Pravilo: **nema monolitnih datoteka.** Jedna datoteka = jedna odgovornost. UI je tanki sloj; sva logika ide u `RallyCore`.

```
PingPong/
├─ .hermes/plans/
├─ docs/
│  ├─ ARCHITECTURE.md            # dijagrami toka podataka
│  ├─ GEOMETRY.md                # model stola, kalibracija, točnosti
│  ├─ RULES.md                   # ITTF tablica odluka + reason codevi
│  └─ DATA_LICENSES.md           # što smijemo, što ne (NC klauzule!)
├─ ios/
│  ├─ RallyRef.xcodeproj
│  ├─ App/                                  # samo UI + iOS-only stvari
│  │  ├─ RallyRefApp.swift
│  │  ├─ Capture/CaptureConfigurator.swift   # 1080p240, shutter/ISO/EIS lock
│  │  ├─ Capture/CameraController.swift
│  │  ├─ Capture/FrameRingBuffer.swift
│  │  ├─ Capture/CaptureHealthMonitor.swift  # realni fps, drop frameovi, termalno
│  │  ├─ Calibration/TableCornerPicker.swift
│  │  ├─ Calibration/CalibrationStore.swift
│  │  ├─ Calibration/CalibrationView.swift
│  │  ├─ Live/LivePreviewView.swift
│  │  ├─ Live/SceneMapOverlayView.swift     # "što je što" oznake
│  │  ├─ Live/ScoreBarView.swift
│  │  ├─ Review/RallyReviewView.swift       # instant-replay + odluka + reason
│  │  ├─ Review/EvidenceStripView.swift     # frameovi-dokaz oko spornog događaja
│  │  ├─ Stats/StatsView.swift
│  │  ├─ Stats/HeatmapView.swift            # 8 zona stola
│  │  ├─ Export/OverlayRenderer.swift       # AVAssetWriter overlay video
│  │  ├─ Export/RallyExporter.swift         # JSON + mp4
│  │  ├─ Ocr/VisionScoreboardReader.swift   # implementira ScoreboardReading protokol
│  │  └─ Model/CoreMLBallDetector.swift     # implementira BallDetecting protokol
│  ├─ Core/                                 # Swift Package — testira se bez uređaja
│  │  ├─ Package.swift
│  │  ├─ Sources/RallyCore/
│  │  │  ├─ Geometry/TableModel.swift        # 2.74 × 1.525 × 0.76 m, mreža 0.1525
│  │  │  ├─ Geometry/Homography.swift        # 4 kuta → metrička ravnina
│  │  │  ├─ Geometry/CameraPose.swift        # 5-DOF fit (yaw/pitch/roll/f) + rms
│  │  │  ├─ Geometry/Projection.swift
│  │  │  ├─ Detect/BallFinder.swift          # bright-disk + edge QC (Faza 1)
│  │  │  ├─ Detect/BallTracker.swift         # asocijacija + coasting
│  │  │  ├─ Detect/BallDetecting.swift       # protokol (zamjenjiv s Core ML)
│  │  │  ├─ Detect/BlurCue.swift             # blur → brzina (Faza 4)
│  │  │  ├─ Physics/BallisticFitter.swift    # g=9.81, opcionalno drag/Magnus
│  │  │  ├─ Physics/SpeedEstimator.swift     # monokularna dubina preko radijusa
│  │  │  ├─ Events/ArcSegmenter.swift        # lukovi leta + skokovi
│  │  │  ├─ Events/BounceDetector.swift      # skok na stolu (u/izvan poligona)
│  │  │  ├─ Events/NetHitDetector.swift
│  │  │  ├─ Events/StrokeDetector.swift      # kontakt reketom
│  │  │  ├─ Rules/IttfRules.swift            # servis, deuce, 11, izmjena strana
│  │  │  ├─ Rules/ScoreState.swift
│  │  │  ├─ Rules/PointAttributor.swift      # tablica odluka + reason codevi
│  │  │  ├─ Rules/ScoreReconciler.swift      # naš score vs OCR semafora
│  │  │  ├─ Ocr/ScoreboardReading.swift      # protokol (Vision impl. u App/)
│  │  │  ├─ Data/RallyRecord.swift           # Codable JSON shema
│  │  │  ├─ Data/Stats.swift
│  │  │  └─ Util/Geometry2D.swift, Util/Numerics.swift, Util/Median.swift
│  │  └─ Tests/RallyCoreTests/               # + Fixtures/ (golden frameovi)
│  └─ Fixtures/                              # dijeljeni testni frameovi i expected.json
├─ ml/
│  ├─ datasets/README.md                     # linkovi + licence + size
│  ├─ train/                                 # TTNet multi-task (PyTorch)
│  ├─ convert/                               # coremltools + parity testovi
│  └─ bench/                                 # benchmark na OpenTTGames test setu
└─ tools/
   └─ drop_test.md                           # protokol verifikacije (vidi §7)
```

---

## 3. Faza 0 — Capture app (rizik #1, riješiti prvo)

**Cilj faze:** dokazati da iPhone na 240 fps daje upotrebljive frameove (oštra loptica, stabilan fps, bez bandinga) i da možemo snimiti burst od 5 s u ring buffer. **Ovo je 90% rizika projekta i mora pasti prvo.**

### Task 0.1: Kostur projekta i paketa
**Fajlovi:** `ios/RallyRef.xcodeproj`, `ios/Core/Package.swift`, `ios/Core/Sources/RallyCore/Geometry/TableModel.swift`, `ios/Core/Tests/RallyCoreTests/TableModelTests.swift`
- `Package.swift`: platforme `.macOS(.v14), .iOS(.v17)`, jedan target `RallyCore`, test target.
- `TableModel.swift`: konstante `length = 2.74`, `width = 1.525`, `surfaceHeight = 0.76`, `netHeight = 0.1525`, `netOverhang = 0.1525`, `ballRadius = 0.02`, `ballMass = 0.0027`.
- Test: `testTableModelMatchesIttfSpec` (provjera konstanti), `testBallRadiusWithinSpec` (ITTF: ∅40±0.5 mm → r ∈ [0.01975, 0.02025]).
- **Verifikacija:** `cd ios/Core && swift test` → 2 passed.

### Task 0.2: Odabir 240 fps formata
**Fajlovi:** `ios/App/Capture/CaptureConfigurator.swift`, `ios/Core/Sources/RallyCore/Capture/CaptureFormatChoice.swift` + test
- Logika odabira formata je **čista funkcija** (testabilna na macOS): ulaz = lista `(width, height, maxFPS)` tuple-ova, izlaz = izabrani indeks ili greška.
- Pravilo: preferiraj `1920×1080` s `maxFrameRate >= 240`; ako nema → `1920×1080 @120`; ako nema → greška `noHighSpeedFormat`.
- Test: `testPicks1080p240`, `testFallsBackTo120`, `testErrorsWhenNoFormat`, `testRejects1280x720When1080p240Exists`.
- **Verifikacija:** `swift test` → 4 nova testa padaju pa prolaze.

### Task 0.3: Konfiguracija uređaja (shutter/ISO/EIS/WB) — kritični kod
**Fajlovi:** `ios/App/Capture/CaptureConfigurator.swift`
Redoslijed je obavezan (pogrešan redoslijed = app terminina):

```swift
try device.lockForConfiguration()
defer { device.unlockForConfiguration() }

device.activeFormat = format                       // 1. PRVO format
device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 240)  // 2. PA frame duration
device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 240)

if format.isVideoStabilizationModeSupported(.off) {
    device.activeVideoStabilizationMode = .off     // EIS kvari geometriju i ruši pose fit
}
if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
device.isSubjectAreaChangeMonitoringEnabled = false

// Shutter ZAKLJUČAN na 1/1000 s (blur < 3 cm pri 30 m/s). ISO se servira automatski.
if device.isExposureModeSupported(.custom) {
    device.setExposureModeCustom(
        duration: CMTime(value: 1, timescale: 1000),
        iso: AVCaptureDevice.currentISO,
        completionHandler: nil)
}
device.automaticallyEnablesLowLightBoostWhenAvailable = false
```

- **Zašto 1/1000 s:** pri 30 m/s loptica prijeđe 3 cm/ms → ekspozicija 1 ms = 3 cm traga, ispod promjera loptice (4 cm). Pri 1/240 s (max na 240 fps) trag bi bio 12,5 cm — loptica se izgubi.
- **Auto-ISO servo:** `exposureModeCustom` traži eksplicitni ISO, pa `CaptureHealthMonitor` svakih ~1 s mjeri medijan luma u ROI-u i pomiče ISO prema ciljnoj srednjoj sivoj (multiplikativni korak, clamp na `format.minISO...maxISO`). Shutter ostaje zaključan.
- **Verifikacija:** `xcodebuild -project ios/RallyRef.xcodeproj -scheme RallyRef -destination 'platform=iOS,name=<iPhone>' build` → BUILD SUCCEEDED. Na uređaju: log ispisuje `selected 1920x1080 @ 240.00 fps, ISO x in [a,b]`.

### Task 0.4: Health monitor — izmjeri stvarni fps
**Fajlovi:** `ios/App/Capture/CaptureHealthMonitor.swift`, `ios/Core/Sources/RallyCore/Capture/FrameRateMeter.swift` + test
- `FrameRateMeter` (čista logika): prima `CMTime` timestampove, računa klizni fps (1 s prozor), broj dropova (interval > 1.5× nominal), i javlja `healthWarning` ako fps padne < 230 ili dropovi > 1%.
- Test: `testMeterReportsExactFPS`, `testDetectsDropout`, `testWarnsOnThermalDrop`.
- **Verifikacija:** `swift test` + `xcodebuild build`; na uređaju 30 s snimanja → ispis `fps=239.8 drops=0`.

### Task 0.5: Ring buffer
**Fajlovi:** `ios/App/Capture/FrameRingBuffer.swift`, `ios/Core/Sources/RallyCore/Capture/LumaRingBuffer.swift` + test
- Preuzmi obrazac iz openspina: luma-only, center crop 512², kapacitet `240 × bufferSeconds` (default 3 s ≈ 190 MB).
- **Zašto luma:** dovoljno za detekciju bijele loptice, 4× manje memorije; BGRA se konvertira tek za frameove koje analiziramo.
- Test: `testRingBufferKeepsLastN`, `testSnapshotIsChronological`, `testOverwriteOldest`.
- **Verifikacija:** `swift test` + na uređaju "Snimi burst" → 720 frameova, `fps≈240`.

### Task 0.6: Termalna disciplina
**Fajlovi:** `ios/App/Capture/CaptureHealthMonitor.swift`
- Ne držati 240 fps stalno: burst do 5 s, pa `stopRunning()` i hlađenje. Prati `ProcessInfo.thermalState` i `device.systemPressureState`; na `.serious` → zabrani snimanje + jasna poruka u UI ("Uređaj se pregrijao, pričekaj 30 s"). **Nema tihih padova fps-a** — korisnik mora vidjeti što se događa.
- **Verifikacija:** na uređaju 5 burstova za redom → UI prikaže upozorenje, ne lažni "sve OK".

### Task 0.7 (gate): Snimi 20 rallyja i pogledaj frameove
- Snimi 5 minuta stvarnog igranja iz bočne pozicije (tripod u razini stola, ~0,3 m iznad površine, sredina bližeg ruba).
- Izvezi frameove oko 10 udaraca i provjeri **očima**: je li loptica oštra (ne streaka preko pola framea), ima li bandinga, je li pozadina stabilna?
- **Acceptance:** u ≥ 8/10 udaraca loptica je prepoznatljiv disk (ne streaka). Ako ne — pojačaj svjetlo (DC LED panel!) i ponovi. **Ne ide se dalje dok ovo ne prođe.**

**Procjena Faze 0:** 3–5 dana.

---

## 4. Faza 1 — Geometrija + praćenje + brzina (bez ML)

**Cilj:** iz snimke dobiti putanju loptice u metrima, brzinu u m/s, i točke skoka — bez ijednog neuronskog modela. Klasična CV + fizika. Ovo nosi 80% vrijednosti aplikacije.

### Task 1.1: Model stola i homografija
**Fajlovi:** `Geometry/Homography.swift`, `Geometry/Projection.swift` + testovi
- `Homography.fromFourPoints(src: [CGPoint], dst: [CGPoint]) -> Matrix3x3` (DLT).
- Test: `testHomographyMapsCornersExactly`, `testHomographyRoundTrip`, `testDegeneratePointsRejected`.
- **Verifikacija:** `swift test`.

### Task 1.2: Camera pose iz geometrije stola
**Fajlovi:** `Geometry/CameraPose.swift` + test
- Model: `cam(x,y,z)`, `yaw/pitch/roll`, `f` (px). Feature = 4 kuta ploče + 2 vrha mreže (mreža je najbolji dubinski oslonac).
- Fit: Gauss-Newton / Levenberg-Marquardt na 6 parametara, inicijalizacija iz homografije.
- **Meta:** rms reprojekcije **< 15 px** (openspin je postigao 9,7 px s 5 parametara — to je dokaz da je izvedivo).
- Test: `testFitConvergesOnSyntheticPose` (sintetička projekcija s poznatim pose-om → greška < 1% po parametru), `testRejectsBadInit`, `testRmsBelowThreshold`.
- **Napomena:** uz fiksiran f = 1280 px (24 mm ekvivalent, 1080p) fit je degeneriran jer je bliži rub izvan kadra; koristi fizičku granicu `f >= 1280` kao regularizaciju.

### Task 1.3: BallFinder (bright disk + edge QC)
**Fajlovi:** `Detect/BallFinder.swift`, `Detect/BallDetecting.swift` + test s fixture frameovima
- Pipeline: bilateralni blur → threshold (Otsu na gornjem percentilu) → maska pozadine (medijan po frameovima) → povezane komponente → kandidati po površini/kružnosti → sub-pixel refine (radijalni gradijent, polovica maksimuma) → **edge QC** (pokrivenost ruba, najveći kontinuirani luk bez ruba).
- `BallFinder.Mode`: `.staticBall` (disk s jakim rubom) / `.movingBall` (streaka) — biraj po QC.
- Test: `testFindsSyntheticDiskCentroid`, `testRadiusWithinOnePercent`, `testRejectsGlareBlob`, `testEdgeQCRejectsHalfBall`.
- **Acceptance:** na naših 20 rallyja iz 0.7 — detekcija > 90% frameova gdje je loptica vidljiva, RMSE centra < 3 px.

### Task 1.4: Tracker i segmentacija lukova
**Fajlovi:** `Detect/BallTracker.swift`, `Events/ArcSegmenter.swift`, `Events/BounceDetector.swift` + testovi
- Asocijacija: nearest-neighbour s predikcijom brzine + `coast` (kad loptica nestane kratko) + odbacivanje fizikalno nemogućih skokova.
- `ArcSegmenter`: dijeli putanju na lukove leta; granice = skok na stolu (skok je točka gdje se predznak vertikalne brzine okrene unutar poligona stola).
- Test: `testSegmentsTwoBounceRally`, `testCoastsThroughOcclusion`, `testBounceInsideTablePolygonOnly`.
- **Acceptance:** na OpenTTGames test klipovima (poznati bounce frameovi) — greška trenutka skoka **< 1 frame** (8,3 ms pri 120 fps; < 4,2 ms pri 240 fps).

### Task 1.5: Balistički fit → pod-frame preciznost
**Fajlovi:** `Physics/BallisticFitter.swift` + test
```swift
struct ArcFit { let p0: Vector3; let v0: Vector3; let rms: Double; let samples: Int }
enum BallisticFitter {
    static let g = 9.81
    /// p(t) = p0 + v0·t + ½g·t²  (opcionalno + drag k·|v|·v, Magnus k_m·(ω×v))
    static func fit(points: [(t: Double, p: Vector3)], gravity: Double = g) -> ArcFit?
    /// Trenutak i mjesto skoka: presjek fita s ravninom stola (z = 0 u koord. stola).
    static func bouncePoint(_ fit: ArcFit, planeZ: Double) -> (t: Double, p: Vector3)?
    /// Brzina u trenutku kontakta: |v0 + g·t_c|
    static func speed(_ fit: ArcFit, at t: Double) -> Double
}
```
- **Ključ:** parabola fit kroz 8–15 točaka daje trenutak udara u stol na **±1 ms** — to je ono što 240 fps sirovo ne može (4,2 ms po frameu). Ovo je glavni izvor preciznosti cijele aplikacije.
- Test: `testRecoversKnownParabola`, `testBounceTimeAccurateTo1ms` (sintetika s poznatim skokom + šum 2 px), `testSpeedAtContactMatchesAnalytic`.
- **Verifikacija:** `swift test`.

### Task 1.6: Monokularna brzina (i priznanje njezinih granica)
**Fajlovi:** `Physics/SpeedEstimator.swift` + test
- 3D iz jedne kamere: `X = (x - cx)·R/r`, `Y = (y - cy)·R/r`, `Z = f·R/r`, gdje je `R = 0.02 m`, a `r` izmjereni radijus u px (openspin-ov trik — radijus je dubinski oslonac).
- `r` se **ne** koristi sirovo: fitaj kubni polinom `r(t)` kroz luk (inače šum radijusa ±1 px = ±10% u Z).
- Speed = `|dP/dt|` iz balističkog fita (Task 1.5), ne iz konačnih razlika.
- Test: `testZDepthFromRadiusScalesLinearly`, `testRejectsRadiusOutOfRange`, `testSpeedBiasUnderTenPercent` (sintetički luk s poznatom brzinom).
- **Iskreno o točnosti:** ±5% za < 20 m/s, ±10% za > 25 m/s. Dubinska komponenta (`Z`) nosi grešku fokala — zato je Faza 6 (stereo) pravo rješenje, a ovo je dovoljno dobro za trenersku analizu.

### Task 1.7: UI — kalibracija i live overlay
**Fajlovi:** `Calibration/*`, `Live/LivePreviewView.swift`, `Live/SceneMapOverlayView.swift`, `Live/ScoreBarView.swift`
- Korisnik tapne 4 kuta ploče + 2 vrha mreže → `CalibrationStore` (JSON, verzioniraj po postavci kamere).
- Preview 30 fps (ne 240) + overlay: trag loptice, marker skoka, trenutna brzina u km/h, poligon stola, mreža.
- **Scene Map v1** (bez CNN-a): stol iz kalibracije, mreža iz kalibracije, igrači kroz Vision `VNDetectHumanRectanglesRequest`, semafor kao ROI iz kalibracije. → *"obeležava što je što"* odmah, bez treninga.
- **Verifikacija:** `xcodebuild build` za simulator i uređaj + vizualna provjera na snimci.

### Task 1.8: Drop test — verifikacija brzine bez opreme
**Fajlovi:** `docs/drop_test.md`, `Core/Tests/…/DropTestFixtureTests.swift`
- **Fizikalni ground truth:** loptica puštena s visine `h` udara u stol brzinom `v = √(2gh)`. Za `h = 1,00 m` → `v = 4,43 m/s` (točno, bez ikakve opreme). Za `h = 2,00 m` → `6,26 m/s`.
- Protokol: 10 puštanja s 1,0 / 1,5 / 2,0 m, izmjeri aplikacijom, usporedi.
- **Acceptance:** srednja relativna greška < 5% na drop testu. **Ovo je dokaz da mjerenje radi** — prije nego iko povjeruje broju u UI-u.

**Procjena Faze 1:** 1,5–2,5 tjedna.

---

## 5. Faza 2 — Događaji i pravila (deterministički)

**Cilj:** iz putanje + geometrije izvesti *poen i za koga* — objašnjivo, bez crne kutije.

### Task 2.1: StrokeDetector
`Events/StrokeDetector.swift` — kontakt reketom = diskontinuitet brzine i promjena smjera uz prisutnost ruke/igrača u blizini. Test: `testDetectsContactOnVelocityDiscontinuity`.

### Task 2.2: NetHitDetector
`Events/NetHitDetector.swift` — presjek putanje s ravninom mreže (z = 0,1525 m nad plohom) + gubitak energije. Test: `testNetHitLossesVelocity`, `testIgnoresBallAboveNet`.

### Task 2.3: ITTF rules engine
**Fajlovi:** `Rules/IttfRules.swift`, `Rules/ScoreState.swift` + **isključivo testovima pokrivena pravila**
- Igra do **11**, razlika 2. Servis se mijenja **svaka 2 poena**; od **10-10 svaki poen**. Strane se mijenjaju kad prvi igrač dođe do **5** poena. Match = best-of-5/7.
- Testovi: `testServeRotationEveryTwoPoints`, `testServeRotationEveryPointAtDeuce`, `testDeuceRequiresTwoPointLead`, `testChangeEndsAtFive`, `testMatchEndsAfterThreeGames`, `testLetDoesNotScore`.
- **Verifikacija:** `swift test` — ovo je najlakše pokriti testovima, pa mora biti 100%.

### Task 2.4: PointAttributor — tablica odluka
**Fajlovi:** `Rules/PointAttributor.swift`, `docs/RULES.md`
Ulaz: sekvenca događaja (`bounce(side:onTable:)`, `netHit`, `stroke(player:)`, `ballOff`) + rezultat. Izlaz: `PointDecision(winner:reason:confidence:evidence:)`.

| Sekvenca događaja | Poen | `reason_code` |
|---|---|---|
| Servis ne skoči na serviserovoj strani | protivnik | `SERVE_NO_BOUNCE_OWN` |
| Servis skoči na serviserovoj, pa na protivnikovoj, pa return | — | *(rally traje)* |
| Servis udari mrežu i prijeđe legalno | ponovi se | `LET_NET_SERVE` |
| Servis udari mrežu i ne prijeđe legalno | protivnik | `FAULT_NET_SERVE` |
| Loptica skoči 2× na jednoj strani | suprotna strana | `DOUBLE_BOUNCE` |
| Loptica udarena, ne skoči na protivnikovu stranu | protivnik udarača | `BALL_OUT_NO_BOUNCE` |
| Loptica udari mrežu pri returnu i ne prijeđe | protivnik udarača | `FAULT_NET_RETURN` |
| Rub loptice pogodi gornji rub ploče | igra se dalje | `EDGE_IN_PLAY` |
| Loptica pogodi igrača/odjeću | protivnik udarača | `BALL_TOUCHES_PLAYER` |
| Bez returna u 3 s nakon drugog skoka | udarač | `NO_RETURN_TIMEOUT` |
| Nijedno pravilo ne pokriva sekvencu | **nema odluke** | `UNDETERMINED` → traži ljudsku potvrdu |

- `confidence` = min(kvaliteta loptice, kvaliteta geometrije, jasnoća događaja). Ako < 0,8 → UI pita.
- Test: po jedan test na svaki red tablice + `testUndeterminedRoutesToHumanReview`.

### Task 2.5: ScoreReconciler + OCR semafora
**Fajlovi:** `Rules/ScoreReconciler.swift`, `Ocr/ScoreboardReading.swift` (protokol), `ios/App/Ocr/VisionScoreboardReader.swift` (Vision `VNRecognizeTextRequest` na ROI semafora)
- Nakon svakog rallyja: naš izračunati score vs OCR semafor. Slaganje → auto-potvrda. Neslaganje → oznaka **"za provjeru"**, prikaz oba broja + `EvidenceStripView` s frameovima oko spornog događaja.
- **Zašto:** TTNet autori eksplicitno pišu da segmentiraju semafor jer "paralelni sustav može OCR-om dobiti ground-truth rezultat". Čak ni SOTA ne vjeruje vlastitoj inferenciji poena. Ovo je razlika između igračke i ozbiljne aplikacije.
- Test: `testReconcilerAutoConfirmsOnAgreement`, `testReconcilerFlagsMismatch`, `testOcrFailureDoesNotBlockScoring`.

**Procjena Faze 2:** 1,5–2 tjedna.

---

## 6. Faza 3 — Statistika i izvoz

**Tasks:**
- `Data/RallyRecord.swift` — Codable JSON shema: rally id, igrači, poeni, svaki stroke (vrijeme, pozicija kontakta, brzina, spin, tip), bounce točke, odluka + reason + confidence, frameovi-dokaz.
- `Data/Stats.swift` — distribucija brzina, duljina rallyja, najduži rally, omjer dobitka po tipu udarca, greške po strani.
- `Stats/HeatmapView.swift` — 8 zona stola (PingPongCourt ideja) + gusti heatmap.
- `Export/OverlayRenderer.swift` — AVAssetWriter: renderiraj overlay (trag, brzina, skokovi, score) u mp4; `RallyExporter` izvozi JSON + mp4 + CSV.
- Acceptance: za jedan rally izvoz daje mp4 s overlayom i JSON koji se validira protiv sheme.

**Procjena:** 1 tjedan.

---

## 7. Faza 4 — BlurBall detektor (Core ML) — preciznost na brzim lopticama

**Cilj:** zamijeniti/krpati klasični BallFinder modelom koji je SOTA na stolnom tenisu i koji *rješava motion blur*.

### Task 4.1: Okruženje
`ml/` — Python 3.11 venv, PyTorch, `coremltools`, `onnx`. `pip install coremltools` (nije instaliran — provjereno).

### Task 4.2: Skini utege i dataset
- BlurBall utezi + TT dataset: `ml/datasets/README.md` s točnim NextCloud linkovima i licencom (MIT za kod i utege).
- Provjeri brojeve: 64k frameova, blur atributi (duljina + orijentacija).

### Task 4.3: Baseline inferencija u Pythonu
- `python src/main.py --config-name=inference_blurball detector.model_path=… detector.step=1 +input_vid=…` na **našem** 240 fps iPhone klipu (domain gap: industrijski 120 fps vs iPhone — tu će se vidjeti koliko smo daleko).
- Izmjeri: detekcija %, RMSE vs naš klasični tracker, latencija.

### Task 4.4: Konverzija u Core ML
- `ml/convert/to_coreml.py` — torch → TorchScript → `coremltools.convert` (fp16 + palettize 6-bit), input `1×3N×288×512`.
- `ml/convert/parity.py` — PyTorch vs Core ML na 100 frameova: **max aps. greška < 1e-3** (isti obrazac kao openspin parity fixtures: zamrznuti ulazi + `expected.json`).
- Fallback ako konverzija zapne (HRNet ima više ogranaka/upsample): ONNX → coremltools, ili MPSGraph.

### Task 4.5: Blur kao kalibrirani brzinomjer (naša nadogradnja)
**Fajlovi:** `Detect/BlurCue.swift` + test
- **Ideja:** pošto je ekspozicija **zaključana na 1/1000 s**, duljina blura je izravno proporcionalna brzini: `v = (L_blur_px · s_scale) / T_exposure`, gdje se `s_scale` (m/px) dobije iz geometrije i dubine loptice.
- Nezavisna procjena brzine, ortogonalna balističkom fitu → fuzija (Kalman s dva mjerenja) smanjuje grešku.
- Test: `testBlurLengthScalesWithExposure`, `testBlurSpeedAgreesWithBallisticFit` (sintetika), `testRejectsSaturatedStreak` (kad loptica napusti kadar).

### Task 4.6: Integracija i A/B
- `BallDetecting` protokol: `ClassicalBallFinder` vs `CoreMLBallDetector` — prebaci u jednom flagom, mjeri na istom setu.
- Acceptance: **ball position RMSE < 5 px @1080p** i detekcija > 95% na brzim lopticama (> 20 m/s), gdje klasični pukne. Ako ne — vrati se na klasični + poboljšaj svjetlo.

**Procjena:** 2–3 tjedna.

---

## 8. Faza 5 — TTNet multi-task glava (ono što ti se sviđa)

**Cilj:** "Scene Map" označava *što je što* neuronski (stol / igrači / mreža / semafor) + event spotting, i to na našim frameovima.

### Task 5.1: Priprema dataseta
- `ml/train/prepare.py` — OpenTTGames (5 train + 7 test, 120 fps full HD) + Extended OpenTTGames (`moamal01/table_tennis_data`: tipovi udaraca + **ishod poena**).
- Split po **video**, ne po frameu (inače leakage). Zabilježi u `ml/datasets/README.md`.
- ⚠️ **Licenca je CC BY-NC-SA 4.0** → samo nekomercijalno. Vidi Rizike.

### Task 5.2: Trening ball glave (9-frame stack, global → local)
- `ml/train/train_ttnet.py` — preuzmi arhitekturu iz TTNet-a (`src/models/TTNet.py`: `BallDetection` global 320×128 distribucije, pa local refine; `EventsSpotting` 1×1 conv 512→64 → FC → 2 klase; `DeconvBlock` encoder-decoder za segmentaciju, 3 klase).
- **Nema objavljenih TTNet utega** → treniraj sam. Faza 1: global ball. Faza 2: local + event. Faza 3: segmentation (TTNet radi u 3 faze s odvojenim `train_*_phase.sh`).
- Ako se pokaže preskupo: **zadrži BlurBall za lopticu** i treniraj samo event spotting + segmentaciju (mnogo manje posla).

### Task 5.3: Event spotting (bounce / net hit) — kao *drugi glas*
- Determinstički detektori iz Faze 2 ostaju primarni (objašnjivi). CNN event head je **korelacijski glas**: ako se CNN i fizika ne slažu → `confidence` pada → rally ide na provjeru.
- Test: `testNeuralAndPhysicalEventsAgreeOnCleanRally`, `testDisagreementLowersConfidence`.

### Task 5.4: Segmentacija → Scene Map v2
- `ios/App/Live/SceneMapOverlayView.swift` proširi na neuronalne maske (stol/igrač/semafor/mreža) s elegantnim obrisima + labelama.
- Acceptance: IoU > 0,9 na OpenTTGames test setu; na uređaju ≥ 30 fps za seg head (ako ne — smanji input na 640×360 i interpoliraj).

### Task 5.5: Konverzija i parity
- Kao Task 4.4 — `ml/convert/to_coreml.py` + `parity.py`, fp16.
- Acceptance: Core ML vs PyTorch max greška < 1e-3 na 100 uzoraka; latencija na ANE: < 8 ms po 9-frame stacku @ 512×288.

### Task 5.6: OCR semafora kao supervizija
- `VisionScoreboardReader` čita rezultat s ploče → `ScoreReconciler`. Alternativa/backup: fine-tune mali OCR model na izrezanim semaforima iz OpenTTGames maski.
- Acceptance: na 20 rallyja, OCR točan u > 95% slučajeva na jasno vidljivom semaforu; neuspjeh OCR-a nikad ne blokira scoring.

**Procjena:** 4–8 tjedana (najveći dio; ovisi o GPU-u i o tome koliko portamo).

---

## 9. Faza 6 — Stereo (drugi iPhone) i spin

- `Geometry/StereoPose.swift` + `Geometry/Triangulation.swift` — kalibracija para kamera (šahovska ploča / kalibracijski objekt), sinhronizacija okida (audio "clap" ili zajednički start), triangulacija.
- Stereo uklanja monokularnu pretpostavku o dubini → **brzina ±2%** i prava 3D putanja.
- Spin: openspin-ov pristup (`spin_streak.py`, `SpinCore/SpinEstimator.swift`) — pol i brzina rotacije iz blur streaka, ili točkasta loptica (`Backproject.swift`, `DotMap.swift`).
- Acceptance: na drop testu i na bačenoj lopti poznate brzine, stereo greška < 2%; spin reproducibilan ±10%.

**Procjena:** 2–3 tjedna.

---

## 10. Verifikacija (kako znamo da radi)

| Razina | Metoda | Kriterij |
|---|---|---|
| Jedinično | `cd ios/Core && swift test` | svi prolaze; rules engine 100% pokriven |
| Build | `xcodebuild -project ios/RallyRef.xcodeproj -scheme RallyRef -destination 'platform=iOS,name=<iPhone>' build` | BUILD SUCCEEDED nakon **svake** izmjene koda |
| Compile za simulator | `… -destination 'generic/platform=iOS Simulator' build` | BUILD SUCCEEDED |
| ML parity | `python ml/convert/parity.py` | max aps. greška < 1e-3 |
| Fizika | **Drop test** (`docs/drop_test.md`): v = √(2gh) | greška brzine < 5% @ 4,4–6,3 m/s |
| Detekcija | OpenTTGames test setovi (poznati bounce frameovi + koordinate) | pozicija RMSE < 5 px; trenutak skoka < 1 frame |
| Odluke | Extended OpenTTGames `point outcome` labele | slaganje > 95% na jasnim rallyjima; 100% slučajeva s `UNDETERMINED` ide čovjeku |
| Uređaj | 20 rallyja uživo + 5 burstova za redom | nema tihog pada fps-a; termalno upozorenje vidljivo |

---

## 11. Rizici, kompromisi, otvorena pitanja

| # | Rizik | Težina | Mitigacija |
|---|---|---|---|
| 1 | **Licence.** OpenTTGames i Extended su **CC BY-NC-SA 4.0** (nekomercijalno). TTNet kod **bez licence** i **bez objavljenih utega**. openspin **bez licence**. | visoka | Osobna/interne upotreba je OK. Za bilo kakvu distribuciju/komercjalizaciju: vlastiti snimci (iPhone 240 fps) + vlastiti trening, ili dopuštenje autora. Zapisati u `docs/DATA_LICENSES.md` **prije** prvog commita modela. |
| 2 | Nema TTNet utega → trening od nule | visoka | Kreni s BlurBall (utezi + MIT). Event/seg glave kasnije, ili ih zamijeni determinističkom fizikom + Vision person detection (Scene Map v1). |
| 3 | Domain gap: javni setovi su 120 fps industrijska kamera s boka; naš je iPhone 240 fps s drugim šumom, flickerom i rolling shutterom | visoka | Snimi **vlastite** klipove za fine-tune; mjeri na vlastitim podacima, ne samo na OpenTTGamesu. |
| 4 | Thermal throttling na 240 fps | srednja | Burst disciplina (Faza 0.6), upozorenja u UI, nikad tihi pad fps-a. |
| 5 | Flicker/banding pod AC rasvjetom (100 Hz) | srednja | DC LED panel ili lampa s visokofrekventnim driverom; zaključana ekspozicija + WB. Ako se pojavi banding, to je prvi krivac. |
| 6 | Rolling shutter skew (~2,8 ms readout) | srednja | Ne vjeruj pojedinom frameu — fituj model preko cijelog luka (Faza 1.5). |
| 7 | Zaklanjanje loptice igračima (najveći izvor greške i u literaturi — TOTNet) | srednja | Temporalni model (9-frame stack) + balistička interpolacija kroz prekid + `coast`. |
| 8 | "Poen i za koga" iz čiste vizije nije pouzdan | **visoka** | Assert+review: reason code + confidence + evidence; reconciliacija s OCR-om semafora; ručna korekcija koja se sprema kao label. |
| 9 | Core ML konverzija HRNet/TTNet (multi-branch, upsample) | srednja | Provjeri rano na malom modelu; fallback ONNX → coremltools ili MPSGraph; parity test je obavezan uvjet. |
| 10 | Monokularna dubina = najveća greška brzine | srednja | Budi iskren u UI-u (± x%); stereo u Fazi 6 za pravu preciznost. |

**Otvorena pitanja za tebe:**
1. **Samo trenerska analiza ili sudac?** Ako je sudac — koliko si spreman potvrditi ručno? (Preporuka: sudac s obveznom potvrdom spornih.)
2. **Imaš li iPhone s 240 fps?** (iPhone 8 i noviji imaju 1080p240; 16 Pro i noviji i 4K120.) Koji model?
3. **Drugi iPhone za stereo** — imaš li ga, ili gradimo monokularno pa dodajemo?
4. **Snimaš li u dvorani s LED rasvjetom?** Trebamo li planirati prijenosni DC LED panel?
5. **Smije li aplikacija ikad izaći iz tvog Maca?** (Zbog NC licenca — ako da, mijenja se cijeli plan podataka.)

---

## 12. Redoslijed i prekretnice

| Prekretnica | Sadržaj | Dokaz da je gotovo | Procjena |
|---|---|---|---|
| **M0** | Faza 0: capture radi | 20 rallyja, loptica ostra u ≥ 8/10 udaraca | 3–5 dana |
| **M1** | Faza 1: putanja + brzina + skokovi | drop test < 5% greške; bounce < 1 frame na OpenTTGamesu | 1,5–2,5 tj |
| **M2** | Faza 2: poen + rezultat + provjera | rules engine 100% testova; sporni rallyji idu čovjeku | 1,5–2 tj |
| **M3** | Faza 3: statistika + izvoz | mp4 s overlayom + validan JSON | 1 tj |
| **M4** | Faza 4: BlurBall u Core ML | RMSE < 5 px na > 20 m/s | 2–3 tj |
| **M5** | Faza 5: TTNet Scene Map + semafor | IoU > 0,9; OCR > 95%; ANE < 8 ms | 4–8 tj |
| **M6** | Faza 6: stereo + spin | brzina ±2%; spin ±10% | 2–3 tj |

**Ukupno do M2 (funkcionalno upotrebljiva aplikacija): ~4–6 tjedana.** Do M5 (TTNet-razina "sve označeno"): još 6–11 tjedana.

---

## 13. Prvi korak

Kreni s **Task 0.1 → 0.7**. Ne piši ni jednu liniju percepcije prije nego što M0 dokaže da frameovi valjaju — inače optimiziraš pipeline nad neupotrebljivim ulazom.
