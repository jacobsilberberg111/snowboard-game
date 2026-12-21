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
        // "Right" is the phone's right edge (device +x) made level, i.e. with the
        // gravity component removed. This always points at the right edge,
        // whatever pitch you hold the phone at. (The old z × g construction
        // flipped sign when the nose dipped below level, which inverted
        // steering for anyone holding the phone nose-down.)
        var s = Vec3.unitX - g * Vec3.unitX.dot(g)
        if s.length < 0.3 {
            // Phone held on its side (right edge straight down/up): fall back.
            s = Vec3.unitZ.cross(g)
            if s.length < 0.2 { s = Vec3.unitX }
        }
        side = s.normalized
        var u = side.cross(Vec3.unitZ)
        if u.length < 0.2 { u = Vec3(0, -1, 0) }
        up = u.normalized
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

    /// d(roll)/dt in deg/s, straight from the gyro (no differentiation noise).
    /// `rotationRate` is the device rotation rate in rad/s (device axes).
    func rollRate(_ gravity: Vec3, rotationRate w: Vec3) -> Double {
        let g = gravity.normalized
        // A world-fixed vector seen from the rotating device: dg/dt = g x w.
        let s = g.dot(side)
        let c = max(sqrt(max(1 - s * s, 0)), 0.15)
        return deg(g.cross(w).dot(side) / c)
    }

    /// d(pitch)/dt in deg/s from the gyro. Same sign as `pitch`.
    func pitchRate(_ gravity: Vec3, rotationRate w: Vec3) -> Double {
        let g = gravity.normalized
        let s = g.dot(up)
        let c = max(sqrt(max(1 - s * s, 0)), 0.15)
        return deg(g.cross(w).dot(up) / c)
    }
}

// MARK: - 1€ filter

/// One Euro filter (Casiez et al. 2012) on a vector: heavy smoothing when the
/// signal is still (kills jitter), almost none when it moves fast (no lag).
struct OneEuroVec {
    /// Hz, cutoff when the signal is not moving.
    var minCutoff: Double
    /// Extra Hz of cutoff per unit/s of speed.
    var beta: Double
    /// Hz, cutoff of the speed estimate.
    var dCutoff: Double

    private var x: Vec3?
    private var dx = Vec3.zero

    init(minCutoff: Double, beta: Double, dCutoff: Double = 8) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.dCutoff = dCutoff
    }

    private static func alpha(_ cutoff: Double, _ dt: Double) -> Double {
        let tau = 1 / (2 * .pi * cutoff)
        return dt / (dt + tau)
    }

    mutating func reset(_ v: Vec3? = nil) {
        x = v
        dx = .zero
    }

    mutating func filter(_ v: Vec3, dt: Double) -> Vec3 {
        guard let prev = x, dt > 0 else {
            x = v
            return v
        }
        let rawD = (v - prev) * (1 / dt)
        dx += (rawD - dx) * Self.alpha(dCutoff, dt)
        let cutoff = minCutoff + beta * dx.length
        let out = prev + (v - prev) * Self.alpha(cutoff, dt)
        x = out
        return out
    }
}

// MARK: - Tilt tracker

/// Clean, low-latency steering tilt with slow automatic re-centering.
///
/// * Gravity is 1€-filtered (no jitter when still, no lag when moving) and then
///   predicted `leadTime` seconds ahead with the gyro, which cancels sensor and
///   render latency so steering feels like it reacts the instant you tilt.
/// * `roll` / `pitch` are measured against a calibrated neutral. While you ride
///   roughly level and steady, the neutral creeps toward how you are holding
///   the phone (hand drift), but it freezes as soon as you lean into a carve,
///   so it never fights an intentional turn.
/// * Rates come straight from the gyro (deg/s), not from differentiating angles.
///
/// Use `TiltTracker(smoothing: false)` if you feed it gravity that has already
/// been processed (e.g. `MotionInput.Frame.gravity`).
struct TiltTracker {
    // Tunables
    /// Seconds of gyro prediction applied to gravity.
    var leadTime = 0.03
    /// Recentering time constants (s) while level and steady.
    var recenterTimeRoll = 4.0
    var recenterTimePitch = 7.0
    /// Recentering fades out completely beyond these deviations (deg).
    var recenterRollLimit = 6.0
    var recenterPitchLimit = 8.0
    /// ...and while turning the phone faster than this (deg/s).
    var recenterRateLimit = 30.0
    /// Max bias the auto-recenter may build up before it stops (deg).
    var maxBias = 25.0
    /// Low-pass on the gyro-derived rates, Hz.
    var rateCutoff = 20.0

    let smoothing: Bool
    private var filter = OneEuroVec(minCutoff: 3.0, beta: 6.0)

    // Outputs
    private(set) var frame = TiltFrame(gravity: Vec3(0, -0.7071, -0.7071))
    private(set) var isCalibrated = false
    /// Processed gravity (unit vector, device axes): filtered + gyro lead.
    private(set) var gravity = Vec3(0, -0.7071, -0.7071)
    /// Side tilt, deg, + = right edge dipped (same sign as `TiltFrame.roll`).
    private(set) var roll = 0.0
    /// Forward/back tilt, deg, - = top of the phone tipped away from you.
    private(set) var pitch = 0.0
    /// deg/s, same signs as roll / pitch.
    private(set) var rollRate = 0.0
    private(set) var pitchRate = 0.0
    /// Neutral offsets accumulated by auto-recenter, deg.
    private(set) var rollBias = 0.0
    private(set) var pitchBias = 0.0

