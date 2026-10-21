import AVFoundation
import CoreGraphics
import Foundation

/// Usklađuje rotaciju slike s orijentacijom uređaja — plus ručni iskorak koji
/// korisnik zaključava jednim tapom.
///
/// **Tri stvari koje su sve bile uzrok "slika je naopako":**
///
/// 1. `AVCaptureVideoPreviewLayer` ima **zadani kut 90°** (portret) na
///    konekciji. Ako se ništa ne primijeni, slika je zarotirana 90° iako je
///    telefon u landscapeu.
/// 2. `AVCaptureDevice.RotationCoordinator` vraća **0° dok preview sloj nije u
///    hijerarhiji prikaza** — zato se stvara odgođeno.
/// 3. **Kontroler se NE SMIJE vezati na postojanje uređaja.** `didMoveToWindow`
///    se dogodi prije nego što je sesija konfigurirana, pa je `device` tada
///    `nil`; ako kontroler ovisi o njemu, nikad se ne stvori i gumb za
///    rotaciju je mrtav (točno taj kvar je viđen na uređaju).
///
/// Uz to AVFoundation može **resetirati kut nakon što sesija krene** ili nakon
/// povratka iz pozadine, pa se kut ne primjenjuje samo jednom nego se
/// provjerava i popravlja (`ensureApplied`).
///
/// **Rotira se samo preview, ne i analitički frame.** Rotacija analitičkog
/// buffera mijenja dimenzije i koordinatni sustav, a cijeli pipeline
/// (kalibracija, mjerenja, brojke provjerene na snimci) radi u 1920×1080.
/// Korisnički tapovi se u koordinate buffera prevode Apple-ovom metodom
/// `captureDevicePointConverted(fromLayerPoint:)` koja poštuje i rotaciju i crop.
@MainActor
final class CaptureRotationController {

    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var previewObservation: NSKeyValueObservation?
    private var captureObservation: NSKeyValueObservation?

    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var device: AVCaptureDevice?
    private var isInHierarchy = false

    /// Automatski kut iz koordinatora (0 dok se ne izračuna).
    private(set) var automaticAngle: CGFloat = 0

    /// Ručni iskorak prema automatskom kutu (0, 90, 180 ili 270).
    private(set) var manualOffset: CGFloat = 0

    /// Kut koji je stvarno primijenjen na preview.
    private(set) var appliedAngle: CGFloat = 0

    /// Kut koji Apple smatra ispravnim za snimanje (samo za log).
    private(set) var captureAngle: CGFloat = 0

    /// Je li ijedan kut ikad primijenjen — ako nije, preview je na zadanih 90°.
    private(set) var hasAppliedAngle = false

    var onLog: ((String) -> Void)?

    private static let manualOffsetKey = "rallyref.rotation.manualOffset"

    init() {
        if let stored = UserDefaults.standard.object(forKey: Self.manualOffsetKey) as? Double {
            manualOffset = CGFloat(stored.truncatingRemainder(dividingBy: 360))
        }
    }

    var isManuallyAdjusted: Bool { manualOffset != 0 }

    /// Postavi preview sloj. Koordinator se stvara čim su zadovoljena oba
    /// uvjeta (sloj u hijerarhiji i poznat uređaj) — ne nužno u ovom pozivu.
    func attach(previewLayer: AVCaptureVideoPreviewLayer, isInHierarchy: Bool) {
        self.previewLayer = previewLayer
        self.isInHierarchy = isInHierarchy

        if !isInHierarchy {
            onLog?("preview sloj još nije u hijerarhiji — čekam s rotacijom")
            return
        }

        startCoordinatorIfPossible()

        // I bez koordinatora moramo preuzeti kontrolu nad kutom: zadani kut
        // preview konekcije je 90° (portret), pa bi slika ostala zarotirana.
        applyEffectiveAngle()
    }

    /// Uređaj je postao poznat (kamera je konfigurirana).
    func setDevice(_ device: AVCaptureDevice?) {
        self.device = device
        startCoordinatorIfPossible()
        applyEffectiveAngle()
    }

    /// Dodaj 90° na ručni iskorak (kružno) — svaki tap vidljivo okreće sliku.
    func cycleManualOffset() {
        manualOffset = (manualOffset + 90).truncatingRemainder(dividingBy: 360)
        UserDefaults.standard.set(Double(manualOffset), forKey: Self.manualOffsetKey)
        applyEffectiveAngle()
        onLog?("ručna rotacija: \(Int(appliedAngle))°")
    }

    func resetManualOffset() {
        manualOffset = 0
        UserDefaults.standard.set(0.0, forKey: Self.manualOffsetKey)
        applyEffectiveAngle()
    }

    /// Ponovno primijeni kut. Zove se nakon pokretanja sesije i pri povratku
    /// aplikacije u prvi plan — AVFoundation zna resetirati kut.
    func refresh() {
        applyEffectiveAngle()
    }

    /// Ako je AVFoundation pregazio naš kut, vrati ga. Vraća `true` ako je
    /// nešto promijenjeno (za log).
    @discardableResult
    func ensureApplied() -> Bool {
        guard let connection = previewLayer?.connection else { return false }
        guard hasAppliedAngle, connection.videoRotationAngle != appliedAngle else { return false }
        onLog?("kut je bio vraćen na \(Int(connection.videoRotationAngle))° — vraćam \(Int(appliedAngle))°")
        applyEffectiveAngle()
        return true
    }

    var description: String {
        guard hasAppliedAngle else {
            return hasAppliedAngle ? "" : (previewLayer?.connection == nil ? "čeka sesiju" : "nije primijenjeno")
        }
        let applied = Int(appliedAngle)
        return manualOffset == 0 ? "\(applied)° auto" : "\(applied)° ručno"
    }

    // MARK: - Privatno

    private func startCoordinatorIfPossible() {
        guard coordinator == nil, isInHierarchy, let device, let previewLayer else { return }

        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        self.coordinator = coordinator
        onLog?("coordinator rotacije pokrenut")

        previewObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview,
            options: [.initial, .new]
        ) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.automaticAngle = angle
                self.applyEffectiveAngle()
            }
        }

        captureObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture,
            options: [.initial, .new]
        ) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            Task { @MainActor [weak self] in
                self?.captureAngle = angle
            }
        }
    }

    private func applyEffectiveAngle() {
        let effective = (automaticAngle + manualOffset).truncatingRemainder(dividingBy: 360)
        let normalized = effective < 0 ? effective + 360 : effective

        guard let connection = previewLayer?.connection else {
            onLog?("preview konekcija još ne postoji — kut nije primijenjen (čekam da sesija krene)")
            return
        }

        if !hasAppliedAngle {
            onLog?("preview konekcija: zadani kut \(Int(connection.videoRotationAngle))°")
        }

        guard connection.isVideoRotationAngleSupported(normalized) else {
            onLog?("⚠️ kut \(Int(normalized))° nije podržan na preview konekciji")
            return
        }
        guard connection.videoRotationAngle != normalized || !hasAppliedAngle else { return }

        connection.videoRotationAngle = normalized
        appliedAngle = normalized
        hasAppliedAngle = true
        onLog?("rotacija previewa: \(Int(normalized))°"
               + (manualOffset == 0
                  ? " (auto \(Int(automaticAngle))°)"
                  : " (auto \(Int(automaticAngle))° + ručno \(Int(manualOffset))°)"))
    }
}
