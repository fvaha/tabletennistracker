import Foundation

/// Bilinearno povećanje maske — **prije** pragiranja.
///
/// Zašto prije pragiranja, a ne poslije: prag na 160×160 logitima daje rub
/// točan samo na cijeli piksel prototipa. Ploha stola široka ~50 px tako dobije
/// kut pogrešan za ~1 px (~2 % širine), a nakon uvećanja 4× **interpolirani**
/// logiti prijeđu prag između piksela — kut sjedne na četvrtinu piksela.
/// Pragirati pa uvećati ne pomaže: stepenica se time samo rastegne.
public enum MaskUpsample {

    /// Zadani faktor uvećanja; 160 → 640, kao u referentnoj implementaciji.
    public static let defaultFactor = 4

    /// Uvećaj `values` (redak-po-redak, y pa x) bilinearno za cijeli faktor.
    ///
    /// Izlazni piksel `i` čita izvor na `i / factor`, pa se vrijednosti na
    /// višekratnicima faktora poklapaju s ulazom — poravnanje je "rub na rub",
    /// bez izmišljanja vrijednosti izvan slike (koordinata se **clampa** na
    /// zadnji piksel).
    ///
    /// - Parameters:
    ///   - values: vrijednosti redak-po-redak.
    ///   - width: širina ulaza.
    ///   - height: visina ulaza.
    ///   - factor: cijeli faktor uvećanja; ≤ 1 vraća ulaz nepromijenjen.
    /// - Returns: uvećane vrijednosti i nove dimenzije; prazno kad ulaz ne
    ///   odgovara dimenzijama.
    public static func bilinear(
        values: [Float], width: Int, height: Int, factor: Int
    ) -> (values: [Float], width: Int, height: Int) {
        guard width > 0, height > 0, values.count == width * height else {
            return (values: [], width: 0, height: 0)
        }
        guard factor > 1 else { return (values: values, width: width, height: height) }

        let outputWidth = width * factor
        let outputHeight = height * factor
        var output = [Float](repeating: 0, count: outputWidth * outputHeight)

        for y in 0..<outputHeight {
            let sourceY = min(Double(y) / Double(factor), Double(height - 1))
            let y0 = Int(sourceY)
            let y1 = min(y0 + 1, height - 1)
            let weightY = Float(sourceY - Double(y0))
            let topRow = y0 * width
            let bottomRow = y1 * width

            for x in 0..<outputWidth {
                let sourceX = min(Double(x) / Double(factor), Double(width - 1))
                let x0 = Int(sourceX)
                let x1 = min(x0 + 1, width - 1)
                let weightX = Float(sourceX - Double(x0))

                let top = values[topRow + x0]
                    + weightX * (values[topRow + x1] - values[topRow + x0])
                let bottom = values[bottomRow + x0]
                    + weightX * (values[bottomRow + x1] - values[bottomRow + x0])
                output[y * outputWidth + x] = top + weightY * (bottom - top)
            }
        }

        return (values: output, width: outputWidth, height: outputHeight)
    }
}
