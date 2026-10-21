import Foundation

public struct PoseFitOptions: Equatable, Sendable {

    /// Ako su intrinsics poznati, fokalna duljina se ne dira.
    public var fitFocalLength: Bool

    /// Fizička granica fokalne duljine za iPhone (24 mm ekvivalent na 1080p
    /// daje ~1280 px; brzi režimi mogu kropirati, pa je gornja granica viša).
    public var focalLengthBounds: ClosedRange<Double>

    public var maxIterations: Int

    /// Najveći dopušteni RMS reprojekcije (px) da kalibraciju proglasimo
    /// upotrebljivom. Iznad toga korisnik mora ponoviti označavanje.
    public var maxAcceptableRMS: Double

    public init(
        fitFocalLength: Bool = true,
        focalLengthBounds: ClosedRange<Double> = 300...6000,
        maxIterations: Int = 300,
        maxAcceptableRMS: Double = 15.0
    ) {
        self.fitFocalLength = fitFocalLength
        self.focalLengthBounds = focalLengthBounds
        self.maxIterations = maxIterations
        self.maxAcceptableRMS = maxAcceptableRMS
    }
}

public struct PoseFitDiagnostic: Equatable, Sendable {
    public let feature: String
    public let errorPixels: Double
}

public struct PoseFitResult: Equatable, Sendable {
    public var camera: PinholeCamera
    public var rmsPixels: Double
    public var diagnostics: [PoseFitDiagnostic]
    public var converged: Bool
    public var iterations: Int

    public var isAcceptable: Bool { converged && rmsPixels <= 15.0 }

    public var worstFeature: PoseFitDiagnostic? {
        diagnostics.max { $0.errorPixels < $1.errorPixels }
    }
}

/// Fit kamere iz označenih točaka stola.
///
/// Ovo je korak koji sve pretvara iz piksela u metre. Bez njega brzina nije
/// mjerljiva, a "poen" se ne može vezati na stranu stola.
public enum CameraPoseFitter {

    private static let projectionFailurePenalty = 1e4

    public static func fit(
        correspondences: [(feature: TableFeature, image: Vector2)],
        intrinsics: CameraIntrinsics?,
        initialPose: CameraPose?,
        options: PoseFitOptions = PoseFitOptions()
    ) -> PoseFitResult? {
        guard correspondences.count >= 4 else { return nil }

        let fittingFocal = options.fitFocalLength && intrinsics == nil

        // Inicijalna fokalna duljina: iz intrinsicsa ako postoje, inače
        // konzervativna procjena za 1080p širokokutnu kameru.
        let referenceWidth = intrinsics?.referenceWidth ?? 1920
        let referenceHeight = intrinsics?.referenceHeight ?? 1080
        let initialFocal = intrinsics?.fx ?? 1280

        var initial = (initialPose ?? CameraPose.sideViewDefault()).parameters
        if fittingFocal { initial.append(initialFocal) }

        let residual: ([Double]) -> [Double] = { parameters in
            guard parameters.count == (fittingFocal ? 7 : 6) else {
                return [Double](repeating: projectionFailurePenalty, count: correspondences.count * 2)
            }
            let pose = CameraPose(parameters: Array(parameters.prefix(6)))
            var focal = initialFocal
            if fittingFocal {
                focal = min(options.focalLengthBounds.upperBound,
                            max(options.focalLengthBounds.lowerBound, parameters[6]))
            }
            let calibrated = CameraIntrinsics(
                fx: focal, fy: focal,
                cx: intrinsics?.cx ?? Double(referenceWidth) / 2,
                cy: intrinsics?.cy ?? Double(referenceHeight) / 2,
                referenceWidth: referenceWidth,
                referenceHeight: referenceHeight
            )
            let camera = PinholeCamera(intrinsics: calibrated, pose: pose)

            var out = [Double]()
            out.reserveCapacity(correspondences.count * 2)
            for pair in correspondences {
                if let projected = camera.project(pair.feature.world) {
                    out.append(projected.x - pair.image.x)
                    out.append(projected.y - pair.image.y)
                } else {
                    out.append(projectionFailurePenalty)
                    out.append(projectionFailurePenalty)
                }
            }
            return out
        }

        let result = LevenbergMarquardt.solve(
            initial: initial,
            options: LevenbergMarquardtOptions(maxIterations: options.maxIterations),
            residual: residual
        )

        let pose = CameraPose(parameters: Array(result.parameters.prefix(6)))
        let fittedFocal = fittingFocal ? result.parameters[6] : initialFocal
        let clampedFocal = min(options.focalLengthBounds.upperBound,
                               max(options.focalLengthBounds.lowerBound, fittedFocal))
        let calibrated = CameraIntrinsics(
            fx: clampedFocal, fy: clampedFocal,
            cx: intrinsics?.cx ?? Double(referenceWidth) / 2,
            cy: intrinsics?.cy ?? Double(referenceHeight) / 2,
            referenceWidth: referenceWidth,
            referenceHeight: referenceHeight
        )
        let camera = PinholeCamera(intrinsics: calibrated, pose: pose)

        var diagnostics = [PoseFitDiagnostic]()
        for pair in correspondences {
            let error = camera.project(pair.feature.world).map { $0.distance(to: pair.image) } ?? .infinity
            diagnostics.append(PoseFitDiagnostic(feature: pair.feature.name, errorPixels: error))
        }

        return PoseFitResult(
            camera: camera,
            rmsPixels: result.rms,
            diagnostics: diagnostics,
            converged: result.converged,
            iterations: result.iterations
        )
    }
}
