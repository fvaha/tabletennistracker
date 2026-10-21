import CoreGraphics
import Foundation
import RallyCore
import UIKit

/// Oznaka objekta u kadru (ono što se crta preko slike: „igrač", „sto", „mreža").
///
/// Koordinate su **normalizirane (0–1) s ishodištem gore-lijevo**, isto kao
/// putanja loptice — pa se sve crta istim slojem preko previewa.
struct SceneLabel: Identifiable, Equatable, Sendable {

    enum Kind: String, Sendable {
        case player
        case umpire
        case scoreboard
        case table
        case net

        var title: String {
            switch self {
            case .player: return "igrač"
            case .umpire: return "sudac"
            case .scoreboard: return "semafor"
            case .table: return "sto"
            case .net: return "mreža"
            }
        }

        /// Crta li se okvir oko objekta?
        ///
        /// Sto i mreža se **ne** uokviruju: YOLO vraća osno poravnat
        /// pravokutnik, a sto je u perspektivi — okvir zato ne prati njegove
        /// ivice nego ih presijeca i izgleda kao greška. Za ivice bi trebala
        /// segmentacija ili 4 ključne točke (kutovi), čega u datasetu nema.
        /// Ostaje natpis („sto 52 %“), koji je točan i ne obećava oblik.
        var drawsBox: Bool {
            switch self {
            case .table, .net: return false
            case .player, .umpire, .scoreboard: return true
            }
        }

        /// Ide li natpis **ispod** objekta umjesto iznad?
        ///
        /// Igraču natpis ide iznad okvira (kao u Ultralyticsu); stolu i mreži
        /// ispod — da ne prekriva ploču po kojoj se igra i lopticu na njoj.
        var writesLabelBelow: Bool {
            switch self {
            case .table, .net: return true
            case .player, .umpire, .scoreboard: return false
            }
        }

        /// Boja klase — svaka klasa svoja, kao u Ultralytics aplikaciji.
        var color: UIColor {
            switch self {
            case .player: return UIColor(red: 0.20, green: 0.50, blue: 0.95, alpha: 1)
            case .table: return UIColor(red: 1.00, green: 0.58, blue: 0.10, alpha: 1)
            case .net: return UIColor(red: 0.25, green: 0.80, blue: 0.45, alpha: 1)
            case .umpire: return UIColor(red: 0.65, green: 0.40, blue: 0.95, alpha: 1)
            case .scoreboard: return UIColor(red: 0.10, green: 0.75, blue: 0.85, alpha: 1)
            }
        }
    }

    let id = UUID()
    let kind: Kind
    /// Normalizirani pravokutnik: x, y (gore-lijevo), širina, visina.
    let rect: CGRect
    /// Identitet kroz frameove (YOLO tracker) — crta se uz okvir.
    var trackID: Int?
    /// Pouzdanost detekcije (0–1).
    var confidence: Double

    init(kind: Kind, rect: CGRect, trackID: Int? = nil, confidence: Double = 1) {
        self.kind = kind
        self.rect = rect
        self.trackID = trackID
        self.confidence = confidence
    }

    /// Iz YOLO detekcije, s unaprijed poznatom vrstom.
    ///
    /// Mapiranje indeksa klase u vrstu **ne živi ovdje**, nego uz model
    /// (`YOLOModel.ClassMap`) — COCO i stolnoteniski model imaju različite
    /// indekse za istu stvar.
    init(_ detection: YOLODetection, kind: Kind) {
        self.init(
            kind: kind,
            rect: detection.rect,
            trackID: detection.trackID,
            confidence: detection.confidence
        )
    }

    static func == (lhs: SceneLabel, rhs: SceneLabel) -> Bool {
        lhs.kind == rhs.kind && lhs.rect == rhs.rect && lhs.trackID == rhs.trackID
    }
}
