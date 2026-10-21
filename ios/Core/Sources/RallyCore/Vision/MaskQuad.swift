import CoreGraphics
import Foundation

/// Točno četiri kuta plohe stola iz maske — uklapanjem četiriju pravaca.
///
/// Zašto ne obris (`MaskOutline.polygon`): obris prati stepenice ruba i vrati
/// 7–12 točaka, iz kojih se ne vidi gdje je kut. Ploha stola je u svijetu
/// pravokutnik, a u kadru četverokut — zato se rubu uklope **četiri pravca**
/// (po jedan na stranicu) i vrate njihova sjecišta. Kut tako ne visi o
/// stepenici piksela, a četiri točke su ujedno i najmanje što homografija traži.
///
/// Postupak (prenesen iz referentne Python verzije, provjerene na stvarnim
/// kadrovima): uvećaj logite → pragiraj → rubni pikseli → ljuska → četiri
/// zametka kutova → 15 iteracija uklapanja pravaca uz odbacivanje odlutalih →
/// sjecišta susjednih pravaca, poredana ciklički oko središta.
///
/// Ako bilo koji korak ne uspije (prazna maska, premalo točaka, degenerirana
/// ljuska, paralelni pravci), vraća se **prazno** — nikad se ne izmišlja
/// četverokut.
public enum MaskQuad {

    /// Faktor uvećanja logita prije pragiranja (vidi `MaskUpsample`).
    public static let upsampleFactor = MaskUpsample.defaultFactor

    /// Broj iteracija uklapanja pravaca.
    ///
    /// Izmjereno: skupine se prestanu mijenjati nakon ~8 iteracija; 15 je
    /// jeftino (točke ljuske su stotine, ne tisuće) i ostavlja rezervu.
    public static let iterations = 15

    /// Koliko medijana udaljenosti smije imati odlutala točka.
    ///
    /// Bez toga bi jedan piksel iz susjedne stranice povukao pravac; s faktorom
    /// manjim od 2 bi se odbacilo i samo zaobljenje kuta.
    public static let outlierFactor = 2.5

    /// Najmanja stranica maske koja se još uklapa.
    ///
    /// Ispod 8 piksela maska nema unutrašnjost — svi su pikseli rubni, pa je
    /// "ljuska" cijela maska i svaki pravac prolazi kroz sve kutove. Uklapanje
    /// bi vratilo smeće umjesto praznog rezultata.
    public static let minimumSide = 8

    /// Uklopi četverokut i vrati **točno četiri normalizirana kuta** (0–1).
    ///
    /// Koordinate su podijeljene širinom i visinom maske — ista konvencija kao
    /// `MaskOutline.polygon`, pa se kutovi crtaju u istom sloju kao kutije
    /// detekcija i putanja loptice. Kutovi su poredani **ciklički** oko svog
    /// središta (prvi susjed je sljedeći rub, ne dijagonala), pa se četverokut
    /// može crtati i kao putanja bez provjere poretka.
    ///
    /// `values` su **logiti** (npr. iz `MaskAssembly.logits`), a `threshold` je
    /// prag na **vjerojatnosti** — isto kao `MaskAssembly.binaryMask`: logit 0
    /// znači vjerojatnost 0,5 i strogi prag ga ne propušta. Zato se logiti prvo
    /// bilinearno uvećaju pa tek onda pragiraju.
    ///
    /// - Parameters:
    ///   - values: logiti `width * height`, redak-po-redak (y pa x).
    ///   - width: širina maske.
    ///   - height: visina maske.
    ///   - threshold: prag na vjerojatnosti; zadan 0,5.
    /// - Returns: četiri normalizirana kuta ili **prazan niz** kad uklapanje
    ///   nije moguće.
    public static func fit(
        values: [Float], width: Int, height: Int, threshold: Double = 0.5
    ) -> [CGPoint] {
        guard width >= minimumSide, height >= minimumSide,
              values.count == width * height else { return [] }

        let upsampled = MaskUpsample.bilinear(
            values: values, width: width, height: height, factor: upsampleFactor
        )
        guard upsampled.width > 0, upsampled.height > 0,
              upsampled.values.count == upsampled.width * upsampled.height else { return [] }

        let mask = upsampled.values.map { sigmoid(Double($0)) > threshold }
        guard mask.contains(true) else { return [] }

        let boundary = boundaryPoints(
            mask: mask, width: upsampled.width, height: upsampled.height
        )
        guard let corners = fitQuad(boundary) else { return [] }

        // Uvećane koordinate natrag u 0–1: faktor se skrati, pa su kutovi u
        // prostoru ulazne maske (prototipa), a ne uvećane slike.
        let scaleX = Double(upsampled.width)
        let scaleY = Double(upsampled.height)
        return corners.map { CGPoint(x: $0.x / scaleX, y: $0.y / scaleY) }
    }

    // MARK: - Rub i ljuska

