import Foundation

/// ITTF specifikacija loptice za stolni tenis.
///
/// Promjer 40 mm je standard od 2000. godine (prije toga 38 mm), a tolerancija
/// je ±0.5 mm — što je važno jer monokularna procjena dubine (Faza 1.6)
/// koristi upravo radijus loptice kao mjerilo dubine.
public enum BallSpec {

    /// Nominalni promjer u metrima.
    public static let diameter: Double = 0.040

    /// Nominalni radijus u metrima.
    public static let radius: Double = diameter / 2

    /// Donja granica radijusa po ITTF toleranciji (40 - 0.5 mm).
    public static let radiusMin: Double = 0.01975

    /// Gornja granica radijusa po ITTF toleranciji (40 + 0.5 mm).
    public static let radiusMax: Double = 0.02025

    /// Masa loptice u kilogramima (2.7 g ± 0.1 g).
    public static let mass: Double = 0.0027

    public static func isValidRadius(_ radius: Double) -> Bool {
        radius >= radiusMin && radius <= radiusMax
    }
}