    init(smoothing: Bool = true) {
        self.smoothing = smoothing
        if !smoothing { leadTime = 0 }
    }

    /// Makes the current (or given) gravity the new neutral.
    mutating func calibrate(_ g: Vec3? = nil) {
        let g = g ?? gravity
        frame = TiltFrame(gravity: g)
        rollBias = 0
        pitchBias = 0
        isCalibrated = true
        recompute(rotationRate: .zero)
    }

    /// Jumps straight to a gravity value (debug controls / simulator).
    mutating func reset(gravity g: Vec3) {
        let u = g.length > 0.1 ? g.normalized : Vec3(0, -0.7071, -0.7071)
        filter.reset(u)
        gravity = u
        if !isCalibrated { calibrate(u) }
        recompute(rotationRate: .zero)
    }

    /// `recenterWeight` 0...1 scales the auto-recenter (pass 0 while carving
    /// on purpose, in the air, on a rail...).
    mutating func update(gravity raw: Vec3, rotationRate w: Vec3, dt: Double, recenterWeight: Double = 1) {
        guard raw.length > 0.1 else { return }
        let dt = clamp(dt, 0.0005, 0.1)
        var g = raw.normalized
        if smoothing {
            g = filter.filter(g, dt: dt).normalized
        }
        if leadTime > 0 {
            // Rotate gravity forward by where the gyro says the phone is going.
            var lead = w * (-leadTime)
            let a = lead.length
            if a > 0.15 { lead = lead * (0.15 / a) }
            g = Quat(rotationVector: lead).rotate(g).normalized
        }
        gravity = g
        if !isCalibrated { calibrate(g) }

        let prevRollRate = rollRate, prevPitchRate = pitchRate
        recompute(rotationRate: w)
        let a = 1 - exp(-2 * .pi * rateCutoff * dt)
        rollRate = prevRollRate + (rollRate - prevRollRate) * a
        pitchRate = prevPitchRate + (pitchRate - prevPitchRate) * a

        // Auto-recenter: only while nearly level and steady.
        let wRate = 1 - tiltFade(recenterRateLimit * 0.5, recenterRateLimit, max(abs(rollRate), abs(pitchRate)))
        let wRoll = 1 - tiltFade(recenterRollLimit * 0.4, recenterRollLimit, abs(roll))
        let wPitch = 1 - tiltFade(recenterPitchLimit * 0.4, recenterPitchLimit, abs(pitch))
        let w0 = clamp(recenterWeight, 0, 1) * wRate * wRoll * wPitch
        if w0 > 0 {
            rollBias = clamp(rollBias + roll * w0 * dt / recenterTimeRoll, -maxBias, maxBias)
            pitchBias = clamp(pitchBias + pitch * w0 * dt / recenterTimePitch, -maxBias, maxBias)
            roll = frame.roll(gravity) - rollBias
            pitch = frame.pitch(gravity) - pitchBias
        }
    }

    private mutating func recompute(rotationRate w: Vec3) {
        roll = frame.roll(gravity) - rollBias
        pitch = frame.pitch(gravity) - pitchBias
        rollRate = frame.rollRate(gravity, rotationRate: w)
        pitchRate = frame.pitchRate(gravity, rotationRate: w)
    }
}

@inline(__always) fileprivate func tiltFade(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = clamp((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)
}

// MARK: - Quaternion

/// Minimal unit quaternion for integrating gyro rates.
struct Quat: Equatable {
    var w: Double
    var x: Double
    var y: Double
    var z: Double

    static let identity = Quat(w: 1, x: 0, y: 0, z: 0)

    init(w: Double, x: Double, y: Double, z: Double) {
        self.w = w
        self.x = x
        self.y = y
        self.z = z
    }

    /// Rotation of |v| radians about v.
    init(rotationVector v: Vec3) {
        let a = v.length
        if a < 1e-12 {
            self = Quat(w: 1, x: v.x * 0.5, y: v.y * 0.5, z: v.z * 0.5).normalized
            return
        }
        let s = sin(a / 2) / a
        self.init(w: cos(a / 2), x: v.x * s, y: v.y * s, z: v.z * s)
    }

    static func * (a: Quat, b: Quat) -> Quat {
        Quat(w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
             x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
             y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
             z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w)
    }

    var conjugate: Quat { Quat(w: w, x: -x, y: -y, z: -z) }

    var normalized: Quat {
        let l = sqrt(w * w + x * x + y * y + z * z)
        return l > 1e-12 ? Quat(w: w / l, x: x / l, y: y / l, z: z / l) : .identity
    }

    /// Rotates a vector by this quaternion.
    func rotate(_ v: Vec3) -> Vec3 {
        let u = Vec3(x, y, z)
        let t = u.cross(v) * 2
        return v + t * w + u.cross(t)
    }

    /// Rotation angle in radians (0...pi).
    var angle: Double { 2 * acos(clamp(abs(w), 0, 1)) }
}
