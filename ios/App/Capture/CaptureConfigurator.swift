import AVFoundation
import Foundation
import RallyCore

/// Izvještaj o tome što je konfigurirano — ide u UI i u log, da nikad ne
/// moramo nagađati radi li kamera stvarno na 240 fps.
struct CaptureConfigurationReport: Equatable, Sendable {
    var formatLabel: String
    var tier: CaptureTier
    var frameRate: Double
    var horizontalFOVDegrees: Double
    /// Fokalna duljina u pikselima, izračunata iz FOV-a aktivnog formata.
    /// Koristi se kao inicijalizacija za fit kamere u Fazi 1.
    var focalLengthPixels: Double
    var isoRange: ClosedRange<Double>
    var shutterDenominator: Int32
    var log: [String]

    var summary: String {
        String(
            format: "%@ @ %.0f fps, f = %.0f px (FOV %.1f°), ISO %.0f–%.0f, shutter 1/%d s",
            formatLabel, frameRate, focalLengthPixels, horizontalFOVDegrees,
            isoRange.lowerBound, isoRange.upperBound, shutterDenominator
        )
    }
}

enum CaptureSetupError: Error, LocalizedError, Equatable {
    case noHighSpeedFormat(available: [String])
    case cannotLockDevice(String)

    var errorDescription: String? {
        switch self {
        case .noHighSpeedFormat(let available):
            return "Nema 1080p formata na 120 ili 240 fps. Dostupno: \(available.joined(separator: ", "))"
        case .cannotLockDevice(let detail):
            return "Ne mogu zaključati kameru za konfiguraciju: \(detail)"
        }
    }
}

/// Postavlja kameru u režim u kojem je analiza moguća:
/// 1080p na 240 fps, ekspozicija zaključana na 1/1000 s, stabilizacija isključena,
/// balans bijelog zaključan, HDR i low-light boost isključeni.
///
/// Redoslijed poziva je obavezan — `activeVideoMinFrameDuration` postavljen
/// prije `activeFormat` se resetira i app završi s 30 fps "bez greške".
enum CaptureConfigurator {

    /// Zaključana ekspozicija. Pri 30 m/s loptica prijeđe 3 cm/ms, pa 1 ms
    /// ekspozicije daje trag od 3 cm — manje od promjera loptice (4 cm).
    /// Na 1/240 s trag bi bio 12.5 cm i loptica se izgubi.
    static let defaultShutterDenominator: Int32 = 1000

    static func configure(
        _ device: AVCaptureDevice,
        shutterDenominator: Int32 = defaultShutterDenominator
    ) throws -> CaptureConfigurationReport {
        var log: [String] = []

        let formats = device.formats.map { format -> VideoFormat in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let rates = format.videoSupportedFrameRateRanges
            return VideoFormat(
                width: Int(dims.width),
                height: Int(dims.height),
                maxFrameRate: rates.map(\.maxFrameRate).max() ?? 0,
                minFrameRate: rates.map(\.minFrameRate).min() ?? 0
            )
        }
        log.append("dostupno formata: \(formats.count)")
        log.append("kandidati: " + formats.filter { CaptureFormatChooser.isPreferredSize($0) }
            .map(\.label).joined(separator: ", "))

        let choice: CaptureFormatChoice
        do {
            choice = try CaptureFormatChooser.choose(from: formats)
        } catch {
            throw CaptureSetupError.noHighSpeedFormat(available: formats.map(\.label))
        }

        let format = device.formats[choice.index]
        guard let range = format.videoSupportedFrameRateRanges
            .filter({ $0.maxFrameRate >= choice.tier.frameRate })
            .min(by: { $0.maxFrameRate < $1.maxFrameRate })
        else {
            throw CaptureSetupError.noHighSpeedFormat(available: formats.map(\.label))
        }

        do {
            try device.lockForConfiguration()
        } catch {
            throw CaptureSetupError.cannotLockDevice(error.localizedDescription)
        }
        defer { device.unlockForConfiguration() }

        // 1. Format PRVO.
        device.activeFormat = format

        // 2. Frame trajanje POSLIJE formata (inače se resetira).
        device.activeVideoMinFrameDuration = range.minFrameDuration
        device.activeVideoMaxFrameDuration = range.minFrameDuration

        // 3. Stabilizacija se isključuje na konekciji izlaza (vidi
        //    disableStabilization) — postoji tek nakon dodavanja izlaza.

        // 4. HDR isključen — po-frame tone mapping mijenja svjetlinu lopice.
        if device.activeFormat.isVideoHDRSupported {
            device.automaticallyAdjustsVideoHDREnabled = false
            device.isVideoHDREnabled = false
        }

        // 5. Low-light boost isključen — diže šum i mijenja ekspoziciju potiho.
        if device.isLowLightBoostSupported {
            device.automaticallyEnablesLowLightBoostWhenAvailable = false
        }

        // 6. Balans bijelog zaključan — inače se boja lopice mijenja tijekom rallyja.
        if device.isWhiteBalanceModeSupported(.locked) {
            device.whiteBalanceMode = .locked
        }

        // 7. Ekspozicija: AUTOMATSKA. Za praćenje loptice (a ne mjerenje brzine)
        //    loptica mora uvijek biti vidljiva — auto-ekspozicija se prilagođava
        //    svjetlu. Zaključan shutter (1/1000 s) je za fazu mjerenja brzine, a
        //    u mraku daje crnu sliku na kojoj nema što pratiti.
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        log.append("ekspozicija: automatska (za praćenje)")

        // 8. Geometrijska korekcija isključena i držati je konzistentnom:
        //    promjena tijekom sesije promijeni fokalnu duljinu i baci kalibraciju.
        if device.isGeometricDistortionCorrectionSupported {
            device.isGeometricDistortionCorrectionEnabled = false
        }

        device.isSubjectAreaChangeMonitoringEnabled = false
        device.videoZoomFactor = 1.0

        let fov = Double(device.activeFormat.videoFieldOfView)
        let width = Double(CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription).width)
        let focalPixels = fov > 0 && fov < 180
            ? (width / 2) / tan(fov * .pi / 360)
            : 0
        let isoRange = Double(format.minISO)...Double(format.maxISO)

