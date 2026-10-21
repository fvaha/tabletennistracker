import Foundation

/// Rješavač malih linearnih sustava Gaussovom eliminacijom s djelomičnim
/// pivotiranjem. Dovoljno za homografiju (8×8) i najmanje kvadrate u fitovima.
public enum LinearSolver {

    public enum Failure: Error, Equatable {
        case singular
        case dimensionMismatch
    }

    /// Rješava A·x = b za kvadratnu matricu A.
    public static func solve(_ a: [[Double]], _ b: [Double]) throws -> [Double] {
        let n = a.count
        guard n > 0, a.allSatisfy({ $0.count == n }), b.count == n else {
            throw Failure.dimensionMismatch
        }

        var matrix = a
        var rhs = b

        for column in 0..<n {
            // Djelomično pivotiranje: najveći element po apsolutnoj vrijednosti.
            var pivotRow = column
            var pivotValue = abs(matrix[column][column])
            for row in (column + 1)..<n where abs(matrix[row][column]) > pivotValue {
                pivotRow = row
                pivotValue = abs(matrix[row][column])
            }
            guard pivotValue > 1e-12 else { throw Failure.singular }
            if pivotRow != column {
                matrix.swapAt(pivotRow, column)
                rhs.swapAt(pivotRow, column)
            }

            let pivot = matrix[column][column]
            for row in (column + 1)..<n {
                let factor = matrix[row][column] / pivot
                guard factor != 0 else { continue }
                for k in column..<n {
                    matrix[row][k] -= factor * matrix[column][k]
                }
                rhs[row] -= factor * rhs[column]
            }
        }

        var solution = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            var sum = rhs[row]
            for k in (row + 1)..<n {
                sum -= matrix[row][k] * solution[k]
            }
            let diagonal = matrix[row][row]
            guard abs(diagonal) > 1e-12 else { throw Failure.singular }
            solution[row] = sum / diagonal
        }
        return solution
    }

    /// Rješava sustav najmanjih kvadrata A·x ≈ b preko normalnih jednadžbi.
    /// Koristi se za fite polinoma i balističke fite gdje je broj jednadžbi
    /// veći od broja nepoznanica.
    public static func solveLeastSquares(_ a: [[Double]], _ b: [Double]) throws -> [Double] {
        guard !a.isEmpty, a.count == b.count else { throw Failure.dimensionMismatch }
        let columns = a[0].count
        guard a.allSatisfy({ $0.count == columns }) else { throw Failure.dimensionMismatch }

        // Normalne jednadžbe: (AᵀA)·x = Aᵀb
        var normal = [[Double]](repeating: [Double](repeating: 0, count: columns), count: columns)
        var rhs = [Double](repeating: 0, count: columns)

        for row in 0..<a.count {
            for i in 0..<columns {
                rhs[i] += a[row][i] * b[row]
                for j in 0..<columns {
                    normal[i][j] += a[row][i] * a[row][j]
                }
            }
        }
        return try solve(normal, rhs)
    }
}
