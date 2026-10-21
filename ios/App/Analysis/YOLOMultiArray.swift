import CoreML
import Foundation

/// Čitanje izlaznog `MLMultiArray` u redove `[[Double]]`.
///
/// Dijele ga oba detektora: igrači (YOLO26s, izlaz `[1, 300, 6]`, NMS-free
/// `[x1,y1,x2,y2,conf,klasa]`) i loptica (YOLOv5, izlaz `[1, 25200, 6]`,
/// `[cx,cy,w,h,objectness,klasa]`). Raspored je isti — zadnja os su kolone, pa
/// se čitanje ne duplira.
enum YOLOMultiArray {

    /// Vrati redove iz izlaznog polja. Prazno ako polje nije barem 3D.
    static func rows(from array: MLMultiArray) -> [[Double]] {
        let shape = array.shape.map { $0.intValue }
        guard shape.count >= 3 else { return [] }
        let count = shape[1]
        let columns = shape[2]

        var rows = [[Double]]()
        rows.reserveCapacity(count)

        // Brzi put: kad je izlaz Double, čitamo ravno po memoriji (stride polja).
        if array.dataType == .double {
            let pointer = array.dataPointer.bindMemory(to: Double.self, capacity: array.count)
            let strides = array.strides.map { $0.intValue }
            for row in 0..<count {
                var values = [Double](repeating: 0, count: columns)
                for column in 0..<columns {
                    values[column] = pointer[row * strides[1] + column * strides[2]]
                }
                rows.append(values)
            }
        } else {
            for row in 0..<count {
                var values = [Double](repeating: 0, count: columns)
                for column in 0..<columns {
                    values[column] = array[[0, row, column] as [NSNumber]].doubleValue
                }
                rows.append(values)
            }
        }
        return rows
    }
}
