import CoreGraphics
import Foundation

/// Geometrija četverokuta ploče — za **propuštanje loptice**.
///
/// Loptica je zanimljiva samo dok je **na stolu**: model je zna pogoditi i na
/// podu, dresu ili reklami (izmjereno na stvarnim kadrovima), a takva oznaka je
/// gora od nikakve jer se ne razlikuje od prave. Zato se svaka pozicija loptice
/// provjerava protiv četverokuta ploče.
public enum QuadGeometry {

    /// Je li točka unutar poligona (zbrajanje prijelaza zrake).
    ///
    /// Radi i za nekonveksne poligone, pa nije vezan na to da je ploha stola
    /// baš konveksna.
    public static func contains(_ point: CGPoint, in polygon: [CGPoint]) -> Bool {
        contains(point, in: polygon, margin: 0)
    }

    /// Isto, ali s tolerancijom ruba.
    ///
    /// - Parameter margin: udio **veličine poligona** za koji se granica širi.
    ///   Loptica koja dotiče rub ploče još je "na stolu", a i četverokut iz
    ///   modela zna biti pokoji piksel uži od plohe.
    public static func contains(
        _ point: CGPoint,
        in polygon: [CGPoint],
        margin: Double
    ) -> Bool {
        guard polygon.count >= 3 else { return false }

        let box = boundingBox(of: polygon)
        guard box.width > 0, box.height > 0 else { return false }

        let slack = margin * Double(max(box.width, box.height))
        guard point.x >= Double(box.minX) - slack,
              point.x <= Double(box.maxX) + slack,
              point.y >= Double(box.minY) - slack,
              point.y <= Double(box.maxY) + slack else {
            return false
        }

        var inside = false
        var previous = polygon[polygon.count - 1]
        for current in polygon {
            let x1 = Double(previous.x), y1 = Double(previous.y)
            let x2 = Double(current.x), y2 = Double(current.y)
            let px = Double(point.x), py = Double(point.y)

            // Raskrižje vodoravne zrake s bridom (x1,y1)-(x2,y2).
            let straddles = (y1 > py) != (y2 > py)
            if straddles {
                let crossingX = x1 + (py - y1) / (y2 - y1) * (x2 - x1)
                if px < crossingX {
                    inside.toggle()
                }
            }
            previous = current
        }

        if inside { return true }
        guard slack > 0 else { return false }

        // Blizu ruba: točka se smatra unutra ako je bliže od `slack` ijednom bridu.
        for index in polygon.indices {
            let a = polygon[index]
            let b = polygon[(index + 1) % polygon.count]
            if distance(from: point, toSegment: a, b) <= slack {
                return true
            }
        }
        return false
    }

    // MARK: - Pomoćno

    /// Područje u kojem loptica može biti **u igri**.
    ///
    /// Ploha stola nije dovoljna: loptica većinu poena leti **iznad** ploče i u
    /// tom trenutku je izvan njezina obrisa — s kapijom samo na plohi loptica bi
    /// nestajala upravo dok je u igri (korisnik je prijavio točno to: „ne može
    /// da vidi lopticu"). Zato se gornji rub proširi **prema gore** u ravnini
    /// slike, čime nastaje prostor iznad stola.
    ///
    /// Donji rub se **ne** spušta: loptica ispod plohe (na podu) nije u igri.
    ///
    /// - Parameter heightFactor: koliko se visina kvadrata doda prema gore.
    ///   1,5 pokriva uobičajen luk iznad stola, a još ne seže do poda.
    public static func playableRegion(quad: [CGPoint], heightFactor: Double = 1.5) -> [CGPoint] {
        guard quad.count == 4, heightFactor > 0 else { return quad }

        let box = boundingBox(of: quad)
        guard box.height > 0 else { return quad }
        let lift = Double(box.height) * heightFactor

        // Gornji rub se diže, donji ostaje — loptica leti uvis, ne u pod.
        var region = quad
        let top = quad.indices.min { Double(quad[$0].y) < Double(quad[$1].y) }
        let secondTop = quad.indices.filter { $0 != top }.min { Double(quad[$0].y) < Double(quad[$1].y) }
        for index in [top, secondTop].compactMap({ $0 }) {
            region[index] = CGPoint(x: quad[index].x, y: quad[index].y - CGFloat(lift))
        }
        return region
    }

    private static func boundingBox(of polygon: [CGPoint]) -> CGRect {
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for point in polygon {
            minX = min(minX, Double(point.x))
            minY = min(minY, Double(point.y))
            maxX = max(maxX, Double(point.x))
            maxY = max(maxY, Double(point.y))
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func distance(from point: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let px = Double(point.x), py = Double(point.y)
        let ax = Double(a.x), ay = Double(a.y)
        let bx = Double(b.x), by = Double(b.y)
        let dx = bx - ax, dy = by - ay
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(px - ax, py - ay) }
        let t = min(1, max(0, ((px - ax) * dx + (py - ay) * dy) / lengthSquared))
        return hypot(px - (ax + t * dx), py - (ay + t * dy))
    }
}
