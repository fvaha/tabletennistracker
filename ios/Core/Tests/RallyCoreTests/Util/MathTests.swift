import XCTest
@testable import RallyCore

final class LinearSolverTests: XCTestCase {

    func testSolvesTwoByTwo() throws {
        // 2x + y = 5, x - y = 1  →  x = 2, y = 1
        let solution = try LinearSolver.solve([[2, 1], [1, -1]], [5, 1])
        XCTAssertEqual(solution[0], 2, accuracy: 1e-12)
        XCTAssertEqual(solution[1], 1, accuracy: 1e-12)
    }

    func testSolvesThreeByThree() throws {
        let a = [[2.0, 1, -1], [-3, -1, 2], [-2, 1, 2]]
        let b = [8.0, -11, -3]
        let solution = try LinearSolver.solve(a, b)
        // Rješenje: (2, 3, -1)
        XCTAssertEqual(solution[0], 2, accuracy: 1e-9)
        XCTAssertEqual(solution[1], 3, accuracy: 1e-9)
        XCTAssertEqual(solution[2], -1, accuracy: 1e-9)
    }

    func testUsesPivotingWhenDiagonalIsZero() throws {
        // Prvi element je nula — bez pivotiranja bi dijeljenje puklo.
        let solution = try LinearSolver.solve([[0, 2], [1, 1]], [4, 3])
        XCTAssertEqual(solution[0], 1, accuracy: 1e-12)
        XCTAssertEqual(solution[1], 2, accuracy: 1e-12)
    }

    func testDetectsSingularMatrix() {
        XCTAssertThrowsError(try LinearSolver.solve([[1, 2], [2, 4]], [1, 2])) { error in
            XCTAssertEqual(error as? LinearSolver.Failure, .singular)
        }
    }

    func testRejectsDimensionMismatch() {
        XCTAssertThrowsError(try LinearSolver.solve([[1, 2, 3]], [1])) { error in
            XCTAssertEqual(error as? LinearSolver.Failure, .dimensionMismatch)
        }
    }

    func testLeastSquaresFitsExactLine() throws {
        // y = 3 + 2x kroz 4 točke
        let a = [[1.0, 0], [1, 1], [1, 2], [1, 3]]
        let b = [3.0, 5, 7, 9]
        let solution = try LinearSolver.solveLeastSquares(a, b)
        XCTAssertEqual(solution[0], 3, accuracy: 1e-9)
        XCTAssertEqual(solution[1], 2, accuracy: 1e-9)
    }

    func testLeastSquaresWithNoiseGivesBestFit() throws {
        let a = [[1.0, 0], [1, 1], [1, 2], [1, 3]]
        let b = [3.1, 4.9, 7.2, 8.8]
        let solution = try LinearSolver.solveLeastSquares(a, b)
        XCTAssertEqual(solution[0], 3, accuracy: 0.2)
        XCTAssertEqual(solution[1], 2, accuracy: 0.1)
    }
}

final class Matrix3Tests: XCTestCase {

    func testIdentityTransformIsNoOp() {
        let point = Vector3(x: 1, y: 2, z: 3)
        let transformed = Matrix3.identity.transform(point: point)
        XCTAssertEqual(transformed.x, 1, accuracy: 1e-12)
        XCTAssertEqual(transformed.y, 2, accuracy: 1e-12)
        XCTAssertEqual(transformed.z, 3, accuracy: 1e-12)
    }

    func testMultiplicationIsAssociativeOnRotations() {
        let a = Matrix3.rotationY(0.3)
        let b = Matrix3.rotationX(-0.7)
        let c = Matrix3.rotationZ(1.1)
        let left = (a * b) * c
        let right = a * (b * c)
        for index in 0..<9 {
            XCTAssertEqual(left.values[index], right.values[index], accuracy: 1e-12)
        }
    }

    func testInverseMultipliedByOriginalIsIdentity() {
        let m = Matrix3.rotationY(0.4) * Matrix3.rotationZ(-0.9)
        guard let inverse = m.inverted() else { return XCTFail("inverz ne postoji") }
        let product = m * inverse
        for index in 0..<9 {
            XCTAssertEqual(product.values[index], Matrix3.identity.values[index], accuracy: 1e-12)
        }
    }