    /// Rubni piksel: uključen, a barem jedan 4-susjed isključen.
    ///
    /// Rubovi slike se čitaju kao isključeni (padding) — inače maska koja
    /// dodiruje rub ne bi imala rubnih piksela.
    private static func boundaryPoints(mask: [Bool], width: Int, height: Int) -> [CGPoint] {
        var points = [CGPoint]()

        for y in 0..<height {
            for x in 0..<width {
                let pixel = y * width + x
                guard mask[pixel] else { continue }

                let left = x > 0 && mask[pixel - 1]
                let right = x < width - 1 && mask[pixel + 1]
                let up = y > 0 && mask[pixel - width]
                let down = y < height - 1 && mask[pixel + width]
                guard !(left && right && up && down) else { continue }

                points.append(CGPoint(x: Double(x), y: Double(y)))
            }
        }

        return points
    }

    /// Ljuska (monotone chain) — **s kolinearnim točkama**.
    ///
    /// Stroga ljuska bi na osno poravnatom rubu ostavila samo dva kuta, pa se
    /// pravac te stranice ne bi imao iz čega uklopiti (skupina od jedne točke
    /// se odbacuje). Zato se kolinearne točke zadržavaju: ravni rub maske je
    /// niz piksela u pravcu, i upravo taj niz je uzorak za pravac.
    ///
    /// Vraća se ciklički, bez ponavljanja prve točke.
    private static func convexHull(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 3 else { return points }

        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }

        var lower = [CGPoint]()
        for point in sorted {
            while lower.count >= 2,
                  cross(lower[lower.count - 2], lower[lower.count - 1], point) < 0 {
                lower.removeLast()
            }
            lower.append(point)
        }

        var upper = [CGPoint]()
        for point in sorted.reversed() {
            while upper.count >= 2,
                  cross(upper[upper.count - 2], upper[upper.count - 1], point) < 0 {
                upper.removeLast()
            }
            upper.append(point)
        }

