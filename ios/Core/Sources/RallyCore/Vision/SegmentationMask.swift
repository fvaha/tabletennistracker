import CoreGraphics
import Foundation

/// Detekcija modela koji uz kutiju vraća i **masku**.
///
/// Razlika prema `YOLODetection` je zadnjih 32 broja: to nije metapodatak nego
/// linearna kombinacija prototipnih plana iz koje nastaje obris (vidi
/// `MaskAssembly`). Bez njih kutija ostaje pravokutnik — a ploha stola je u
/// perspektivi četverokut, pa se iz same kutije ne može izrezati.
public struct MaskedDetection: Equatable, Sendable {

    /// Normalizirani pravokutnik (0–1), ishodište gore-lijevo.
    public var rect: CGRect
    public var confidence: Double
    public var classIndex: Int

    /// Jedan koeficijent po prototipnom planu.
    public var coefficients: [Double]

    public init(rect: CGRect, confidence: Double, classIndex: Int, coefficients: [Double]) {
        self.rect = rect
        self.confidence = confidence
        self.classIndex = classIndex
        self.coefficients = coefficients
    }
}

/// Prototipni planovi modela segmentacije.
///
/// Izmjereno: 32 plana od **160×160, neovisno o `imgsz`**. Prototipi se ne
/// skaliraju s ulazom, pa se kutija detekcije skalira na rezoluciju prototipa —
/// ne obratno.
public struct MaskPrototypes: Equatable, Sendable {

    public var width: Int
    public var height: Int

    /// Planovi jedan za drugim (kanal-major); unutar plana redak-po-redak (y pa x).
    public var planes: [Float]

    public init(width: Int, height: Int, planes: [Float]) {
        self.width = width
        self.height = height
        self.planes = planes
    }

    /// Koliko kanala stane u `planes` — toliko koeficijenata detekcija mora imati.
    public var planeCount: Int {
        guard width > 0, height > 0 else { return 0 }
        return planes.count / (width * height)
    }
}

/// Sastavljanje binarne maske iz koeficijenata i prototipova.
///
/// Model ne vraća masku izravno: vraća koeficijente koji **linearno kombiniraju**
/// prototipne planove, pa se tek zbroj (`logit`) preslika sigmoidom u
/// vjerojatnost. Prag 0,5 je granica odluke.
///
/// Masku treba rezati na kutiju detekcije: prototipi su globalni, pa linearna
/// kombinacija "procuri" i izvan objekta — bez rezanja bi se uz plohu stola
/// obojala i podloga oko nje.
public enum MaskAssembly {

    /// Binarna maska za jednu detekciju.
    ///
    /// - Parameters:
    ///   - coefficients: koeficijenti detekcije, jedan po kanalu.
    ///   - protos: prototipni planovi.
    ///   - rect: kutija detekcije **normalizirana** na ulaz (0–1).
    ///   - threshold: prag na vjerojatnosti; zadan 0,5.
    /// - Returns: `width * height` vrijednosti, redak-po-redak; prazno kad se
    ///   duljine ne slažu ili su dimenzije neispravne.
    public static func binaryMask(
        coefficients: [Double],
        protos: MaskPrototypes,
        rect: CGRect,
        threshold: Double = 0.5
    ) -> [Bool] {
        let width = protos.width
        let height = protos.height
        guard width > 0, height > 0, !coefficients.isEmpty else { return [] }

        // Kanal je cijeli plan — duljina mora pasti na piksel točno, inače bi se
        // zadnji plan čitao izvan svojih granica.
        guard protos.planes.count == coefficients.count * width * height else { return [] }

        var mask = [Bool](repeating: false, count: width * height)

        // Kutija skalirana na prostor prototipa. Vrijednosti se prvo svode na
        // 0–1 jer `Int` na beskonačnom/ogromnom `Double` ruši proces.
        let columns = boxRange(rect.minX, rect.maxX, count: width)
        let rows = boxRange(rect.minY, rect.maxY, count: height)
        guard let columns, let rows else { return mask }

        let planeStride = width * height
        for y in rows {
            for x in columns {
                let pixel = y * width + x
                var logit = 0.0
                for channel in coefficients.indices {
                    // Koeficijent je `Double`, plan je `Float` — zbraja se u
                    // `Double` da 32 člana ne izgube preciznost.
                    logit += coefficients[channel] * Double(protos.planes[channel * planeStride + pixel])
                }
                mask[pixel] = sigmoid(logit) > threshold
            }
        }
        return mask
    }

