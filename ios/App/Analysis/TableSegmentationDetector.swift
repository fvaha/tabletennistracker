import CoreML
import CoreVideo
import Foundation
import RallyCore
import Vision

/// Stol kao **četverokut po ivicama ploče** — iz segmentacijskog modela.
///
/// Zašto ne okvir: detekcija vraća **osno poravnat pravokutnik**, a sto je u
/// kadru u perspektivi — okvir zato presijeca ploču (vidi se na svakom kadru
/// snimljenom pod kutom). Segmentacijski model vraća masku po pikselima, iz
/// koje se uklope četiri pravca; njihova sjecišta su **četiri kuta ploče**.
/// Sto nikad ne dobiva više od četiri točke.
///
/// Model vraća **dva** tenzora, pa se prepoznaju po broju dimenzija, a ne po
/// imenu: Core ML imena mijenja (`var_1554`), pa bi se oslanjanje na njih
/// pokvarilo pri svakom ponovnom izvozu.
final class TableSegmentationDetector: @unchecked Sendable {

    /// Oblik stola u jednom kadru.
    struct Shape: Equatable, Sendable {
        /// Normalizirane točke obrisa (0–1). Poligon je **zatvoren** (zadnja
        /// točka spaja se s prvom pri crtanju).
        var polygon: [CGPoint]
        /// Pouzdanost detekcije iz koje je obris izračunat.
        var confidence: Double
    }

    /// Najmanja pouzdanost stola.
    ///
    /// Niža od praga za osobe: sto je velik i statičan pa mu je pouzdanost
    /// niža (izmjereno na snimci 0,29–0,93, medijan 0,48).
    static let minConfidence: Double = 0.25

    /// Stranica ulaza modela — dataset je pripremljen rastezanjem na 640×640.
    static let inputSize: Double = 640

    private let lock = NSLock()
    private let request: VNCoreMLRequest?
    private var busy = false

    init?(resource: String = "ttseg") {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "mlmodelc") else {
            return nil
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        guard let coreModel = try? MLModel(contentsOf: url, configuration: configuration),
              let visionModel = try? VNCoreMLModel(for: coreModel) else {
            return nil
        }
        let request = VNCoreMLRequest(model: visionModel)
        // Rastezanje, jer je dataset tako pripremljen (Roboflow „Stretch to
        // 640×640"). Ulaz mora izgledati kao ono na čemu je model učio.
        request.imageCropAndScaleOption = .scaleFill
        self.request = request
    }

    var isAvailable: Bool { request != nil }

    /// Zauzmi model. Vraća `false` ako je prethodni poziv još u letu — tada se
    /// kadar preskoči umjesto da se čeka.
    private func beginWork() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard request != nil, !busy else { return false }
        busy = true
        return true
    }

    private func endWork() {
        lock.lock()
        busy = false
        lock.unlock()
    }

    /// Obris stola u zadanom kadru; `nil` ako stola nema ili model nije učitan.
    func detect(
        pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation = .up
    ) -> Shape? {
        guard let request, beginWork() else { return nil }
        defer { endWork() }

        let handler = VNImageRequestHandler(
            cvPixelBuffer: pixelBuffer,
            orientation: orientation,
            options: [:]
        )
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        guard let observations = request.results as? [VNCoreMLFeatureValueObservation] else {
            return nil
        }

        var rows: [[Double]] = []
        var protos: MaskPrototypes?
        for observation in observations {
            guard let array = observation.featureValue.multiArrayValue else { continue }
            if array.shape.count == 4 {
                protos = Self.prototypes(from: array)
            } else {
                rows = YOLOMultiArray.rows(from: array)
            }
        }
        guard let protos else { return nil }

        // Model ima jednu klasu (sto), pa nema što filtrirati po klasi.
        let detections = SegmentationDecoder.decode(
            rows: rows,
            inputSize: Self.inputSize,
            minConfidence: Self.minConfidence
        )
        guard let best = detections.first else { return nil }

        // **Četiri kuta, ne obris.** Ploha stola je u svijetu pravokutnik, a u
        // kadru četverokut — zato se iz maske uklapaju četiri pravca i uzimaju
        // njihova sjecišta. Obris po redovima davao je 7–12 točaka koje su
        // slijedile rubove piksela, pa je linija šetala po ploči.
        //
        // Logiti (ne binarna maska) jer `MaskQuad.fit` sam radi **bilinearno
        // uvećanje prije pragiranja** — bez toga je kut točan samo na ±1
        // piksel maske od 160×160 (ploha zauzima ~50×25).
        let logits = MaskAssembly.logits(
            coefficients: best.coefficients,
            protos: protos,
            rect: best.rect
        )
        let corners = MaskQuad.fit(
            values: logits,
            width: protos.width,
            height: protos.height
        )
        // Nije četverokut — radije ništa nego besmislen crtež.
        guard corners.count == 4 else { return nil }

        return Shape(polygon: corners, confidence: best.confidence)
    }

    /// Prototipi maski iz Core ML izlaza `[1, 32, 160, 160]`.
    ///
    /// Čita se kroz **sirovi pokazivač**: maska je 32×160×160 = 819 200 brojeva
    /// po kadru, pa bi pretvorba po indeksima (svaki indeks ide kroz `MLMultiArray`
    /// pretplatnika) pojela vrijeme na glavnoj niti.
    private static func prototypes(from array: MLMultiArray) -> MaskPrototypes? {
        guard array.dataType == .float32, array.count > 0 else { return nil }
        let shape = array.shape.map(\.intValue)
        let height = shape[shape.count - 2]
        let width = shape[shape.count - 1]
        guard width > 0, height > 0 else { return nil }

        let pointer = array.dataPointer.bindMemory(to: Float.self, capacity: array.count)
        let planes = Array(UnsafeBufferPointer(start: pointer, count: array.count))
        return MaskPrototypes(width: width, height: height, planes: planes)
    }
}
