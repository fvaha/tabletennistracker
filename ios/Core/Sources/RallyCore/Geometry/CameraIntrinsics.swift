import Foundation

/// Kalibracijski parametri kamere: fokalne duljine i glavna točka u pikselima,
/// uz rezoluciju na koju se odnose.
///
/// Ako ih uređaj dostavi (iOS to radi kroz prilog sample buffera), koristimo
/// stvarne; inače se procjenjuju iz kuta gledanja. Razlika nije akademska:
/// fokalna duljina skalira dubinu, a dubina skalira brzinu loptice.
public struct CameraIntrinsics: Equatable, Sendable {

    public var fx: Double
    public var fy: Double
    public var cx: Double
    public var cy: Double
    public var referenceWidth: Int
    public var referenceHeight: Int

    public init(fx: Double, fy: Double, cx: Double, cy: Double, referenceWidth: Int, referenceHeight: Int) {
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
        self.referenceWidth = referenceWidth
        self.referenceHeight = referenceHeight
    }

    /// Intrinsics za snimku 1920×1080 s glavnom točkom u središtu i zadanom
    /// fokalnom duljinom. Koristi se kao inicijalizacija kad uređaj ne
    /// dostavlja kalibraciju.
    public static func centered(focalLength: Double, width: Int, height: Int) -> CameraIntrinsics {
        CameraIntrinsics(
            fx: focalLength,
            fy: focalLength,
            cx: Double(width) / 2,
            cy: Double(height) / 2,
            referenceWidth: width,
            referenceHeight: height
        )
    }

    /// Procjena fokalne duljine iz horizontalnog kuta gledanja (u stupnjevima).
    public static func fromHorizontalFOV(_ degrees: Double, width: Int, height: Int) -> CameraIntrinsics? {
        guard degrees > 1, degrees < 179 else { return nil }
        let focal = (Double(width) / 2) / tan(degrees * .pi / 360)
        return centered(focalLength: focal, width: width, height: height)
    }

    /// Skaliraj na drugu rezoluciju (npr. radnu 960×540 iz 1920×1080).
    public func scaled(toWidth width: Int, height: Int) -> CameraIntrinsics {
        guard referenceWidth > 0, referenceHeight > 0 else { return self }
        let scaleX = Double(width) / Double(referenceWidth)
        let scaleY = Double(height) / Double(referenceHeight)
        return CameraIntrinsics(
            fx: fx * scaleX,
            fy: fy * scaleY,
            cx: cx * scaleX,
            cy: cy * scaleY,
            referenceWidth: width,
            referenceHeight: height
        )
    }

    /// Skaliraj uniformno (isti faktor za x i y) — koristi se kad radimo
    /// centrirani kvadrat iz veće snimke.
    public func scaledUniformly(toWidth width: Int, toHeight height: Int, offsetX: Double, offsetY: Double) -> CameraIntrinsics {
        guard referenceWidth > 0 else { return self }
        let scale = Double(width) / Double(referenceWidth)
        return CameraIntrinsics(
            fx: fx * scale,
            fy: fy * scale,
            cx: (cx - offsetX) * scale,
            cy: (cy - offsetY) * scale,
            referenceWidth: width,
            referenceHeight: height
        )
    }

    /// Relativna razlika prema drugim intrinsicsima — koristi se za upozorenje
    /// kad procjena iz FOV-a i stvarna kalibracija ne odgovaraju.
    public func relativeFocalDifference(from other: CameraIntrinsics) -> Double {
        guard other.fx != 0 else { return .infinity }
        return abs(fx - other.fx) / other.fx
    }
}