    /// Logiti (`koef·prototipi`) za jednu detekciju — ulaz u `MaskQuad`.
    ///
    /// Isto kao `binaryMask`, ali **prije** sigmoide: prag se tako može
    /// primijeniti tek nakon bilinearnog uvećanja (`MaskUpsample`), a samo tako
    /// kut plohe sjedne na djelić piksela. Pragirati pa uvećavati ne pomaže —
    /// stepenica ruba se time samo rastegne.
    ///
    /// Izvan kutije stoji vrlo negativan logit, a ne nula: prototipi su
    /// globalni, pa bi linearna kombinacija i izvan objekta mogla prijeći prag i
    /// uz plohu stola obojati podlogu (vidi `binaryMask`).
    ///
    /// - Parameters:
    ///   - coefficients: koeficijenti detekcije, jedan po kanalu.
    ///   - protos: prototipni planovi.
    ///   - rect: kutija detekcije **normalizirana** na ulaz (0–1).
    ///   - outside: logit izvan kutije; zadan -20 (duboko pod pragom).
    /// - Returns: `width * height` logita, redak-po-redak; prazno kad se duljine
    ///   ne slažu ili su dimenzije neispravne.
    public static func logits(
        coefficients: [Double],
        protos: MaskPrototypes,
        rect: CGRect,
        outside: Float = -20
    ) -> [Float] {
        let width = protos.width
        let height = protos.height
        guard width > 0, height > 0, !coefficients.isEmpty else { return [] }

        // Kanal je cijeli plan — duljina mora pasti na piksel točno, inače bi se
        // zadnji plan čitao izvan svojih granica.
        guard protos.planes.count == coefficients.count * width * height else { return [] }

        var values = [Float](repeating: outside, count: width * height)

        // Kutija skalirana na prostor prototipa; vrijednosti se prvo svode na
        // 0–1 jer `Int` na beskonačnom/ogromnom `Double` ruši proces.
        let columns = boxRange(rect.minX, rect.maxX, count: width)
        let rows = boxRange(rect.minY, rect.maxY, count: height)
        guard let columns, let rows else { return values }

        let planeStride = width * height
        for y in rows {
            for x in columns {
                let pixel = y * width + x
                var logit = 0.0
                for channel in coefficients.indices {
                    // Koeficijent je `Double`, plan je `Float` — zbraja se u
                    // `Double` da 32 člana ne izgube preciznost.
                    logit += coefficients[channel] * Double(protos.planes[channel * planeStride + pixel])
                }
                // U `Float` se pretvara tek gotov zbroj: maska se dalje uvećava
                // i pragira, pa je točnost zbroja ono što se čuva.
                values[pixel] = Float(logit)
            }
        }
        return values
    }

    /// Raspon indeksa koje kutija pokriva u jednoj osi; `nil` kad je prazna.
    private static func boxRange(_ low: Double, _ high: Double, count: Int) -> Range<Int>? {
        let clampedLow = min(max(low, 0), 1)
        let clampedHigh = min(max(high, 0), 1)
        let start = Int(clampedLow * Double(count))
        let end = Int((clampedHigh * Double(count)).rounded(.down))
        let lower = max(0, min(start, count))
        let upper = max(0, min(end, count))
        guard upper > lower else { return nil }
        return lower..<upper
    }

    private static func sigmoid(_ value: Double) -> Double {
        1 / (1 + exp(-value))
    }
}
