import SwiftUI

/// Zajednički izgled HUD-a: jedna paleta, jedan radius, jedno pravilo.
///
/// Sve boje i mjere na jednom mjestu da HUD izgleda kao jedna cjelina, a ne
/// kao skup komponenti koje se slučajno nađu na istom ekranu.
enum HUDTheme {

    /// Udaljenost od ruba ekrana.
    static let edge: CGFloat = 16

    /// Razmak između elemenata u nizu.
    static let gap: CGFloat = 10

    static let panelRadius: CGFloat = 14

    static let accent = Color(red: 0.28, green: 0.85, blue: 0.52)
    static let warning = Color(red: 1.00, green: 0.62, blue: 0.15)
    static let danger = Color(red: 1.00, green: 0.32, blue: 0.28)

    static let valueFont = Font.system(size: 15, weight: .semibold, design: .rounded)
    static let labelFont = Font.system(size: 9, weight: .bold, design: .rounded)
    static let monoFont = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let buttonFont = Font.system(size: 14, weight: .semibold, design: .rounded)

    /// Širina desne trake ikona (gumb + razmak) — HUD mora ostaviti toliko
    /// prostora na desnom rubu da se ne preklapa s njom.
    static let sideRailWidth: CGFloat = 52
}

/// Polkružna "staklena" podloga za komponente HUD-a.
private struct HUDChipModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
    }
}

/// Pravokutna "staklena" ploča za veće blokove (npr. log).
private struct HUDPanelModifier: ViewModifier {
    var radius: CGFloat = HUDTheme.panelRadius

    func body(content: Content) -> some View {
        content
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
            )
    }
}

/// Gumb HUD-a: jedan istaknut po ekranu, ostali neutralni.
struct HUDButtonStyle: ButtonStyle {

    var prominent = false
    var tint: Color = HUDTheme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(HUDTheme.buttonFont)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background {
                if prominent {
                    Capsule().fill(tint)
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay(
                Capsule().strokeBorder(.white.opacity(prominent ? 0 : 0.14), lineWidth: 0.5)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Jedno mjereno svojstvo: ikona + naziv + vrijednost.
struct HUDMetric: View {

    let icon: String
    let label: String
    let value: String
    var tint: Color = .white

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint.opacity(0.85))
                .frame(width: 13)

            VStack(alignment: .leading, spacing: 0) {
                Text(label.uppercased())
                    .font(HUDTheme.labelFont)
                    .foregroundStyle(.white.opacity(0.5))
                    .tracking(0.3)
                Text(value)
                    .font(HUDTheme.valueFont)
                    .foregroundStyle(tint)
                    .monospacedDigit()
            }
        }
        .modifier(HUDChipModifier())
    }
}

extension View {

    /// Omotaj u "staklenu" kapsulu.
    func hudChip() -> some View { modifier(HUDChipModifier()) }

    /// Omotaj u "staklenu" ploču.
    func hudPanel(radius: CGFloat = HUDTheme.panelRadius) -> some View {
        modifier(HUDPanelModifier(radius: radius))
    }
}
