import Foundation

/// Reads phone tilt relative to how the player was holding it when calibrated.
///
/// Built only from the gravity vector, so it doesn't care about compass heading
/// or reference-frame conventions. Works whatever angle you hold the phone at.
struct TiltFrame {
    let g0: Vec3
    /// Horizontal axis in the screen plane, + = toward the right edge.
    let side: Vec3
    /// Axis in the screen plane, pointing "down the screen" at calibration.
    let up: Vec3

    init(gravity: Vec3) {
        let g = gravity.length > 0.1 ? gravity.normalized : Vec3(0, -0.7, -0.7).normalized
        g0 = g
        var s = Vec3.unitZ.cross(g)
        if s.length < 0.2 { s = Vec3.unitX }   // phone held flat: any horizontal axis works
        side = s.normalized
        up = side.cross(Vec3.unitZ)
    }

    /// Side tilt in degrees. Positive = right edge dipped.
    func roll(_ gravity: Vec3) -> Double {
        deg(asin(clamp(gravity.normalized.dot(side), -1, 1)))
    }

    /// Forward/back tilt in degrees relative to calibration.
    /// Negative = top of the phone tipped away from you.
    func pitch(_ gravity: Vec3) -> Double {
        let now = asin(clamp(gravity.normalized.dot(up), -1, 1))
        let then = asin(clamp(g0.dot(up), -1, 1))
        return deg(now - then)
    }
}
