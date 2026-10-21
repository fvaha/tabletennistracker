import CoreGraphics
import Foundation

/// Kalibracija stola: 4 kuta u normaliziranim koordinatama (0–1, ishodište
/// gore-lijevo, u koordinatama analitičkog buffera na 0°).
///
/// Iz četiri kuta se izvodi sve što treba:
/// - `corners` → crtanje stola (četverokut),
/// - `netX` → na koju je stranu loptica pala (lijevo/desno od mreže) → poen,
/// - `boundingBox` → područje unutar kojeg se loptica traži (ROI).
///
/// Mreža se NE tapka zasebno: za bočni pogled (kamera sa strane) mreža je
/// okomita crta na sredini duljine stola, pa se izvodi iz četiri kuta.
struct TableCalibration: Equatable, Sendable {

    /// Redoslijed tapkanja: bližnji-lijevo, bližnji-desno, daljnji-desno,
    /// daljnji-lijevo (u smjeru kazaljke na satu gledano odozgo).
    var nearLeft: CGPoint
    var nearRight: CGPoint
    var farRight: CGPoint
    var farLeft: CGPoint

    var isComplete: Bool

    static let empty = TableCalibration(
        nearLeft: .zero, nearRight: .zero, farRight: .zero, farLeft: .zero,
        isComplete: false
    )

    var corners: [CGPoint] { [nearLeft, nearRight, farRight, farLeft] }

    /// X-pozicija mreže (sredina duljine stola) — granica lijevo/desno.
    var netX: Double {
        let farMid = (farLeft.x + farRight.x) / 2
        let nearMid = (nearLeft.x + nearRight.x) / 2
        return (farMid + nearMid) / 2
    }

    /// Mreža kao okomita crta (dva kraja) — za crtanje.
    var netLine: (CGPoint, CGPoint) {
        let minY = corners.map(\.y).min() ?? 0
        let maxY = corners.map(\.y).max() ?? 1
        return (CGPoint(x: netX, y: minY), CGPoint(x: netX, y: maxY))
    }

    /// Okvir stola (ROI) — uz malu marginu da obuhvati niske lukove.
    var boundingBox: CGRect {
        let xs = corners.map(\.x)
        let ys = corners.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max() else {
            return .zero
        }
        let marginY = (maxY - minY) * 0.12
        return CGRect(x: minX, y: minY - marginY, width: maxX - minX, height: maxY - minY + marginY * 2)
    }
}

/// Pohrana kalibracije u UserDefaults (JSON).
enum TableCalibrationStore {

    private static let key = "rallyref.table-calibration"

    static func load() -> TableCalibration? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(TableCalibration.self, from: data)
    }

    static func save(_ calibration: TableCalibration) {
        guard let data = try? JSONEncoder().encode(calibration) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

extension TableCalibration: Codable {
    enum CodingKeys: String, CodingKey {
        case nearLeft, nearRight, farRight, farLeft, isComplete
    }
}
