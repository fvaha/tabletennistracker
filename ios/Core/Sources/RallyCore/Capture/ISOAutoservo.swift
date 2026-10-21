import Foundation

/// Parametri servo petlje za ISO.
///
/// Zašto servo, a ne fiksni ISO: pri 240 fps shutter je zaključan na 1/1000 s
/// (da loptica ne bude streaka), pa jedina slobodna varijabla ostaje ISO.
/// U dvorani je svjetlo gotovo uvijek preslabo za fiksni ISO, a auto-ekspozicija
/// bi nam promijenila shutter i time razorila mjerenje brzine iz blura.
public struct ISOAutoservoConfig: Equatable, Sendable {

    /// Ciljna srednja svjetlina u ROI-u (0–255).
    public var targetLuma: Double

    /// Relativna tolerancija unutar koje se ISO ne dira.
    public var toleranceFraction: Double

    /// Najveći relativni korak po jednoj korekciji (npr. 1.15 = ±15%).
    public var maxStepFactor: Double

    /// Donja granica ISO-a koju uređaj dopušta za aktivni format.
    public var minISO: Double

    /// Gornja granica ISO-a koju uređaj dopušta za aktivni format.
    public var maxISO: Double

    public init(
        targetLuma: Double = 128,
        toleranceFraction: Double = 0.08,
        maxStepFactor: Double = 1.15,
        minISO: Double = 34,
        maxISO: Double = 3400
    ) {
        self.targetLuma = targetLuma
        self.toleranceFraction = toleranceFraction
        self.maxStepFactor = maxStepFactor
        self.minISO = minISO
        self.maxISO = maxISO
    }
}

/// Servo koji iz izmjerene svjetline računa novi ISO. Čista funkcija — bez
/// AVFoundationa, pa se ponašanje može testirati bez uređaja.
public enum ISOAutoservo {

    /// Eksponent korekcije. 0.5 znači da se greška ispravlja polovično u
    /// svakom koraku — sprječava oscilacije oko cilja.
    public static let gain: Double = 0.5

    public static func nextISO(
        current: Double,
        measuredLuma: Double,
        config: ISOAutoservoConfig
    ) -> Double {
        guard measuredLuma > 1, current > 0 else { return clamp(current, config) }

        let relativeError = (config.targetLuma - measuredLuma) / config.targetLuma
        if abs(relativeError) <= config.toleranceFraction {
            return clamp(current, config)
        }

        // Premalo svjetla -> veći ISO, i obratno.
        let desiredFactor = pow(config.targetLuma / measuredLuma, gain)
        let limitedFactor = min(config.maxStepFactor, max(1 / config.maxStepFactor, desiredFactor))

        return clamp(current * limitedFactor, config)
    }

    /// Je li mjerenje unutar tolerancije (servo može mirovati).
    public static func isSettled(measuredLuma: Double, config: ISOAutoservoConfig) -> Bool {
        guard measuredLuma > 1 else { return false }
        let relativeError = abs(config.targetLuma - measuredLuma) / config.targetLuma
        return relativeError <= config.toleranceFraction
    }

    private static func clamp(_ value: Double, _ config: ISOAutoservoConfig) -> Double {
        min(config.maxISO, max(config.minISO, value))
    }
}
