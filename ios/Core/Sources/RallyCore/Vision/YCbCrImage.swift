import CoreVideo
import Foundation

/// Frame u YCbCr obliku na radnoj rezoluciji, sve tri ravnine poravnate.
///
/// Zašto YCbCr, a ne RGB: kamera već daje 420 bi-planar, pa nema pretvorbe
/// boja. I važnije — razlike koje razlikuju lopticu od podloge su **linearne
/// u kromi**:
///     Δ(R−G) = 0.344·ΔCb + 2.116·ΔCr
///     Δ(R−B) = −1.772·ΔCb + 1.402·ΔCr
/// pa se "toplo i narančasto" računa s dvije operacije, bez ijednog poziva
/// konverzije i bez gubitka na zaokruživanju.
public struct YCbCrImage: Equatable, Sendable {

    public let width: Int
    public let height: Int

    /// Luma, red-po-red, `width * height` bajtova.
    public let luma: [UInt8]

    /// Kroma Cb, poravnata s lumom (isti indeks = isti piksel).
    public let cb: [UInt8]

    /// Kroma Cr, poravnata s lumom.
    public let cr: [UInt8]

    public init(width: Int, height: Int, luma: [UInt8], cb: [UInt8], cr: [UInt8]) {
        precondition(width > 0 && height > 0, "dimenzije moraju biti pozitivne")
        let expected = width * height
        precondition(luma.count == expected && cb.count == expected && cr.count == expected,
                     "ravnine moraju imati \(expected) elemenata")
        self.width = width
        self.height = height
        self.luma = luma
        self.cb = cb
        self.cr = cr
    }

    public var pixelCount: Int { width * height }

    public func luma(x: Int, y: Int) -> UInt8? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        return luma[y * width + x]
    }

    /// Vrijednost "topline": Δ(R−G) u odnosu na zadanu pozadinu.
    public func warmth(x: Int, y: Int, background: BackgroundModel) -> Double {
        let index = y * width + x
        let dcb = Double(cb[index]) - Double(background.cb[index])
        let dcr = Double(cr[index]) - Double(background.cr[index])
        return 0.344 * dcb + 2.116 * dcr
    }

    /// Vrijednost "narančasto, ne ljubičasto": Δ(R−B).
    public func orangeContrast(x: Int, y: Int, background: BackgroundModel) -> Double {
        let index = y * width + x
        let dcb = Double(cb[index]) - Double(background.cb[index])
        let dcr = Double(cr[index]) - Double(background.cr[index])
        return -1.772 * dcb + 1.402 * dcr
    }

    /// Ukupna promjena u odnosu na pozadinu (L1 po ravninama).
    public func change(x: Int, y: Int, background: BackgroundModel) -> Double {
        let index = y * width + x
        let dl = abs(Double(luma[index]) - Double(background.luma[index]))
        let dcb = abs(Double(cb[index]) - Double(background.cb[index]))
        let dcr = abs(Double(cr[index]) - Double(background.cr[index]))
        return dl + 0.5 * (dcb + dcr)
    }
}

/// Smanjivanje ravnina slike na radnu rezoluciju.
public enum PlaneResampler {

    /// Smanji ravninu na ciljne dimenzije.
    ///
    /// Kad su ciljne dimenzije cijeli djelitelj izvornih (npr. 1920→960),
    /// koristi se box-average — čuva energiju i ne baca piksele koji pripadaju
    /// loptici. Inače nearest: interpolacija bi razmazala rub koji mjerimo.
    public static func resample(
        plane: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        stride: Int,
        targetWidth: Int,
        targetHeight: Int
    ) -> [UInt8] {
        precondition(targetWidth > 0 && targetHeight > 0)
        var output = [UInt8](repeating: 0, count: targetWidth * targetHeight)

        let integerFactor = width % targetWidth == 0 && height % targetHeight == 0
        if integerFactor {
            let factorX = width / targetWidth
            let factorY = height / targetHeight
            output.withUnsafeMutableBufferPointer { destination in
                for row in 0..<targetHeight {
                    for column in 0..<targetWidth {
                        var sum = 0
                        for dy in 0..<factorY {
                            let sourceRow = (row * factorY + dy) * stride
                            for dx in 0..<factorX {
                                sum += Int(plane[sourceRow + column * factorX + dx])
                            }
                        }
                        let count = factorX * factorY
                        destination[row * targetWidth + column] = UInt8((sum + count / 2) / count)
                    }
                }
            }
        } else {
            output.withUnsafeMutableBufferPointer { destination in
                for row in 0..<targetHeight {
                    let sourceY = min(height - 1, row * height / targetHeight)
                    let sourceRow = sourceY * stride
                    for column in 0..<targetWidth {
                        let sourceX = min(width - 1, column * width / targetWidth)
                        destination[row * targetWidth + column] = plane[sourceRow + sourceX]
                    }
                }
            }
        }
        return output
    }

