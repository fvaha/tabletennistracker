import CoreVideo
import Foundation
import RallyCore

/// Drži prsten frameova na jednom mjestu koje je sigurno dijeliti.
///
/// `CameraController` je `@MainActor`, a video red (delegat) mora dohvatiti
/// prsten bez skoka na glavni red — inače bi svaki frame čekao UI. Ovaj sanduk
/// je taj most: jedna referenca, mijenja se samo pri konfiguraciji.
final class FrameStoreHolder: @unchecked Sendable {
    var store: FrameStore?
}

/// Prsten radnih frameova (YCbCr) pripremljenih za analizu loptice.
///
/// **Zašto puni YCbCr, a ne samo svjetlina:** detekcija loptice radi na razlici
/// boje prema pozadini. Prva verzija je držala samo 512² svjetlinu u sredini
/// kadra — to je dvostruko pogrešno: nema boje (bijela loptica na bijelom stolu
/// se ne razlikuje) i centrirani kvadrat odbacuje rubove kadra u kojima loptica
/// leti.
///
/// **Cijena u memoriji je namjerna i vidljiva:** 960×540 × 3 ravnine =
/// 1,55 MB po frameu, pa prsten od 1 s (240 frameova) zauzima ~370 MB. Zato je
/// prozor kratak; duži prozor traži bržu detekciju (Faza 4, Core ML), koja onda
/// ne mora čuvati frameove uopće — samo mjerenja.
///
/// **Sigurnost redova:** dira se ISKLJUČIVO s izlaznog (video) reda koji je
/// vlasnik prstena, plus preko `outputQueue` mosta iz kontrolera.
final class FrameStore: @unchecked Sendable {

    private let buffer: FrameRingBuffer
    private let workingWidth: Int
    private let workingHeight: Int
    private let frameRate: Double

    init(frameRate: Double, seconds: Double, workingWidth: Int, workingHeight: Int) {
        self.buffer = FrameRingBuffer(capacity: FrameRingBuffer.requiredCapacity(
            frameRate: frameRate,
            seconds: seconds
        ))
        self.workingWidth = workingWidth
        self.workingHeight = workingHeight
        self.frameRate = frameRate
    }

    var capacity: Int { buffer.capacity }
    var count: Int { buffer.count }
    var windowSeconds: Double { Double(buffer.capacity) / frameRate }
    var memoryFootprint: Int {
        FrameRingBuffer.memoryFootprint(width: workingWidth, height: workingHeight, capacity: buffer.capacity)
    }

    /// Ubaci frame iz kamere. Vraća svjetlinu framea (za ISO servo) ili nil
    /// ako frame nije upotrebljiv.
    @discardableResult
    func ingest(pixelBuffer: CVPixelBuffer, timestamp: Double) -> Double? {
        guard let frame = PlaneResampler.workingFrame(
            from: pixelBuffer,
            targetWidth: workingWidth,
            targetHeight: workingHeight
        ) else { return nil }
        buffer.append(frame)
        return LumaExtractor.meanLuma(frame.luma)
    }

    func snapshot() -> [YCbCrImage] { buffer.snapshot() }

    func reset() { buffer.removeAll() }
}
