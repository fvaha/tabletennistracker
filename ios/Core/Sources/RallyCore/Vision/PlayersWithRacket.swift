import CoreGraphics
import Foundation

/// Igrač je **onaj koji drži reket**. Sve ostalo oko stola je nebitno.
///
/// Geometrija sama ne može razlikovati igrača od gledatelja: sjedeći gledatelj
/// iza stola ima isto vodoravno preklapanje sa stolom kao igrač koji stoji, pa
/// ga pravilo po preklapanju propusti (izmjereno na pravoj slici: 77 % igrač,
/// a čovjek sjedi).
///
/// Reket je dokaz koji geometrija ne može krivotvoriti: drži se u ruci, pa
/// njegova kutija pada **unutar** kutije osobe koja ga drži.
public enum PlayersWithRacket {

    /// Koliki dio reketove kutije mora pasti u kutiju osobe.
    ///
    /// Ne 100 %: reket je u ruci i u zamahu zna dijelom viriti izvan tijela.
    /// Ne premalo: reket u zamahu prijeđe preko druge osobe u kadru.
    public static let minOverlap = 0.35

    /// Tolerancija ruba tijela (udio širine/visine osobe).
    public static let bodyMargin = 0.05

    /// Najviše igrača — dva na dva.
    public static let maximumPlayers = 4

    /// Zadrži samo osobe koje drže reket.
    ///
    /// - Parameters:
    ///   - persons: detekcije osoba (sortirane po pouzdanosti).
    ///   - rackets: detekcije reketa u istom frameu.
    /// - Returns: osobe s reketom, najviše `maximumPlayers`.
    public static func filter(
        persons: [YOLODetection],
        rackets: [YOLODetection],
        minOverlap: Double = minOverlap,
        bodyMargin: Double = bodyMargin,
        maximum: Int = maximumPlayers
    ) -> [YOLODetection] {
        guard !persons.isEmpty else { return [] }
        guard !rackets.isEmpty else { return [] }

        let players = persons.filter { person in
            let body = person.rect.insetBy(
                dx: -bodyMargin * person.rect.width,
                dy: -bodyMargin * person.rect.height
            )
            return rackets.contains { racket in
                let intersection = body.intersection(racket.rect)
                guard !intersection.isNull else { return false }
                let area = racket.rect.width * racket.rect.height
                guard area > 0 else { return false }
                return (intersection.width * intersection.height) / area >= minOverlap
            }
        }

        // Detekcije ulaze sortirane po pouzdanosti.
        return Array(players.prefix(maximum))
    }
}