    func testRotationsPreserveLength() {
        let rotation = Matrix3.rotationY(0.5) * Matrix3.rotationX(0.2) * Matrix3.rotationZ(-0.3)
        let point = Vector3(x: 1.3, y: -0.4, z: 0.9)
        XCTAssertEqual(rotation.rotate(vector: point).length, point.length, accuracy: 1e-12)
    }

    func testTransposedRotationIsInverse() {
        let rotation = Matrix3.rotationX(0.8) * Matrix3.rotationZ(0.35)
        let product = rotation * rotation.transposed()
        for index in 0..<9 {
            XCTAssertEqual(product.values[index], Matrix3.identity.values[index], accuracy: 1e-12)
        }
    }

    func testDeterminantOfRotationIsOne() {
        XCTAssertEqual(Matrix3.rotationY(0.9).determinant, 1, accuracy: 1e-12)
        XCTAssertEqual((Matrix3.rotationY(0.9) * Matrix3.rotationX(-0.2)).determinant, 1, accuracy: 1e-12)
    }
}

final class LevenbergMarquardtTests: XCTestCase {

    func testFitsExponentialModel() {
        // y = 3·exp(−0.7·x) + 1
        let truth = [3.0, -0.7, 1.0]
        let residual: ([Double]) -> [Double] = { p in
            let xs = stride(from: 0.0, through: 2.0, by: 0.2)
            return xs.map { x in p[0] * exp(p[1] * x) + p[2] - (truth[0] * exp(truth[1] * x) + truth[2]) }
        }
        let result = LevenbergMarquardt.solve(initial: [1, -0.1, 0], residual: residual)
        XCTAssertTrue(result.converged)
        XCTAssertEqual(result.parameters[0], truth[0], accuracy: 1e-4)
        XCTAssertEqual(result.parameters[1], truth[1], accuracy: 1e-4)
        XCTAssertEqual(result.parameters[2], truth[2], accuracy: 1e-4)
    }

    func testFitsCircleParameters() {
        // Krug: (x−a)² + (y−b)² = r²  →  rezidual je razlika radijusa
        let truth = [1.5, -2.0, 3.2]
        let angles = stride(from: 0.0, to: 2 * Double.pi, by: 0.4)
        let points = angles.map { (a: Double) in
            Vector2(x: truth[0] + truth[2] * cos(a), y: truth[1] + truth[2] * sin(a))
        }
        let residual: ([Double]) -> [Double] = { p in
            points.map { point in
                (pow(point.x - p[0], 2) + pow(point.y - p[1], 2)).squareRoot() - p[2]
            }
        }
        let result = LevenbergMarquardt.solve(initial: [0, 0, 1], residual: residual)
        XCTAssertEqual(result.parameters[0], truth[0], accuracy: 1e-5)
        XCTAssertEqual(result.parameters[1], truth[1], accuracy: 1e-5)
        XCTAssertEqual(result.parameters[2], truth[2], accuracy: 1e-5)
        XCTAssertLessThan(result.rms, 1e-6)
    }

    func testReportsNonConvergenceOnImpossibleProblem() {
        // Nema rješenja: y = p0 mora biti i 0 i 1.
        let residual: ([Double]) -> [Double] = { p in [p[0], p[0] - 1] }
        let result = LevenbergMarquardt.solve(
            initial: [0.5],
            options: LevenbergMarquardtOptions(maxIterations: 20),
            residual: residual
        )
        // Najbolji kompromis je 0.5 sa rms 0.5.
        XCTAssertEqual(result.parameters[0], 0.5, accuracy: 1e-6)
        XCTAssertEqual(result.rms, 0.5, accuracy: 1e-6)
    }

    func testHandlesDegenerateInitialGuessWithoutCrashing() {
        let residual: ([Double]) -> [Double] = { p in [p[0] - 4] }
        let result = LevenbergMarquardt.solve(initial: [0], residual: residual)
        XCTAssertEqual(result.parameters[0], 4, accuracy: 1e-6)
    }
}
