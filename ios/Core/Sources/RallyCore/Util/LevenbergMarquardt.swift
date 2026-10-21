import Foundation

public struct LevenbergMarquardtOptions: Equatable, Sendable {

    public var maxIterations: Int
    public var initialDamping: Double
    public var dampingIncrease: Double
    public var dampingDecrease: Double
    public var stepTolerance: Double
    /// Relativna tolerancija promjene cijene.
    public var costTolerance: Double

    public init(
        maxIterations: Int = 100,
        initialDamping: Double = 1e-3,
        dampingIncrease: Double = 10,
        dampingDecrease: Double = 0.1,
        stepTolerance: Double = 1e-12,
        costTolerance: Double = 1e-14
    ) {
        self.maxIterations = maxIterations
        self.initialDamping = initialDamping
        self.dampingIncrease = dampingIncrease
        self.dampingDecrease = dampingDecrease
        self.stepTolerance = stepTolerance
        self.costTolerance = costTolerance
    }
}

public struct LevenbergMarquardtResult: Equatable, Sendable {
    public let parameters: [Double]
    /// Polovica sume kvadrata reziduala.
    public let cost: Double
    /// Efektivna greška po rezidualu (RMS).
    public let rms: Double
    public let iterations: Int
    public let converged: Bool
}

/// Levenberg–Marquardt s numeričkim Jacobianom.
///
/// Numerički Jacobian je ovdje namjeran izbor: broj parametara je 6–7, broj
/// reziduala desetak, a ručno izvođenje analitičkih derivata za rotacije je
/// klasično mjesto gdje se uvuku tihi znakovni bugovi.
public enum LevenbergMarquardt {

    public static func solve(
        initial: [Double],
        options: LevenbergMarquardtOptions = LevenbergMarquardtOptions(),
        residual: ([Double]) -> [Double]
    ) -> LevenbergMarquardtResult {

        guard !initial.isEmpty else {
            return LevenbergMarquardtResult(parameters: initial, cost: 0, rms: 0, iterations: 0, converged: false)
        }

        var parameters = initial
        var residualVector = residual(parameters)
        var cost = halfSumOfSquares(residualVector)
        var damping = options.initialDamping

        let residualCount = residualVector.count
        let parameterCount = parameters.count

        for iteration in 0..<options.maxIterations {
            let jacobian = numericalJacobian(parameters: parameters, residualCount: residualCount, residual: residual)

            // Normalne jednadžbe: (JᵀJ + λ·diag(JᵀJ))·δ = -Jᵀr
            var normal = [[Double]](repeating: [Double](repeating: 0, count: parameterCount), count: parameterCount)
            var gradient = [Double](repeating: 0, count: parameterCount)

            for row in 0..<residualCount {
                for i in 0..<parameterCount {
                    gradient[i] += jacobian[row][i] * residualVector[row]
                    for j in 0..<parameterCount {
                        normal[i][j] += jacobian[row][i] * jacobian[row][j]
                    }
                }
            }

            var damped = normal
            for i in 0..<parameterCount {
                let diagonal = normal[i][i]
                damped[i][i] = diagonal + damping * max(diagonal, 1e-12)
            }

            guard let step = try? LinearSolver.solve(damped, gradient.map { -$0 }) else {
                // Singularno — povećaj damping i probaj ponovno.
                damping *= options.dampingIncrease
                if damping > 1e12 {
                    return LevenbergMarquardtResult(
                        parameters: parameters, cost: cost,
                        rms: rms(residualVector, reference: parameters), iterations: iteration, converged: false
                    )
                }
                continue
            }

            let candidate = zip(parameters, step).map { $0 + $1 }
            let candidateResidual = residual(candidate)
            let candidateCost = halfSumOfSquares(candidateResidual)

            if candidateCost < cost {
                let stepNorm = step.map { abs($0) }.max() ?? 0
                let costImprovement = cost - candidateCost
                parameters = candidate
                residualVector = candidateResidual
                cost = candidateCost
                damping = max(damping * options.dampingDecrease, 1e-12)

                if stepNorm < options.stepTolerance || costImprovement < options.costTolerance * max(cost, 1e-12) {
                    return LevenbergMarquardtResult(
                        parameters: parameters, cost: cost,
                        rms: rms(residualVector, reference: parameters), iterations: iteration + 1, converged: true
                    )
                }
            } else {
                damping *= options.dampingIncrease
                if damping > 1e12 {
                    return LevenbergMarquardtResult(
                        parameters: parameters, cost: cost,
                        rms: rms(residualVector, reference: parameters), iterations: iteration, converged: false
                    )
                }
            }
        }

        return LevenbergMarquardtResult(
            parameters: parameters, cost: cost,
            rms: rms(residualVector, reference: parameters),
            iterations: options.maxIterations, converged: false
        )
    }

    private static func numericalJacobian(
        parameters: [Double],
        residualCount: Int,
        residual: ([Double]) -> [Double]
    ) -> [[Double]] {
        let base = residual(parameters)
        var jacobian = [[Double]](repeating: [Double](repeating: 0, count: parameters.count), count: residualCount)

        for column in 0..<parameters.count {
            let scale = max(abs(parameters[column]), 1.0)
            let step = 1e-6 * scale
            var perturbed = parameters
            perturbed[column] += step
            let shifted = residual(perturbed)
            guard shifted.count == residualCount else { continue }
            for row in 0..<residualCount {
                jacobian[row][column] = (shifted[row] - base[row]) / step
            }
        }
        return jacobian
    }

    private static func halfSumOfSquares(_ values: [Double]) -> Double {
        values.reduce(0) { $0 + $1 * $1 } / 2
    }

    private static func rms(_ values: [Double], reference: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sum = values.reduce(0) { $0 + $1 * $1 }
        return (sum / Double(values.count)).squareRoot()
    }
}
