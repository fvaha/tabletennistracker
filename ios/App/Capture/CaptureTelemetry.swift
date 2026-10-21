import Foundation
import RallyCore

/// Mjerenja koja se pune s video reda i čitaju s glavnog reda.
///
/// Swift 6 ne dopušta dijeljenje mutabilnog stanja bez izričitog dogovora.
/// Ovaj razred **je** taj dogovor: jedan lock, unutra sve što video red zna
/// (fps, izgubljeni frameovi, ISO, broj frameova), a van samo nepromjenjive
/// kopije (`Snapshot`). Time glavni red nikad ne čita stanje koje se mijenja.
final class CaptureTelemetry: @unchecked Sendable {

    /// Nepromjenjiva kopija za glavni red.
    struct Snapshot: Sendable {
        var nominalFrameRate: Double
        var measuredFPS: Double
        var droppedFrames: Int
        var bufferedFrames: Int
        var capacity: Int
        var iso: Double
        var burstsSinceCooldown: Int
        var warnings: [CaptureWarning]

        static let empty = Snapshot(
            nominalFrameRate: 240, measuredFPS: 0, droppedFrames: 0,
            bufferedFrames: 0, capacity: 0, iso: 0,
            burstsSinceCooldown: 0, warnings: []
        )
    }

    private let lock = NSLock()
    private var meter: FrameRateMeter
    private var nominalFrameRate: Double
    private var capacity: Int
    private var bufferedFrames = 0
    private var iso: Double = 0
    private var bursts = 0
    private var frameIndex = 0
    private var intrinsicsRead = false
    private var ingestFailureLogged = false
    private var lastHealthPublish: Double = 0

    init(nominalFrameRate: Double, capacity: Int) {
        self.nominalFrameRate = nominalFrameRate
        self.capacity = capacity
        self.meter = FrameRateMeter(nominalFrameRate: nominalFrameRate)
    }

    /// Nova kamera konfigurirana — resetiraj metar i kapacitet prstena.
    func reconfigure(nominalFrameRate: Double, capacity: Int) {
        lock.lock()
        defer { lock.unlock() }
        self.nominalFrameRate = nominalFrameRate
        self.capacity = capacity
        self.meter = FrameRateMeter(nominalFrameRate: nominalFrameRate)
        bufferedFrames = 0
    }

    /// Promijeni nominalni frame rate (60 ↔ 240) bez diranja prstena.
    func setNominalFrameRate(_ fps: Double) {
        lock.lock()
        defer { lock.unlock() }
        nominalFrameRate = fps
        meter = FrameRateMeter(nominalFrameRate: fps)
    }

    // MARK: - Piše video red

    func recordFrame(timestamp: Double) {
        lock.lock()
        meter.record(timestamp: timestamp)
        lock.unlock()
    }

    func reportBuffered(frames: Int) {
        lock.lock()
        bufferedFrames = frames
        lock.unlock()
    }

    func reportISO(_ value: Double) {
        lock.lock()
        iso = value
        lock.unlock()
    }

    /// Zabilježi burst i vrati koliko ih je bilo od zadnjeg hlađenja.
    @discardableResult
    func noteBurst() -> Int {
        lock.lock()
        defer { lock.unlock() }
        bursts += 1
        return bursts
    }

    func clearCooldown() {
        lock.lock()
        bursts = 0
        lock.unlock()
    }

    /// Redni broj framea — koristi se za ritam uzorkovanja (servo, zdravlje).
    func nextFrameIndex() -> Int {
        lock.lock()
        defer { lock.unlock() }
        frameIndex += 1
        return frameIndex
    }

    var hasIntrinsics: Bool {
        lock.lock()
        defer { lock.unlock() }
        return intrinsicsRead
    }

    func markIntrinsicsRead() {
        lock.lock()
        intrinsicsRead = true
        lock.unlock()
    }

    /// Prvi neuspjeli ingest se ispisuje u log (s detaljima pixela) — bez toga
    /// se ne može razlikovati "frame nije stigao" od "frame je stigao, ali nije
    /// u formatu koji znamo pročitati".
    func shouldLogIngestFailure() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !ingestFailureLogged else { return false }
        ingestFailureLogged = true
        return true
    }

    /// Treba li osvježiti UI (4× u sekundi, ne 240×).
    func shouldPublishHealth(timestamp: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard timestamp - lastHealthPublish > 0.25 else { return false }
        lastHealthPublish = timestamp
        return true
    }

    // MARK: - Čita glavni red

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let sample = meter.sample
        return Snapshot(
            nominalFrameRate: nominalFrameRate,
            measuredFPS: sample.fps,
            droppedFrames: sample.droppedFrames,
            bufferedFrames: bufferedFrames,
            capacity: capacity,
            iso: iso,
            burstsSinceCooldown: bursts,
            warnings: meter.warnings
        )
    }
}