        log.append("izabran \(choice.format.label) [\(choice.tier)]")
        log.append("auto ekspozicija · EIS off · WB locked · GDC off")

        return CaptureConfigurationReport(
            formatLabel: choice.format.label,
            tier: choice.tier,
            frameRate: choice.tier.frameRate,
            horizontalFOVDegrees: fov,
            focalLengthPixels: focalPixels,
            isoRange: isoRange,
            shutterDenominator: shutterDenominator,
            log: log
        )
    }

    /// Primijeni novi ISO uz zadržanu ekspoziciju. Vraća stvarno postavljeni ISO.
    @discardableResult
    static func applyISO(_ iso: Double, to device: AVCaptureDevice, shutterDenominator: Int32) -> Double? {
        guard device.isExposureModeSupported(.custom) else { return nil }
        let clamped = min(device.activeFormat.maxISO, max(device.activeFormat.minISO, Float(iso)))
        do {
            try device.lockForConfiguration()
            device.setExposureModeCustom(
                duration: CMTime(value: 1, timescale: shutterDenominator),
                iso: clamped,
                completionHandler: nil
            )
            device.unlockForConfiguration()
            return Double(clamped)
        } catch {
            return nil
        }
    }

    /// Postavi konekcije izlaza za mjerenje: isključi stabilizaciju i uključi
    /// dostavu kalibracijskih parametara kamere.
    ///
    /// EIS pomiče i iskrivljuje frameove nepredvidivo — geometrija stola se
    /// "šeta" pa fit kamere i mjerenje brzine postaju nepouzdani.
    ///
    /// Kamera smije dostavljati intrinsics SAMO dok je stabilizacija isključena
    /// (Apple to izričito navodi), pa ove dvije stvari idu zajedno.
    /// Konekcije postoje tek nakon što je izlaz dodan u sesiju.
    @discardableResult
    static func configureOutputConnections(_ connections: [AVCaptureConnection]) -> [String] {
        var log: [String] = []
        for connection in connections {
            // Analitički buffer ostaje NEROTIRAN (0°).
            //
            // Apple: postavljanje kuta na izlaz koji fizički rotira buffere
            // zahtijeva dugačku konfiguraciju render pipelinea i mora se
            // odraditi PRIJE startRunning. Osim toga, rotirani buffer mijenja
            // dimenzije i koordinatni sustav — a cijeli pipeline (kalibracija,
            // mjerenja, provjereni rezultati na snimci) radi u 1920×1080.
            // Preview se rotira zasebno i to je besplatno (layer transform).
            if connection.isVideoRotationAngleSupported(0), connection.videoRotationAngle != 0 {
                connection.videoRotationAngle = 0
                log.append("analitički buffer: rotacija 0°")
            }
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .off
                log.append("EIS off (aktivno: \(String(describing: connection.activeVideoStabilizationMode.rawValue)))")
            }
            if connection.isCameraIntrinsicMatrixDeliverySupported {
                connection.isCameraIntrinsicMatrixDeliveryEnabled = true
                log.append("dostava intrinsics uključena")
            } else {
                log.append("⚠️ intrinsics nisu dostupni — fokalna duljina se procjenjuje iz FOV-a")
            }
        }
        return log
    }

    /// Zaključaj fokus (bez odgode).
    ///
    /// Kontinuirani autofokus na 240 fps "lovi" i trese kadar, što kvari
    /// geometriju — pa se fokus zaključa nakon što se stabilizira.
    static func lockFocus(_ device: AVCaptureDevice) {
        guard device.isFocusModeSupported(.locked) else { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.focusMode = .locked
        device.unlockForConfiguration()
    }
}
