import Foundation

/// Položaj i orijentacija kamere u koordinatnom sustavu stola.
///
/// Orijentacija je opisana s tri kuta koji se lako inicijaliziraju i nemaju
/// problema s gimbal lockom za naš slučaj (kamera je gotovo uvijek vodoravna):
///   - `azimuth`: smjer gledanja u XY ravnini (0 = gleda prema +X)
///   - `elevation`: nagib gore (+) / dolje (−)
///   - `roll`: nagib horizonta oko osi gledanja
///
/// Konvencija koordinata kamere je standardna računalno-vizijska:
///   X desno, Y dolje, Z naprijed (u smjeru gledanja).
public struct CameraPose: Equatable, Sendable {

    /// Položaj kamere u metrima u koordinatama stola.
    public var position: Vector3

    /// Smjer gledanja u XY ravnini (radijani).
    public var azimuth: Double

    /// Nagib gledanja (radijani; pozitivno = gleda gore).
    public var elevation: Double

    /// Nagib oko osi gledanja (radijani).
    public var roll: Double

    public init(position: Vector3, azimuth: Double, elevation: Double, roll: Double) {
        self.position = position
        self.azimuth = azimuth
        self.elevation = elevation
        self.roll = roll
    }

    /// Vektor smjera gledanja u svjetskim koordinatama.
    public var forward: Vector3 {
        Vector3(
            x: cos(elevation) * cos(azimuth),
            y: cos(elevation) * sin(azimuth),
            z: sin(elevation)
        ).normalized()
    }

    /// Bazis kamere u svjetskim koordinatama: (desno, dolje, naprijed).
    public var basis: (right: Vector3, down: Vector3, forward: Vector3) {
        let forward = self.forward
        let worldUp = Vector3(x: 0, y: 0, z: 1)
        var right = forward.cross(worldUp)
        if right.length < 1e-9 {
            // Kamera gleda ravno gore/dolje — uzmi bilo koju okomitu os.
            right = Vector3(x: 1, y: 0, z: 0)
        }
        right = right.normalized()
        var down = forward.cross(right).normalized()
        var rightRolled = right
        if abs(roll) > 1e-12 {
            // Rotacija oko osi gledanja.
            let cosRoll = cos(roll), sinRoll = sin(roll)
            rightRolled = (right * cosRoll + down * sinRoll).normalized()
            down = (down * cosRoll - right * sinRoll).normalized()
        }
        return (rightRolled, down, forward)
    }

    /// Matrica svijet → kamera.
    public func rotation() -> Matrix3 {
        let b = basis
        return Matrix3(rows: [
            [b.right.x, b.right.y, b.right.z],
            [b.down.x, b.down.y, b.down.z],
            [b.forward.x, b.forward.y, b.forward.z]
        ])
    }

    public func worldToCamera(_ point: Vector3) -> Vector3 {
        rotation().transform(point: point - position)
    }

    public func cameraToWorld(_ point: Vector3) -> Vector3 {
        rotation().transposed().transform(point: point) + position
    }

    /// Parametri za optimizaciju: [x, y, z, azimuth, elevation, roll].
    public var parameters: [Double] {
        [position.x, position.y, position.z, azimuth, elevation, roll]
    }

    public init(parameters: [Double]) {
        precondition(parameters.count == 6, "CameraPose traži 6 parametara")
        self.position = Vector3(x: parameters[0], y: parameters[1], z: parameters[2])
        self.azimuth = parameters[3]
        self.elevation = parameters[4]
        self.roll = parameters[5]
    }

    /// Kamera koja iz `position` gleda u `target`.
    public static func looking(from position: Vector3, at target: Vector3, roll: Double = 0) -> CameraPose {
        let direction = (target - position).normalized()
        let elevation = asin(max(-1, min(1, direction.z)))
        let azimuth = atan2(direction.y, direction.x)
        return CameraPose(position: position, azimuth: azimuth, elevation: elevation, roll: roll)
    }

    /// Uobičajena postavka s boka stola: telefonski stativ u razini ploče,
    /// uzduž bližeg ruba, gleda u sredinu stola.
    public static func sideViewDefault(
        distance: Double = 2.6,
        height: Double = 0.45
    ) -> CameraPose {
        // Kamera je s negativne Y strane (bliži rub ploče je y = -0.7625).
        looking(
            from: Vector3(x: 0, y: -distance, z: TableModel.surfaceHeight + height),
            at: Vector3(x: 0, y: 0, z: TableModel.surfaceHeight + 0.05)
        )
    }

    public var eulerDegrees: (yaw: Double, pitch: Double, roll: Double) {
        (azimuth * 180 / .pi, elevation * 180 / .pi, roll * 180 / .pi)
    }
}

/// Rupičasta kamera: intrinsics + pose → projekcija svjetske točke u piksel.
public struct PinholeCamera: Equatable, Sendable {

    public var intrinsics: CameraIntrinsics
    public var pose: CameraPose

    public init(intrinsics: CameraIntrinsics, pose: CameraPose) {
        self.intrinsics = intrinsics
        self.pose = pose
    }

    /// Projektiraj svjetsku točku. Vraća nil ako je točka iza kamere.
    public func project(_ world: Vector3) -> Vector2? {
        let camera = pose.worldToCamera(world)
        guard camera.z > 1e-6 else { return nil }
        return Vector2(
            x: intrinsics.fx * camera.x / camera.z + intrinsics.cx,
            y: intrinsics.fy * camera.y / camera.z + intrinsics.cy
        )
    }

    /// Duljina jednog metra u pikselima na zadanoj dubini — za brzu provjeru
    /// je li kalibracija razumna.
    public func pixelsPerMeter(atDepth depth: Double) -> Double {
        guard depth > 0 else { return 0 }
        return intrinsics.fx / depth
    }

    /// Skaliraj intrinsics (npr. kad radimo na pola rezolucije).
    public func scaled(toWidth width: Int, height: Int) -> PinholeCamera {
        PinholeCamera(intrinsics: intrinsics.scaled(toWidth: width, height: height), pose: pose)
    }
}
