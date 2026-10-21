import CoreGraphics
import Foundation

/// Obris maske — poligon spreman za crtanje.
///
/// Maska je polje `Bool` redak-po-redak; obris se dobiva **po redovima**: za
/// svaki redak s uključenim pikselima uzme se najlijeviji i najdesniji, lijevi
/// rub odozgo nadolje, desni odozdo nagore. Time nastaje prsten koji se sam
/// zatvara (zadnja se točka spaja s prvom), a ne treba pravi konturni
/// algoritam — za plohu stola je ovo dovoljno i mnogo jeftinije.
///
/// Rezultat je **normaliziran (0–1)** i pojednostavljen Douglas-Peuckerom:
/// rubovi maske su stepenasti (piksel po piksel), a crtanje i kasnija geometrija
/// traže desetak točaka, ne stotine.
public enum MaskOutline {

    /// Zadana tolerancija pojednostavljenja u **normaliziranim** koordinatama.
    ///
    /// Izmjereno na maski 160×160: 0,005 (~0,8 px) daje 7–12 točaka, što je
    /// dovoljno za gladak obris — krupnija tolerancija odreže uglove stola,
    /// sitnija ostavlja stepenice.
    public static let defaultEpsilon = 0.005

    /// Obris maske kao normalizirani poligon.
    ///
    /// - Parameters:
    ///   - mask: `width * height` vrijednosti, redak-po-redak (y pa x).
    ///   - width: širina maske.
    ///   - height: visina maske.
    ///   - epsilon: tolerancija Douglas-Peuckera u normaliziranim koordinatama.
    /// - Returns: prsten poligona (zadnja se točka spaja s prvom); prazno ako
    ///   maska nema uključenih piksela ili dimenzije ne odgovaraju.
    public static func polygon(
        mask: [Bool],
        width: Int,
        height: Int,
        epsilon: Double = defaultEpsilon
    ) -> [CGPoint] {
        guard width > 0, height > 0, mask.count == width * height else { return [] }

        var left = [CGPoint]()
        var right = [CGPoint]()
        left.reserveCapacity(height)
        right.reserveCapacity(height)

        for y in 0..<height {
            let row = y * width
            var firstX: Int?
            var lastX: Int?
            for x in 0..<width where mask[row + x] {
                if firstX == nil { firstX = x }
                lastX = x
            }
            guard let firstX, let lastX else { continue }
            left.append(CGPoint(x: Double(firstX), y: Double(y)))
            right.append(CGPoint(x: Double(lastX), y: Double(y)))
        }

        guard !left.isEmpty else { return [] }

        // Lijevi rub odozgo nadolje, desni odozdo nagore — tako je prsten
        // orijentiran i ne preskače se preko praznih redaka.
        let outline = left + right.reversed()

        // Piksel-indeks / stranica: isto kao `YOLODetection` (piksel 639/640),
        // pa se obris crta u istim koordinatama kao kutije i putanja loptice.
        let normalized = outline.map {
            CGPoint(x: $0.x / Double(width), y: $0.y / Double(height))
        }
        return simplify(normalized, epsilon: epsilon)
    }

    // MARK: - Douglas-Peucker

    /// Zadrži samo točke bez kojih se oblik mijenja više od `epsilon`.
    ///
    /// Radi s eksplicitnim stogom, ne rekurzivno: maska visoka 160 redaka daje
    /// prsten od ~320 točaka, a rekurzija na takvom nizu može otići duboko.
    /// Prva i zadnja točka prstena ostaju uvijek.
    private static func simplify(_ points: [CGPoint], epsilon: Double) -> [CGPoint] {
        guard points.count > 2 else { return points }

        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true

        var stack = [(first: 0, last: points.count - 1)]
        while let span = stack.popLast() {
            guard span.last > span.first + 1 else { continue }

            var farthest = 0.0
            var index = span.first
            for candidate in (span.first + 1)..<span.last {
                let distance = distanceToSegment(
                    points[candidate], from: points[span.first], to: points[span.last]
                )
                if distance > farthest {
                    farthest = distance
                    index = candidate
                }
            }

            guard farthest > epsilon else { continue }
            keep[index] = true
            stack.append((first: span.first, last: index))
            stack.append((first: index, last: span.last))
        }

        return points.indices.filter { keep[$0] }.map { points[$0] }
    }

    private static func distanceToSegment(_ point: CGPoint, from a: CGPoint, to b: CGPoint) -> Double {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else {
            return Double(hypot(point.x - a.x, point.y - a.y))
        }
        // Projekcija na dužinu, stegnuta na krajnje točke — inače bi točka
        // izvan dužine dobila manju udaljenost nego što stvarno ima.
        let t = ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared
        let clamped = min(max(t, 0), 1)
        let projection = CGPoint(x: a.x + clamped * dx, y: a.y + clamped * dy)
        return Double(hypot(point.x - projection.x, point.y - projection.y))
    }
}
