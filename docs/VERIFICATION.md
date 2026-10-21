# Verifikacija

Svaka tvrdnja u projektu mora imati ponovljiv dokaz. Ovo su dokazi.

---

## 1. Jedinični testovi (bez uređaja)

```bash
cd ios/Core && swift test
```

Očekivano: **162 testa, 0 padova**.

Pokriveno: ITTF konstante, odabir 240 fps formata, mjerač stvarnog fps-a,
ISO servo, prsten frameova, linearna algebra, homografija, kamera i fit
kamere (sintetička istina → povrat unutar 5 cm), balistika, mjerenje brzine
(sintetička loptica → unutar 5% bez šuma, 10% s pola piksela šuma u radijusu),
detektor kandidata, tracker (premošćivanje, statički latch, mrtve zone),
segmentacija lukova, **ITTF pravila (rotacija servisa, deuce, promjena strana,
let) i tablica odluka o poenu**.

---

## 2. Build aplikacije

```bash
# simulator (radi bez potpisivanja)
xcodebuild -project ios/RallyRef.xcodeproj -scheme RallyRef \
  -destination 'generic/platform=iOS Simulator' build

# kompilacija za uređaj (bez potpisivanja — provjerava da kod radi za arm64/uređaj)
xcodebuild -project ios/RallyRef.xcodeproj -scheme RallyRef \
  -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO
```

Očekivano: `BUILD SUCCEEDED` u oba slučaja, 0 grešaka.

Za **instalaciju** na uređaj treba development team (`DEVELOPMENT_TEAM` u
`ios/project.yml`); bez njega `xcodebuild` pada na potpisivanju, ne na kodu.

Ako se doda nova datoteka u `ios/App/`, obavezno regenerirati projekt:

```bash
cd ios && xcodegen generate --spec project.yml
```

Datoteke u `ios/Core/` ne trebaju regeneraciju — paket se referencira po putanji.

---

## 3. Cijeli lanac na pravoj 240 fps snimci

Referentni klip (javno dostupan u `JamesQFreeman/openspin`, koristi se samo
lokalno za verifikaciju — ne kopira se u projekt):

```bash
cd ios/Core
swift build -c release
./.build/release/rallyctl <putanja>/rally_240fps.mov --policy orange
```

Klip: 1920×1080 @ 240 fps, 1192 frameova.

### Izmjereno (naš pipeline)

```
snimka: rally_240fps.mov
rezolucija radna: 960×540, frameova: 1192, fps: 240.00
pozadina: medijan iz 41 frameova
kandidati: 2572 u 772/1192 frameova
praćenje: mjerenja 329, nakon filtriranja 318
skokovi (rezovi): 432, 853, 878
ukupno mjerenja: 318
```

### Referentne brojke (openspin, vlastita dokumentacija)

> "Verified on the bundled example clip: 8 flight arcs, 327 measured frames,
> one bounce split at n=878."

### Usporedba

| Veličina | Referenca | Naš pipeline | Slaganje |
|---|---|---|---|
| Frameova pročitano | 1192 | 1192 | ✅ točno |
| Frame rate | 240 | 240.00 | ✅ točno |
| Mjerenja u praćenju | 327 | 329 | ✅ 0,6% razlike |
| Skok na frameu | **878** | **878** | ✅ **točno** |
| Luk 1 | 87–126 | 87–126 | ✅ točno |
| Luk 2 | 190–228 | 190–228 | ✅ točno |
| Luk 3 | 608–647 | 616–645 | ⚠️ 8 frameova uže |
| Broj lukova | 8 | 11 | ⚠️ vidi dolje |

**Bitno:** skok na frameu 878 i dva od tri označena luka poklapaju se *točno*
s neovisnom implementacijom. To znači da detekcija, praćenje i rezanje na
skokovima rade isto što i provjereni referentni kod.

**Razlika u broju lukova (11 vs 8):** naši dodatni lukovi su kratki ostaci
nakon reza na skoku (4–5 mjerenja): `432–435`, `848–852`. Referenca ih u svom
brojanju ne prijavljuje. Fizikalni događaji (skokovi) se poklapaju; razlika je
u tome koliko se kratak ostatak luka još broji kao luk. Ovo je kozmetička
razlika, ne greška mjerenja — ali je zapisana da se ne pretvara u lažni
"100% match".

### Brzina

Izmjereno po lukovima 20–58 km/h (medijan ~30 km/h), što je realan raspon za
rekreativni stolni tenis. Najbrži luk (878–896, 58 km/h) je upravo onaj nakon
skoka na frameu 878.

### Brzina obrade (zašto još nije "live")

Detekcija: **16,7 s za 1192 framea na 960×540** = **14 ms po frameu** (release
build, Mac). Za živi režim na 240 fps budžet je 4,2 ms po frameu, dakle
trenutni detektor je ~3,4× prespor za inferenciju na svakom frameu.

Opcije (u planu, Faza 4): inferencija na svakom drugom frameu (120 Hz detekcija),
SIMD/vImage optimizacija, ili Core ML detektor (BlurBall) na Neural Engineu.
Za offline analizu prstena od 3 s (720 frameova ≈ 10 s obrade) ovo je već sada
upotrebljivo.

### Zamka koju treba znati

`swift build` u pozadini može ostati pokrenut kroz više izmjena i onda javiti
grešku iz **starog** stanja koda. Ako obavijest o buildu pokazuje datoteku koju
si u međuvremenu popravio, pokreni `swift test` — to je mjerodavno.

---

## 4. Drop test (fizikalni ground truth) — ČEKA UREĐAJ

Bez ikakve opreme, slobodan pad daje točnu brzinu:

