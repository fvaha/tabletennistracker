import AVFoundation
import Foundation

/// Jedno mjesto gdje je AVFoundation kompromis prema Swift 6 eksplicitan.
///
/// `AVCaptureSession`, `AVCaptureDevice` i `AVCaptureConnection` nisu `Sendable`,
/// ali ih AVFoundation interno čuva zaključavanjem i dopušta im pristup s više
/// redova (konfiguracija na session redu, ISO servo na video redu).
/// Umjesto da `nonisolated(unsafe)` razbacamo po cijelom kontroleru, sve
/// neprovjereno stanje je ovdje — pa je na jednom mjestu vidljivo koliki je rizik.
final class CameraHardware: @unchecked Sendable {

    let session = AVCaptureSession()
    let videoOutput = AVCaptureVideoDataOutput()
    /// Izlaz za snimanje normalnog videa (u galeriju) — 60 fps, HEVC, bez
    /// pregrijavanja jer ne radi na 240 fps nego na idle fps.
    let movieOutput = AVCaptureMovieFileOutput()

    private let lock = NSLock()
    private var _device: AVCaptureDevice?

    var device: AVCaptureDevice? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _device
        }
        set {
            lock.lock()
            _device = newValue
            lock.unlock()
        }
    }

    /// Postavi ISO uz zadržanu ekspoziciju. Vraća stvarno postavljeni ISO.
    func applyISO(_ iso: Double, shutterDenominator: Int32) -> Double? {
        guard let device else { return nil }
        return CaptureConfigurator.applyISO(iso, to: device, shutterDenominator: shutterDenominator)
    }

    /// Postavi frame rate (npr. 60 za idle, 240 za snimanje).
    ///
    /// Kamera NIJE cijelo vrijeme na 240 fps — to pregrije senzor i tiho ga
    /// sruši na ~40 fps. Miruje na 60 fps, a 240 fps se uključuje samo tijekom
    /// 1-sekundnog bursta.
    @discardableResult
    func setFrameRate(_ fps: Double) -> Bool {
        guard let device else { return false }
        guard (try? device.lockForConfiguration()) != nil else { return false }
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: Int32(fps))
        device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: Int32(fps))
        device.unlockForConfiguration()
        return true
    }

    /// Postavi trajni autofokus s točkom zanimanja.
    ///
    /// **Ne zaključavaj fokus po defaultu.** Prva verzija je fokusirala jednom
    /// pa zaključala nakon 1,5 s — u dvorani se tada fokus zaključa na pogrešnoj
    /// udaljenosti (igrač u prolazu, tamna pozadina) i slika ostane trajno mutna.
    /// Trajni autofokus je za fiksni stativ točno ono što treba; korisnik može
    /// zaključati ručno ako želi.
    func startContinuousAutoFocus() {
        guard let device else { return }
        guard device.isFocusModeSupported(.continuousAutoFocus) else { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        if device.isFocusPointOfInterestSupported {
            device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.55)
        }
        device.focusMode = .continuousAutoFocus
        device.unlockForConfiguration()
    }

    /// Zaključaj fokus na trenutnoj udaljenosti (za stativ i fiksnu scenu).
    func lockFocus() {
        guard let device else { return }
        CaptureConfigurator.lockFocus(device)
    }

    /// Vrati trajni autofokus.
    func unlockFocus() {
        startContinuousAutoFocus()
    }

    var isFocusLocked: Bool {
        device?.focusMode == .locked
    }

    /// Termalni pritisak sustava — dio zdravlja snimanja.
    var pressureLevel: AVCaptureDevice.SystemPressureState.Level {
        device?.systemPressureState.level ?? .nominal
    }
}
