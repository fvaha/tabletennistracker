import CoreGraphics
import Foundation

/// Pretvorba izlaza modela segmentacije u detekcije.
///
/// Model je NMS-free, kao i `YOLODecoder`, ali redak je **38 vrijednosti**:
/// `[x1, y1, x2, y2, pouzdanost, klasa]` + 32 koeficijenta. Za jednu klasu to je
/// 4 + 1 + 1 + 32 = 38; svaka dodatna klasa dodaje samo koeficijente.
///
/// Koordinate su u **pikselima kvadratnog ulaza** (0–`inputSize`), ne
/// normalizirane — dijele se s `inputSize`, isto kao u `YOLODecoder`.
public enum SegmentationDecoder {

    /// Broj vrijednosti u retku: kutija (4) + pouzdanost (1) + klasa (1) + koeficijenti (32).
    public static let rowLength = 38

    /// Broj koeficijenata — jedan po prototipnom planu.
    public static let coefficientCount = 32

    /// Pretvori redove izlaza u detekcije s koeficijentima.
    ///
    /// - Parameters:
    ///   - rows: redovi `[x1, y1, x2, y2, pouzdanost, klasa, koeficijenti…]`.
    ///   - inputSize: stranica kvadratne ulazne slike u čijim su pikselima koordinate.
    ///   - classes: koje klase zadržati; `nil` = sve.
    ///   - minConfidence: najmanja pouzdanost da detekcija uđe u rezultat.
    /// - Returns: detekcije sortirane po pouzdanosti, najsigurnije prve.
    public static func decode(
        rows: [[Double]],
        inputSize: Double,
        classes: Set<Int>? = nil,
        minConfidence: Double = 0.35
    ) -> [MaskedDetection] {
        guard inputSize > 0 else { return [] }
        var result = [MaskedDetection]()
        result.reserveCapacity(rows.count)

        // Redak bez svih 32 koeficijenta nema masku — ne može se dopuniti
        // nulama jer bi to dalo masku na pragu (sigmoid(0) = 0,5) koja se
        // čini ispravnom, a nije.
        for row in rows where row.count >= rowLength {
            let confidence = row[4]
            guard confidence >= minConfidence else { continue }

            let classIndex = Int(row[5].rounded())
            if let classes, !classes.contains(classIndex) { continue }

            let x1 = min(row[0], row[2])
            let x2 = max(row[0], row[2])
            let y1 = min(row[1], row[3])
            let y2 = max(row[1], row[3])

            // Pikseli ulaza → normalizirano (0–1), ishodište gore-lijevo.
            let rect = CGRect(
                x: x1 / inputSize,
                y: y1 / inputSize,
                width: (x2 - x1) / inputSize,
                height: (y2 - y1) / inputSize
            )
            guard rect.width > 0, rect.height > 0 else { continue }

            result.append(MaskedDetection(
                rect: rect,
                confidence: confidence,
                classIndex: classIndex,
                coefficients: Array(row[6..<rowLength])
            ))
        }

        return result.sorted { $0.confidence > $1.confidence }
    }
}
