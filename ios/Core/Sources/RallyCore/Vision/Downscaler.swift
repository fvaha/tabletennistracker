import Foundation

/// Smanjivanje radnog YCbCr framea za živo praćenje.
///
/// Detekcija loptice na 960×540 košta ~14 ms/frame — previše za 240 fps
/// (budžet 4,2 ms). Smanjeno 4× (240×135) ima 16× manje piksela, pa detekcija
/// pada ispod 1 ms i stane u budžet. Loptica od 4 cm na 240×135 i dalje je
/// 3–4 piksela — dovoljno za centroid.
extension YCbCrImage {

    /// Smanji frame cijelim faktorom (box-average, čuva energiju loptice).
    /// Vraća nil ako dimenzije nisu djeljive faktorom.
    public func downscaled(by factor: Int) -> YCbCrImage? {
        guard factor >= 1 else { return nil }
        guard width % factor == 0, height % factor == 0 else { return nil }

        let targetWidth = width / factor
        let targetHeight = height / factor
        let pixelCount = targetWidth * targetHeight
        var luma = [UInt8](repeating: 0, count: pixelCount)
        var cb = [UInt8](repeating: 0, count: pixelCount)
        var cr = [UInt8](repeating: 0, count: pixelCount)
        let block = factor * factor
        let half = block / 2

        for row in 0..<targetHeight {
            for column in 0..<targetWidth {
                var sumL = 0
                var sumCb = 0
                var sumCr = 0
                for dy in 0..<factor {
                    let sourceRow = (row * factor + dy) * width
                    for dx in 0..<factor {
                        let source = sourceRow + column * factor + dx
                        sumL += Int(self.luma[source])
                        sumCb += Int(self.cb[source])
                        sumCr += Int(self.cr[source])
                    }
                }
                let target = row * targetWidth + column
                luma[target] = UInt8((sumL + half) / block)
                cb[target] = UInt8((sumCb + half) / block)
                cr[target] = UInt8((sumCr + half) / block)
            }
        }

        return YCbCrImage(width: targetWidth, height: targetHeight, luma: luma, cb: cb, cr: cr)
    }
}