        lower.removeLast()
        upper.removeLast()
        return lower + upper
    }

    private static func cross(_ origin: CGPoint, _ a: CGPoint, _ b: CGPoint) -> Double {
        (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x)
    }

    // MARK: - Uklapanje

    /// Četiri zametka kutova: ekstremi ljuske u smjerovima ±x±y.
    ///
    /// Kod točno 45° rotacije **dva kuta** imaju isti `x+y` (stranica je tada
    /// okomita na dijagonalu), pa bi obični "prvi ekstrem" vratio isti piksel
    /// dvaput i ljuska bi pala na tri zametka. Zato se unutar tolerancije bira
    /// piksel najdalje od već odabranih — zametci tako sjednu na **različite**
    /// kutove. Kad zametaka nema četiri, uklapanje se odbacuje (trokut).
    private static func seedIndices(hull: [CGPoint]) -> [Int]? {
        guard hull.count >= 4 else { return nil }

        // Četiri smjera u kojima leže kutovi plohe: ±x±y.
        let directions: [(x: Double, y: Double)] = [(1, 1), (-1, -1), (1, -1), (-1, 1)]
        var chosen = [Int]()

        for direction in directions {
            let score: (Int) -> Double = {
                hull[$0].x * direction.x + hull[$0].y * direction.y
            }
            let best = hull.indices.map(score).max() ?? 0

            var bestIndex: Int?
            var bestSpread = -Double.infinity
            var bestScore = -Double.infinity
            for index in hull.indices where score(index) >= best - seedTieTolerance {
                let spread = spreadDistance(index, chosen, hull)
                // Prvi kriterij je ekstrem (prazan izbor daje beskonačnu
                // udaljenost za sve), ostali su razmaknutost od odabranih.
                if spread > bestSpread || (spread == bestSpread && score(index) > bestScore) {
                    bestSpread = spread
                    bestScore = score(index)
                    bestIndex = index
                }
            }

            guard let index = bestIndex else { return nil }
            chosen.append(index)
        }

        guard Set(chosen).count == 4 else { return nil }
        return chosen.sorted()
    }

    /// Tolerancija unutar koje se pikseli smatraju jednako ekstremnima.
    ///
    /// U uvećanom prostoru je 2 px pola piksela prototipa — dovoljno da uhvati
    /// oba kuta 45° rotacije, a i dalje samo kutove.
    private static let seedTieTolerance = 2.0

    /// Najmanja udaljenost do već odabranih; beskonačno kad izbor još je prazan.
    private static func spreadDistance(_ index: Int, _ chosen: [Int], _ hull: [CGPoint]) -> Double {
        guard !chosen.isEmpty else { return .infinity }
        var minimum = Double.infinity
        for other in chosen {
            let distance = Double(hypot(
                hull[index].x - hull[other].x, hull[index].y - hull[other].y
            ))
            minimum = min(minimum, distance)
        }
        return minimum
    }

    /// Uklopi četiri pravca na rubne točke i vrati njihova sjecišta.
    private static func fitQuad(_ points: [CGPoint]) -> [CGPoint]? {
        let hull = convexHull(points)
        guard hull.count >= 4, let seeds = seedIndices(hull: hull) else { return nil }

        // 1) Četiri luka ljuske između zametaka → četiri početna pravca.
        var lines = [Line]()
        lines.reserveCapacity(4)
        for index in 0..<4 {
            let arc = hullArc(hull, from: seeds[index], to: seeds[(index + 1) % 4])
            guard let line = fitLine(arc) else { return nil }
            lines.append(line)
        }

        // 2) Iterativno: svaka točka ljuske ide najbližem pravcu, pravac se
        //    ponovno uklopi na svoju skupinu, a odlutale točke (dalje od
        //    max(1 px, 2,5 medijana)) se odbace — inače zaobljenje kuta povuče
        //    pravac prema susjednoj stranici.
        for _ in 0..<iterations {
            var groups = [[CGPoint]](repeating: [], count: 4)
            for point in hull {
                var nearest = 0
                var nearestDistance = Double.infinity
                for (index, line) in lines.enumerated() {
                    let distance = line.distance(to: point)
                    if distance < nearestDistance {
                        nearestDistance = distance
                        nearest = index
                    }
                }
                groups[nearest].append(point)
            }

            for index in 0..<4 {
                guard groups[index].count >= 2 else { return nil }
                let distances = groups[index].map { lines[index].distance(to: $0) }
                let limit = max(1.0, outlierFactor * median(distances))
                let kept = groups[index].filter { lines[index].distance(to: $0) <= limit }
                guard kept.count >= 2, let line = fitLine(kept) else { return nil }
                lines[index] = line
            }
        }

        // 3) Sjecišta susjednih pravaca su kutovi.
        var corners = [CGPoint]()
        corners.reserveCapacity(4)
        for index in 0..<4 {
            guard let corner = intersection(lines[index], lines[(index + 1) % 4]) else {
                return nil
            }
            corners.append(corner)
        }

        // 4) Ciklički poredak oko središta (pravci su već u redu, ali se ne
        //    oslanjamo na to — poredak je dio ugovora funkcije).
        return sortCyclically(corners)
    }

    /// Točke ljuske od `start` do `end`, **ciklički** i uključivo oba kraja.
    private static func hullArc(_ hull: [CGPoint], from start: Int, to end: Int) -> [CGPoint] {
        var arc = [CGPoint]()
        var index = start
        while true {
            arc.append(hull[index])
            if index == end { break }
            index = (index + 1) % hull.count
        }
        return arc
    }

    /// Pravac kroz točke: `a*x + b*y + c = 0` s jediničnom normalom.
    ///
    /// Smjer glavne osi se računa **analitički iz kovarijance**, bez SVD-a:
    /// za 2×2 matricu je kut glavne osi `0,5*atan2(2*sxy, sxx - syy)`, što je
    /// točno i ne traži vanjske ovisnosti (Accelerate) ni iteracije.
    private static func fitLine(_ points: [CGPoint]) -> Line? {
        guard points.count >= 2 else { return nil }

        let count = Double(points.count)
        var meanX = 0.0
        var meanY = 0.0
        for point in points {
            meanX += point.x
            meanY += point.y
        }
        meanX /= count
        meanY /= count

        var sxx = 0.0
        var syy = 0.0
        var sxy = 0.0
        for point in points {
            let dx = point.x - meanX
            let dy = point.y - meanY
            sxx += dx * dx
            syy += dy * dy
            sxy += dx * dy
        }

        let theta = 0.5 * atan2(2 * sxy, sxx - syy)
        // Normala na smjer glavne osi: (-sin, cos), pa je norma jedinična.
        let a = -sin(theta)
        let b = cos(theta)
        return Line(a: a, b: b, c: -(a * meanX + b * meanY))
    }

    /// Sjecište dvaju pravaca; `nil` kad su paralelni ili se poklapaju.
    private static func intersection(_ first: Line, _ second: Line) -> CGPoint? {
        let determinant = first.a * second.b - second.a * first.b
        guard abs(determinant) >= 1e-9 else { return nil }

        let x = (first.b * second.c - second.b * first.c) / determinant
        let y = (first.c * second.a - second.c * first.a) / determinant
        guard x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// Poredaj točke po kutu oko njihova središta — četverokut se time zatvara
    /// rub-do-ruba, a ne dijagonalno.
    private static func sortCyclically(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points }

        let count = Double(points.count)
        var centerX = 0.0
        var centerY = 0.0
        for point in points {
            centerX += point.x
            centerY += point.y
        }
        centerX /= count
        centerY /= count

        return points.sorted {
            let first = atan2($0.y - centerY, $0.x - centerX)
            let second = atan2($1.y - centerY, $1.x - centerX)
            return first == second ? $0.x < $1.x : first < second
        }
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[middle] }
        return 0.5 * (sorted[middle - 1] + sorted[middle])
    }

    private static func sigmoid(_ value: Double) -> Double {
        1 / (1 + exp(-value))
    }

    /// Pravac u normalnom obliku `a*x + b*y + c = 0`.
    private struct Line {
        var a: Double
        var b: Double
        var c: Double

        func distance(to point: CGPoint) -> Double {
            abs(a * point.x + b * point.y + c) / hypot(a, b)
        }
    }
}
