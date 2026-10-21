import Foundation
import RallyCore

/// ISO servo koji živi na video redu — svoje stanje čuva pod lockom.
///
/// Zašto zaseban razred: servo odlučuje i izvršava na video redu (čita mjerenje
/// svjetline, mijenja ISO), a Swift 6 ne dopušta da video red dira stanje
/// glavnog reda. Cijela odluka je u jednom `Sendable` sanduku s lockom, a
/// glavni red samo prosljeđuje želje korisnika (`setShutter`).
final class ISOServo: @unchecked Sendable {

    /// Što servo traži od hardvera u ovom tiku.
    struct Decision: Sendable {
        /// Novi ISO, ako ga treba promijeniti.
        var iso: Double?
    }

    private let lock = NSLock()

    private var config: ISOAutoservoConfig?
    private var currentISO: Double = 200
    private var shutter: Int32 = CaptureConfigurator.defaultShutterDenominator
    private var lastTick: Double = 0
    /// Scena je pretamna i na maksimalnom ISO-u — loptica se ne vidi.
    private var tooDark = false

    /// Servo radi 2× u sekundi: dovoljno brzo da prati promjenu svjetla,
    /// dovoljno rijetko da ne izazove oscilacije.
    private let minimumTickInterval: Double = 0.5

    var isConfigured: Bool {
        lock.lock()
        defer { lock.unlock() }
        return config != nil
    }

    /// ISO koji servo trenutno drži (samo za čitanje iz UI-a).
    var currentISOValue: Double {
        lock.lock()
        defer { lock.unlock() }
        return currentISO
    }

    var shutterDenominator: Int32 {
        lock.lock()
        defer { lock.unlock() }
        return shutter
    }

    /// True kad je scena pretamna i na maksimalnom ISO-u (loptica se ne vidi).
    /// UI ovo prikazuje kao upozorenje — jer je to fizički problem (svjetlo),
    /// a ne greška u kodu.
    var isTooDark: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tooDark
    }

    func configure(_ config: ISOAutoservoConfig, initialISO: Double, shutterDenominator: Int32) {
        lock.lock()
        defer { lock.unlock() }
        self.config = config
        self.currentISO = initialISO
        self.shutter = shutterDenominator
        self.lastTick = 0
    }

    func setShutter(_ value: Int32) {
        lock.lock()
        shutter = value
        lock.unlock()
    }

    /// Hardver je potvrdio ISO — zapamti stvarnu vrijednost.
    func confirmISO(_ value: Double) {
        lock.lock()
        currentISO = value
        lock.unlock()
    }

    /// Jedan tik serva. Vraća nil ako se ISO ne mijenja.
    func tick(measuredLuma: Double, timestamp: Double) -> Decision? {
        lock.lock()
        defer { lock.unlock() }

        guard let config else { return nil }
        guard timestamp - lastTick > minimumTickInterval else { return nil }
        lastTick = timestamp

        let next = ISOAutoservo.nextISO(current: currentISO, measuredLuma: measuredLuma, config: config)
        let clamped = min(config.maxISO, max(config.minISO, next))

        // Pretamno = i na gotovo maksimalnom ISO-u svjetline je daleko ispod
        // cilja. To je upozorenje za korisnika (treba svjetlo), ne servo stanje.
        tooDark = measuredLuma < config.targetLuma * 0.5 && clamped >= config.maxISO * 0.9

        guard abs(clamped - currentISO) > 1 else { return nil }
        // Pretpostavi da je primijenjeno; hardver potvrđuje stvarnu vrijednost.
        currentISO = clamped
        return Decision(iso: clamped)
    }
}