```
v = √(2·g·h)
  h = 1,00 m → v = 4,43 m/s
  h = 1,50 m → v = 5,42 m/s
  h = 2,00 m → v = 6,26 m/s
```

Postupak:
1. Postavi telefon na stativ s boka stola (razina ploče, ~0,3 m iznad plohe).
2. Kalibriraj 4 kuta ploče + 2 vrha mreže.
3. Pusti lopticu iz ruke s izmjerene visine (metar) iznad plohe, 10 puta.
4. Usporedi izmjerenu brzinu na ulazu u plohu s `√(2gh)`.

Kriterij: srednja relativna greška **< 5%**.

---

## 5. Što je zmjereno, a što nije

| Tvrdnja | Status |
|---|---|
| Detekcija i praćenje loptice rade na pravoj 240 fps snimci | ✅ izmjereno (§3) |
| Skok se detektira na istom frameu kao u referenci | ✅ izmjereno (§3) |
| Geometrija, kamera, balistika, brzina rade | ✅ testovi na sintetičkim podacima (§1) |
| Capture app konfigurira 240 fps | ⚠️ **nije provjereno na uređaju** — treba iPhone |
| Brzina u m/s na pravoj snimci ima < 5% greške | ⚠️ **nije provjereno** — treba drop test (§4) |
| Detekcija radi na bijeloj loptici | ⚠️ testirano sintetički, ne na snimci |
| Sustav dosuđuje poene | ❌ nije implementirano (Faza 2) |

---

## 6. Capture i HUD — verifikacija na simulatoru

Simulator nema kameru, pa ne može potvrditi frame rate ni rotaciju. Ono što
**može** potvrditi je da layout i stanje rade bez šuma u logu:

```bash
cd ios
xcodebuild -project RallyRef.xcodeproj -scheme RallyRef \
  -destination 'generic/platform=iOS Simulator' build
xcrun simctl boot "iPhone 17"; xcrun simctl bootstatus "iPhone 17" -b
APP=$(find ~/Library/Developer/Xcode/DerivedData -name "RallyRef.app" \
  -path "*Debug-iphonesimulator*" | head -1)
xcrun simctl install booted "$APP"
xcrun simctl launch booted net.vaha.rallyref
sleep 7
xcrun simctl io booted screenshot --type=png /tmp/hud.png
xcrun simctl spawn booted log show --last 12s \
  --predicate 'process == "RallyRef"' --style compact > /tmp/log.txt
grep -c "Conversion error" /tmp/log.txt                    # mora biti 0
grep -c "Publishing changes from background" /tmp/log.txt   # mora biti 0
```

Izmjereno: **0 Conversion error**, **0 background-publishing upozorenja**, bez
crashа. HUD se renderira po ivicama (status i mjerenja gore, ekspozicija i
snimanje dolje, ikone desno), sredina kadra je slobodna.

### Što je popravljeno nakon prvog pokretanja na uređaju

| Simptom iz loga | Uzrok | Popravak |
|---|---|---|
| Slika zarotirana 90° | nitko nije postavljao `videoRotationAngle` — preview se ponašao kao u portretu | `CaptureRotationController` s `AVCaptureDevice.RotationCoordinator` (iOS 17+ API koji sam računa kut iz fizičke orijentacije) |
| `Publishing changes from background threads` ×N | `appendLog` (torch, servo) se zvao izravno s video reda | svaki `@Published` update ide kroz `DispatchQueue.main`; `appendLog` prebacuje sam |
| `Conversion error! {{0, 402}, {874, 0}} …` na stotine | `GeometryReader` + `.position()` u vodiču → pravokutnici visine 0 | vodič je `Canvas` (dobiva veličinu bez `GeometryReader`-a), raspored koristi `.overlay(alignment:)` |
| 36,9 fps, 10118 izgubljenih frameova od 11819 | puni prsten se punio na **svakom** frameu, a delegat je radio 512² ekstrakciju + srednju svjetlinu po frameu; uz to Debug build bez optimizacije | (1) prsten se puni samo dok se snima, (2) ISO servo uzorkuje svaki 48. frame kad se ne snima, (3) Debug config se gradi s `-O` |
| `1/1.000` umjesto `1/1000` | SwiftUI `Text("1/\(int)")` ide kroz lokalizaciju → hrvatski separator tisućica | `Text(verbatim:)` |
| `SHUTTER 1/0` | nema fallbacka prije konfiguracije | fallback na `CaptureConfigurator.defaultShutterDenominator` |

### Rotacija: zašto se preview rotira, a analitički buffer ne

`AVCaptureSession` dokumentacija je izričita: postavljanje `videoRotationAngle`
na izlaz koji **fizički rotira buffere** zahtijeva dugačku konfiguraciju render
pipelinea i mora se odraditi prije `startRunning`. Preview sloj rotaciju radi
transformacijom (besplatno). Zato:

- **preview** → rotira se prema `videoRotationAngleForHorizonLevelPreview`,
- **analitički buffer** → forsira se na **0°** (nerotiran, 1920×1080),
- **korisnički tapovi** (kalibracija) → pretvaraju se u koordinate buffera s
  `captureDevicePointConverted(fromLayerPoint:)`, koji poštuje i rotaciju i crop.

Time cijeli pipeline (kalibracija, mjerenja, brojke provjerene na snimci) ostaje
u istom koordinatnom sustavu, a korisnik ipak gleda uspravnu sliku.

### Još nije potvrđeno na uređaju

- stvarnih 240 fps nakon optimizacija,
- da je rotacija previewa točna (kut iz coordinatora),
- da 512² radna rezolucija hvata lopticu na stvarnoj udaljenosti.
