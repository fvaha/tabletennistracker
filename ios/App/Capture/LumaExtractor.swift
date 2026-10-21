import CoreVideo
import Foundation
import RallyCore

/// Pretvara frame kamere u malu luma sliku na kojoj radimo detekciju.
///
/// Uzimamo samo Y ravninu bi-planarnog 420 formata: to je već grayscale,
/// pa nema konverzije boja i nema alokacije po frameu osim izlaznog polja.
enum LumaExtractor {

    /// Izvuče centrirani kvadrat iz Y ravnine i smanji ga na `side × side`
    /// (nearest-neighbour: čuva oštrinu ruba loptice, bez interpolacije
    /// koja bi razmazala upravo ono što mjerimo).
    static func extract(from pixelBuffer: CVPixelBuffer, side: Int) -> [UInt8]? {
        guard side > 0 else { return nil }
        guard CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard width > 0, height > 0, bytesPerRow > 0 else { return nil }

        let cropSide = min(width, height)
        let originX = (width - cropSide) / 2
        let originY = (height - cropSide) / 2

        let source = base.assumingMemoryBound(to: UInt8.self)
        var out = [UInt8](repeating: 0, count: side * side)

        out.withUnsafeMutableBufferPointer { dst in
            for row in 0..<side {
                let sourceY = originY + (row * cropSide) / side
                let sourceRowStart = sourceY * bytesPerRow
                let destinationRowStart = row * side
                for column in 0..<side {
                    let sourceX = originX + (column * cropSide) / side
                    dst[destinationRowStart + column] = source[sourceRowStart + sourceX]
                }
            }
        }

        return out
    }


    /// Srednja svjetlina — ulaz za ISO servo.
    static func meanLuma(_ pixels: [UInt8]) -> Double {
        guard !pixels.isEmpty else { return 0 }
        var sum = 0
        for value in pixels { sum += Int(value) }
        return Double(sum) / Double(pixels.count)
    }

    /// Medijan svjetline — otporniji na reflektore u kadru od srednje vrijednosti.
    static func medianLuma(_ pixels: [UInt8]) -> Double {
        guard !pixels.isEmpty else { return 0 }
        var histogram = [Int](repeating: 0, count: 256)
        for value in pixels { histogram[Int(value)] += 1 }
        let half = pixels.count / 2
        var running = 0
        for value in 0..<256 {
            running += histogram[value]
            if running >= half { return Double(value) }
        }
        return 255
    }
}
