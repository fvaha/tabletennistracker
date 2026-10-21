import Foundation

/// ITTF specifikacija stola. Sve mjere su u metrima (SI).
///
/// Referentni koordinatni sustav (vidi docs/GEOMETRY.md):
///   X = duža os stola (2.74 m), Y = kraća os (1.525 m),
///   Z = visina iznad površine ploče.
///   Ishodište = sredina ploče, na površini ploče.
public enum TableModel {

    /// Duža os ploče.
    public static let length: Double = 2.74

    /// Kraća os ploče.
    public static let width: Double = 1.525

    /// Visina ploče mjerena od poda.
    public static let surfaceHeight: Double = 0.76

    /// Visina mreže iznad površine ploče.
    public static let netHeight: Double = 0.1525

    /// Mreža prelazi rub ploče za toliko sa svake strane.
    public static let netOverhang: Double = 0.1525

    public static var halfLength: Double { length / 2 }
    public static var halfWidth: Double { width / 2 }

    /// Ukupna širina koju mreža pokriva (ploča + oba prevjesa).
    public static var netTotalWidth: Double { width + 2 * netOverhang }

    /// Je li točka (x, y) unutar tlocrta ploče. Rub se računa kao "unutra"
    /// jer po ITTF-u loptica koja pogodi gornji rub ploče ostaje u igri.
    public static func containsOnSurface(x: Double, y: Double) -> Bool {
        abs(x) <= halfLength && abs(y) <= halfWidth
    }
}