    /// Smanji **interleaved** ravninu s dvije komponente (CbCr parovi).
    ///
    /// Kroma dolazi kao parovi CbCr: svaki "piksel" ravnine je 2 bajta. Zato
    /// se ne smije čitati kao jednokanalna ravnina — to pomakne parove i
    /// kroma završi na krivom mjestu (ili izvan polja).
    public static func resampleInterleavedPair(
        plane: UnsafePointer<UInt8>,
        pairWidth: Int,
        height: Int,
        stride: Int,
        targetWidth: Int,
        targetHeight: Int
    ) -> [UInt8] {
        precondition(targetWidth > 0 && targetHeight > 0)
        var output = [UInt8](repeating: 0, count: targetWidth * targetHeight * 2)

        let integerFactor = pairWidth % targetWidth == 0 && height % targetHeight == 0
        if integerFactor {
            let factorX = pairWidth / targetWidth
            let factorY = height / targetHeight
            let count = factorX * factorY
            for row in 0..<targetHeight {
                for column in 0..<targetWidth {
                    var sumCb = 0
                    var sumCr = 0
                    for dy in 0..<factorY {
                        let sourceRow = (row * factorY + dy) * stride
                        for dx in 0..<factorX {
                            let base = sourceRow + (column * factorX + dx) * 2
                            sumCb += Int(plane[base])
                            sumCr += Int(plane[base + 1])
                        }
                    }
                    let target = (row * targetWidth + column) * 2
                    output[target] = UInt8((sumCb + count / 2) / count)
                    output[target + 1] = UInt8((sumCr + count / 2) / count)
                }
            }
        } else {
            for row in 0..<targetHeight {
                let sourceY = min(height - 1, row * height / targetHeight)
                let sourceRow = sourceY * stride
                for column in 0..<targetWidth {
                    let sourceX = min(pairWidth - 1, column * pairWidth / targetWidth)
                    let base = sourceRow + sourceX * 2
                    let target = (row * targetWidth + column) * 2
                    output[target] = plane[base]
                    output[target + 1] = plane[base + 1]
                }
            }
        }
        return output
    }

    /// Izvuci radni YCbCr frame iz bi-planarnog 420 pixel buffera kamere.
    ///
    /// Trik s rezolucijom: kroma je u izvoru već na pola rezolucije (960×540
    /// parova za 1080p), pa kad radimo na pola rezolucije kroma **nije potrebna
    /// nikakva pretvorba** — indeks radnog piksela je ujedno indeks kroma
    /// para koji ga pokriva.
    public static func workingFrame(
        from pixelBuffer: CVPixelBuffer,
        targetWidth: Int,
        targetHeight: Int
    ) -> YCbCrImage? {
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard CVPixelBufferGetPlaneCount(pixelBuffer) >= 2,
              let lumaBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1)
        else { return nil }

        let lumaWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let lumaHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let lumaStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)

        let chromaPairWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        let chromaStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)

        let luma = resample(
            plane: lumaBase.assumingMemoryBound(to: UInt8.self),
            width: lumaWidth,
            height: lumaHeight,
            stride: lumaStride,
            targetWidth: targetWidth,
            targetHeight: targetHeight
        )
        let interleaved = resampleInterleavedPair(
            plane: chromaBase.assumingMemoryBound(to: UInt8.self),
            pairWidth: chromaPairWidth,
            height: chromaHeight,
            stride: chromaStride,
            targetWidth: targetWidth,
            targetHeight: targetHeight
        )

        guard interleaved.count == targetWidth * targetHeight * 2 else { return nil }

        var cb = [UInt8](repeating: 0, count: targetWidth * targetHeight)
        var cr = [UInt8](repeating: 0, count: targetWidth * targetHeight)
        for index in 0..<(targetWidth * targetHeight) {
            cb[index] = interleaved[index * 2]
            cr[index] = interleaved[index * 2 + 1]
        }

        return YCbCrImage(width: targetWidth, height: targetHeight, luma: luma, cb: cb, cr: cr)
    }
}
