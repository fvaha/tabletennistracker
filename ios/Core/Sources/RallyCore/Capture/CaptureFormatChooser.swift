import Foundation

/// Minimalni opis video formata, namjerno **neovisan o AVFoundationu**.
///
/// Razlog: odabir formata je logika koja odlučuje hoće li aplikacija raditi
/// na 240 fps — mora biti testabilna na macOS-u bez ijednog uređaja.
public struct VideoFormat: Equatable, Sendable {

    public let width: Int
    public let height: Int

    /// Najveći frame rate koji format podržava (fps).
    public let maxFrameRate: Double

    /// Najmanji frame rate koji format podržava (fps).
    public let minFrameRate: Double

    public init(width: Int, height: Int, maxFrameRate: Double, minFrameRate: Double = 0) {
        self.width = width
        self.height = height
        self.maxFrameRate = maxFrameRate
        self.minFrameRate = minFrameRate
    }

    public var pixelCount: Int { width * height }

    public var label: String { "\(width)x\(height)@\(Int(maxFrameRate.rounded()))" }
}

public enum CaptureFormatError: Error, Equatable {
    /// Nijedan format ne nudi 1080p brzinom koja nam treba.
    case noHighSpeedFormat(available: [String])
}

/// Koja će se brzina stvarno koristiti.
public enum CaptureTier: Equatable, Sendable {
    case full240
    case reduced120

    public var frameRate: Double {
        switch self {
        case .full240: return 240
        case .reduced120: return 120
        }
    }

    public var isDegraded: Bool { self == .reduced120 }
}

public struct CaptureFormatChoice: Equatable, Sendable {
    /// Indeks u originalnoj listi formata uređaja.
    public let index: Int
    public let format: VideoFormat
    public let tier: CaptureTier

    public init(index: Int, format: VideoFormat, tier: CaptureTier) {
        self.index = index
        self.format = format
        self.tier = tier
    }
}

/// Odabir formata snimanja po prioritetu:
///   1. 1920x1080 s >= 240 fps
///   2. 1920x1080 s >= 120 fps (degradirano, ali i dalje upotrebljivo)
///   3. greška — bolje otvoreno neuspjeti nego tiho snimati na 30 fps
public enum CaptureFormatChooser {

    public static let preferredWidth = 1920
    public static let preferredHeight = 1080
    public static let targetFrameRate: Double = 240
    public static let minimumFrameRate: Double = 120

    public static func choose(from formats: [VideoFormat]) throws -> CaptureFormatChoice {
        let matching = formats.enumerated().filter { isPreferredSize($0.element) }
        if let choice = pick(from: matching, tier: .full240, atLeast: targetFrameRate) {
            return choice
        }
        if let choice = pick(from: matching, tier: .reduced120, atLeast: minimumFrameRate) {
            return choice
        }
        throw CaptureFormatError.noHighSpeedFormat(available: formats.map(\.label))
    }

    /// AVFoundation ponekad prijavi dimenzije u orijentaciji senzora
    /// (npr. 1080x1920 u portretu), pa dimenzije uspoređujemo
    /// neosjetljivo na orijentaciju.
    public static func isPreferredSize(_ format: VideoFormat) -> Bool {
        let landscape = format.width == preferredWidth && format.height == preferredHeight
        let portrait = format.width == preferredHeight && format.height == preferredWidth
        return landscape || portrait
    }

    /// Bira format s **najmanjim dovoljnim** frame rateom (manje struje i
    /// topline — ključno na 240 fps u ruci), a kod istog frame ratea veću
    /// rezoluciju.
    private static func pick(
        from candidates: [(offset: Int, element: VideoFormat)],
        tier: CaptureTier,
        atLeast minimum: Double
    ) -> CaptureFormatChoice? {
        let viable = candidates.filter { $0.element.maxFrameRate >= minimum }
        let best = viable.min { lhs, rhs in
            if lhs.element.maxFrameRate != rhs.element.maxFrameRate {
                return lhs.element.maxFrameRate < rhs.element.maxFrameRate
            }
            return lhs.element.pixelCount > rhs.element.pixelCount
        }
        guard let best else { return nil }
        return CaptureFormatChoice(index: best.offset, format: best.element, tier: tier)
    }
}
