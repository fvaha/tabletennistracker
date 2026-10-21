import AVFoundation
import CoreMedia
import Foundation

/// Kalibracijski parametri kamere koje iOS sam dostavlja uz svaki frame.
///
/// Ovo je bitno: bez ovoga fokalnu duljinu procjenjujemo iz kuta gledanja
/// (nesigurno na ±5%), a upravo fokalna duljina skalira dubinu i time brzinu
/// loptice. Uz dostavljene intrinsics f je točan i mjerenje je mjerljivo.
struct CameraIntrinsics: Equatable {
    /// Fokalna duljina u pikselima (x i y os).
    var fx: Double
    var fy: Double
    /// Glavna točka u pikselima.
    var cx: Double
    var cy: Double
    /// Dimenzije za koje intrinsics vrijede.
    var referenceWidth: Int
    var referenceHeight: Int

    /// Skalira intrinsics na drugu radnu rezoluciju (npr. 512² crop).
    func scaled(toWidth targetWidth: Int, height targetHeight: Int) -> CameraIntrinsics {
        guard referenceWidth > 0, referenceHeight > 0 else { return self }
        let scaleX = Double(targetWidth) / Double(referenceWidth)
        let scaleY = Double(targetHeight) / Double(referenceHeight)
        return CameraIntrinsics(
            fx: fx * scaleX,
            fy: fy * scaleY,
            cx: cx * scaleX,
            cy: cy * scaleY,
            referenceWidth: targetWidth,
            referenceHeight: targetHeight
        )
    }
}

/// Čita 3×3 matricu intrinsicsa iz priloga sample buffera.
enum CameraIntrinsicsReader {

    /// Format priloga nije službeno dokumentiran do detalja, pa podržavamo
    /// oba oblika koja se u praksi pojavljuju:
    ///   - 36 bajtova: 9 × Float32, red-po-red (tightly packed)
    ///   - 48 bajtova: simd_float3x3 s paddingom, kolona-po-kolona
    static func read(from sampleBuffer: CMSampleBuffer) -> CameraIntrinsics? {
        guard let attachment = CMGetAttachment(
            sampleBuffer,
            key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
            attachmentModeOut: nil
        ) as? Data else { return nil }

        let values: [Double]
        switch attachment.count {
        case 36:
            values = attachment.withUnsafeBytes { raw -> [Double] in
                let floats = raw.bindMemory(to: Float32.self)
                return (0..<9).map { Double(floats[$0]) }
            }
        case 48:
            values = attachment.withUnsafeBytes { raw -> [Double] in
                let floats = raw.bindMemory(to: Float32.self)
                // simd_float3x3: tri kolone po 4 floata.
                var out: [Double] = []
                for row in 0..<3 {
                    for column in 0..<3 {
                        out.append(Double(floats[column * 4 + row]))
                    }
                }
                return out
            }
        default:
            return nil
        }

        let fx = values[0]
        let fy = values[4]
        let cx = values[2]
        let cy = values[5]

        // Sanity: fokalna duljina i glavna točka moraju biti pozitivni i
        // unutar razumnog raspona za 1080p snimku.
        guard fx.isFinite, fy.isFinite, cx.isFinite, cy.isFinite,
              fx > 100, fx < 20000, fy > 100, fy < 20000,
              cx > 0, cy > 0
        else { return nil }

        var width = 1920
        var height = 1080
        if let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
            width = CVPixelBufferGetWidth(imageBuffer)
            height = CVPixelBufferGetHeight(imageBuffer)
        }

        return CameraIntrinsics(
            fx: fx,
            fy: fy,
            cx: cx,
            cy: cy,
            referenceWidth: width,
            referenceHeight: height
        )
    }
}
