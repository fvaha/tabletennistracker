import Foundation

/// Skok loptice na plohu stola.
///
/// Ovo je najvažniji događaj u cijelom sustavu: iz njega se izvodi i brzina i
/// "kome je poen". Zato se ne detektira iz piksela, nego fizikalno:
/// fitira se balistička putanja luka i traži presjek s ravninom ploče
/// (z = 0). Time trenutak skoka ima pod-frame preciznost (≈1 ms), a ne
/// rezoluciju framea (4,2 ms na 240 fps).
public enum BounceDetector {

    /// Detektiraj skok(ove) unutar jednog luka.
    ///
    /// - Parameter extendBeyondArc: dopušteno prekoračenje prozora u sekundama.
    ///   Skok je često točno na granici segmenta, pa strogo rezanje gubi događaj.
    public static func detect(
        arc: RallyArc,
        camera: PinholeCamera,
        frameRate: Double,
        confidence: Double = 0.9,
        extendBeyondArc: Double = 0.03
    ) -> [RallyEvent] {
        let samples = SpeedEstimator.worldSamples(observations: arc.observations, camera: camera, frameRate: frameRate)
        guard samples.count >= 5,
              let ballistic = try? BallisticFitter.fit(samples: samples)
        else { return [] }

        var events = [RallyEvent]()

        // Silazni presjek s plohom — to je skok.
        if let crossingTime = BallisticFitter.crossingTime(
            arc: ballistic,
            planeZ: 0,
            descending: true,
            tolerance: extendBeyondArc
        ) {
            let position = ballistic.position(at: crossingTime)
            let side = TableSide.of(position)
            let onTable = TableModel.containsOnSurface(x: position.x, y: position.y)
            let frameIndex = Int((crossingTime * frameRate).rounded())

            events.append(RallyEvent(
                kind: .bounce(side: side, onTable: onTable, position: position),
                time: crossingTime,
                frameIndex: frameIndex,
                confidence: confidence * fitQuality(ballistic)
            ))
        }

        // Uzlazni presjek s plohom: loptica koja je krenula iznad plohe i
        // diže se ne može imati skok u prošlosti — ali loptica serviranja
        // iz ruke može krenuti ispod razine hvatanja. Uzimamo samo ako je
        // unutar samog luka i ako je ispod plohe na početku.
        if let first = samples.first, first.position.z < -0.02,
           let crossingTime = BallisticFitter.crossingTime(
               arc: ballistic,
               planeZ: 0,
               within: ballistic.tRange,
               descending: false
           ) {
            let position = ballistic.position(at: crossingTime)
            events.append(RallyEvent(
                kind: .bounce(side: TableSide.of(position), onTable: TableModel.containsOnSurface(x: position.x, y: position.y), position: position),
                time: crossingTime,
                frameIndex: Int((crossingTime * frameRate).rounded()),
                confidence: confidence * fitQuality(ballistic) * 0.8
            ))
        }

        return events.sorted { $0.time < $1.time }
    }

    /// Skokovi iz svih lukova, kronološki.
    public static func detectAll(
        arcs: [RallyArc],
        camera: PinholeCamera,
        frameRate: Double
    ) -> [RallyEvent] {
        arcs.flatMap { detect(arc: $0, camera: camera, frameRate: frameRate) }
            .sorted { $0.time < $1.time }
    }

    /// Kvaliteta fita pretvorena u faktor pouzdanosti događaja.
    private static func fitQuality(_ arc: BallisticArc) -> Double {
        // 1 cm reziduala je izvrstan fit na ovim udaljenostima; 10 cm je loš.
        if arc.rms <= 0.01 { return 1 }
        if arc.rms >= 0.10 { return 0.4 }
        return 1 - 0.6 * (arc.rms - 0.01) / 0.09
    }
}
