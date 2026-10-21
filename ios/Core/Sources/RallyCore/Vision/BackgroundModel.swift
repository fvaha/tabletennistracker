import Foundation

/// Model pozadine: medijan svake ravnine kroz uzorkovane frameove.
///
/// Zašto medijan, a ne prosjek: u kadru su i igrači koji se miču. Prosjek bi
/// ih "razmazao" u pozadinu i loptica uz njih ne bi bila vidljiva. Medijan po
/// pikselu daje čistu statičnu scenu (stol, pod, zid) bez igrača.
public struct BackgroundModel: Equatable, Sendable {

    public let width: Int
    public let height: Int
    public let luma: [UInt8]
    public let cb: [UInt8]
    public let cr: [UInt8]

    /// Broj frameova iz kojih je model izgrađen.
    public let sampleCount: Int

    public init(width: Int, height: Int, luma: [UInt8], cb: [UInt8], cr: [UInt8], sampleCount: Int) {
        precondition(luma.count == width * height)
        self.width = width
        self.height = height
        self.luma = luma
        self.cb = cb
        self.cr = cr
        self.sampleCount = sampleCount
    }

    /// Izgradi model iz uzorka frameova jednoliko raspoređenih po snimci.
    ///
    /// - Parameter sampleLimit: koliko frameova najviše uzeti. Medijan je
    ///   stabilan već s ~40 uzoraka, a trošak raste linearno.
    public static func build(from frames: [YCbCrImage], sampleLimit: Int = 41) -> BackgroundModel? {
        guard let first = frames.first else { return nil }
        let width = first.width
        let height = first.height
        guard frames.allSatisfy({ $0.width == width && $0.height == height }) else { return nil }

        let count = min(sampleLimit, frames.count)
        guard count >= 3 else { return nil }

        // Jednoliko raspoređeni indeksi (isti duh kao np.linspace u referenci).
        var indices = [Int]()
        indices.reserveCapacity(count)
        if count == 1 {
            indices = [0]
        } else {
            for step in 0..<count {
                let raw = Double(step) * Double(frames.count - 1) / Double(count - 1)
                indices.append(min(frames.count - 1, Int(raw.rounded())))
            }
        }

        let pixelCount = width * height
        var luma = [UInt8](repeating: 0, count: pixelCount)
        var cb = [UInt8](repeating: 0, count: pixelCount)
        var cr = [UInt8](repeating: 0, count: pixelCount)

        var scratch = [UInt8](repeating: 0, count: indices.count)

        func medianPlane(_ keyPath: KeyPath<YCbCrImage, [UInt8]>, into output: inout [UInt8]) {
            for index in 0..<pixelCount {
                for (slot, frameIndex) in indices.enumerated() {
                    scratch[slot] = frames[frameIndex][keyPath: keyPath][index]
                }
                scratch.sort()
                output[index] = scratch[scratch.count / 2]
            }
        }

        // Luma ima najveći utjecaj na masku, pa nju prvu.
        medianPlane(\YCbCrImage.luma, into: &luma)
        medianPlane(\YCbCrImage.cb, into: &cb)
        medianPlane(\YCbCrImage.cr, into: &cr)

        return BackgroundModel(width: width, height: height, luma: luma, cb: cb, cr: cr, sampleCount: indices.count)
    }
}
