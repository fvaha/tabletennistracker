import AVFoundation
import Foundation
import RallyCore

/// Stanje snimanja koje UI prikazuje. Nema tihih padova: ako fps padne ili se
/// uređaj pregrije, to je ovdje vidljivo.
struct CaptureHealthSnapshot: Equatable, Sendable {
    var measuredFPS: Double = 0
    var droppedFrames: Int = 0
    var bufferedFrames: Int = 0
    /// Nominalni frame rate u trenutnom modu (60 idle / 240 snimanje).
    var nominalFrameRate: Double = 240
    /// Trenutni ISO koji servo drži (0 dok se ne zna).
    var iso: Double = 0
    /// Zauzeće prstena frameova u MB.
    var bufferMemoryMB: Double = 0
    var warnings: [CaptureWarning] = []
    var thermalOrdinal: Int = 0
    var pressureOrdinal: Int = 0
    var thermalText: String = "nominalno"
    var pressureText: String = "nominalan"
    var isPausedByHeat: Bool = false

    /// ISO za prikaz u HUD-u.
    var isoText: String {
        iso > 0 ? String(format: "%.0f", iso) : "—"
    }

    /// Smije li se u ovom trenutku uopće snimati.
    var canCapture: Bool {
        !isPausedByHeat && thermalOrdinal < 2 && pressureOrdinal < 2
    }

    var statusLine: String {
        String(format: "%.1f fps · drop %d · prsten %d frameova", measuredFPS, droppedFrames, bufferedFrames)
    }
}

/// Spaja mjerenje frame ratea, termalno stanje i sistemski pritisak u jedan
/// snapshot za UI.
///
/// Termalna disciplina je obavezna: trajno snimanje na 240 fps pregrije telefon
/// i tiho ga sruši na 120 fps.
struct CaptureHealthMonitor: Sendable {

    /// Koliko burstova zaredom prije nego što tražimo pauzu.
    let burstsBeforeCooldown: Int

    init(burstsBeforeCooldown: Int = 5) {
        self.burstsBeforeCooldown = burstsBeforeCooldown
    }

    func snapshot(
        measuredFPS: Double,
        warnings: [CaptureWarning],
        bufferedFrames: Int,
        droppedFrames: Int,
        burstsSinceCooldown: Int,
        thermalState: ProcessInfo.ThermalState,
        pressureLevel: AVCaptureDevice.SystemPressureState.Level
    ) -> CaptureHealthSnapshot {
        var snapshot = CaptureHealthSnapshot()
        snapshot.measuredFPS = measuredFPS
        snapshot.warnings = warnings
        snapshot.bufferedFrames = bufferedFrames
        snapshot.droppedFrames = droppedFrames
        snapshot.thermalOrdinal = ordinal(thermalState)
        snapshot.pressureOrdinal = ordinal(pressureLevel)
        snapshot.thermalText = text(thermalState)
        snapshot.pressureText = text(pressureLevel)

        // Pauza: vruće, pod pritiskom, ili previše burstova zaredom.
        snapshot.isPausedByHeat =
            ordinal(thermalState) >= 2
            || ordinal(pressureLevel) >= 2
            || burstsSinceCooldown >= burstsBeforeCooldown
        return snapshot
    }

    private func ordinal(_ state: ProcessInfo.ThermalState) -> Int {
        switch state {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        default: return 1
        }
    }

    private func ordinal(_ level: AVCaptureDevice.SystemPressureState.Level) -> Int {
        switch level {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        case .shutdown: return 4
        default: return 1
        }
    }

    private func text(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominalno"
        case .fair: return "blago toplo"
        case .serious: return "vruće — snimanje pauzirano"
        case .critical: return "kritično — hladi uređaj"
        default: return "nepoznato"
        }
    }

    private func text(_ level: AVCaptureDevice.SystemPressureState.Level) -> String {
        switch level {
        case .nominal: return "nominalan"
        case .fair: return "blagi pritisak"
        case .serious: return "visok pritisak"
        case .critical: return "kritičan"
        case .shutdown: return "isključenje"
        default: return "nepoznat"
        }
    }
}
