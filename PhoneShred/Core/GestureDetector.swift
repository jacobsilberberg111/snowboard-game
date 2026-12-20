import Foundation

/// Net rotation of the phone during a toss, in degrees, around the phone's own axes.
/// Device axes (portrait): x = right edge, y = top of phone, z = out of the screen.
struct TossRotation: Equatable {
    var x: Double = 0   // nose-over-tail (flips)
    var y: Double = 0   // barrel roll along the long edge (wildcat / tamedog)
    var z: Double = 0   // flat frisbee spin (180 / 360 / 540 ...)
}

enum GestureEvent: Equatable {
    /// Sharp upward jolt while holding the phone = ollie / pop.
    case lift
    /// Phone left the hand (free fall detected).
    case tossStart
    /// Phone caught again. Includes how far it rotated and how long it flew.
    case tossCatch(TossRotation, airTime: Double)
    /// Free fall was too short to count (a bump, a fumble).
    case tossCancel
}

/// One motion sample, values in g (accel) and rad/s (rotation), device frame.
struct MotionSample {
    var timestamp: Double
    var gravity: Vec3
    var userAcceleration: Vec3
    var rotationRate: Vec3
}

/// Turns raw 100 Hz motion samples into game gestures.
///
/// The key trick: while the phone is flying, the accelerometer reads ~0 g
/// (free fall), which is a very clean signal. The gyro keeps working the whole
/// time, so integrating it during free fall gives the spin/flip amounts.
final class GestureDetector {
    // Tunables
    var liftThreshold = 0.85          // g of upward user acceleration
    var liftCooldown = 0.45           // s
    var freefallThreshold = 0.35      // g of total acceleration
    var freefallConfirmTime = 0.05    // s below threshold before we call it a toss
    var catchThreshold = 0.6          // g of total acceleration
    var catchConfirmTime = 0.06       // s of "stopped spinning and held"
    var spinStartRate = 6.0           // rad/s (~345°/s) = a flick, not a carve
    var spinConfirmTime = 0.03        // s
    var spinEndRate = 2.0             // rad/s, below this the spin has stopped
    var sensorOffset = 0.05           // m, accelerometer distance from spin axis (rough)
    var minTossTime = 0.12            // s, shorter = cancelled
    var maxTossTime = 3.0             // s, longer = timeout (counted as a catch)
    var preReleaseWindow = 0.12       // s of rotation before detection that still counts

    // Outputs
    private(set) var gravity = Vec3(0, -0.7, -0.7)
    /// True while a toss is in progress (phone flying and/or spinning).
    private(set) var inFreefall = false
    /// Degrees rotated around the screen normal since the last `lift` event.
    private(set) var yawSinceLift: Double = 0
    /// 0...1 strength of the most recent lift (stub: 1). Input agent fills this in.
    private(set) var liftStrength: Double = 1
    /// Rotation accumulated so far in the current toss, nil when not tossing.
    private(set) var tossLive: TossRotation?
    /// Latest raw rotation rate, rad/s.
    private(set) var rotationRate = Vec3.zero

    private var events: [GestureEvent] = []
    private var lastTimestamp: Double?
    private var lastLiftTime = -10.0
    private var freefallCandidateTime = 0.0
    private var catchCandidateTime = 0.0
    private var spinCandidateTime = 0.0
    private var tossTime = 0.0
    private var tossRotation = TossRotation()
    /// Recent (dt, rotationRate) samples for the pre-release window.
    private var history: [(dt: Double, rate: Vec3)] = []

    func feed(_ s: MotionSample) {
        let dt: Double
        if let last = lastTimestamp {
            dt = clamp(s.timestamp - last, 0, 0.05)
        } else {
            dt = 0.01
        }
        lastTimestamp = s.timestamp

        gravity = s.gravity
        let gUnit = s.gravity.normalized
        // Raw accelerometer = gravity + user acceleration. ~0 when flying.
        let totalAccel = (s.gravity + s.userAcceleration).length
        // Upward acceleration: gravity points down, so "up" is the opposite of it.
        let upAccel = -s.userAcceleration.dot(gUnit)

        yawSinceLift += deg(s.rotationRate.z * dt)

        history.append((dt, s.rotationRate))
        var span = history.reduce(0) { $0 + $1.dt }
        while span > preReleaseWindow, history.count > 1 {
            span -= history.removeFirst().dt
        }

        // While spinning, the accelerometer (a few cm off the phone's centre) feels
        // centripetal acceleration, so a spinning phone never reads ~0 g. Estimate it
        // and allow for it, otherwise fast spins never count as "in the air".
        let spinRate = s.rotationRate.length
        let centripetal = spinRate * spinRate * sensorOffset / 9.81
        let flying = totalAccel < freefallThreshold + centripetal

        if inFreefall {
            tossTime += dt
            tossRotation.x += deg(s.rotationRate.x * dt)
            tossRotation.y += deg(s.rotationRate.y * dt)
            tossRotation.z += deg(s.rotationRate.z * dt)

            // Caught = stopped rotating AND not weightless any more.
            if spinRate < spinEndRate && totalAccel > catchThreshold {
                catchCandidateTime += dt
            } else {
                catchCandidateTime = 0
            }

            if catchCandidateTime >= catchConfirmTime || tossTime >= maxTossTime {
                inFreefall = false
                freefallCandidateTime = 0
                spinCandidateTime = 0
                catchCandidateTime = 0
                let turned = max(abs(tossRotation.x), abs(tossRotation.y), abs(tossRotation.z))
                if tossTime < minTossTime && turned < 60 {
                    events.append(.tossCancel)
                } else {
                    events.append(.tossCatch(tossRotation, airTime: tossTime))
                }
            }
            return
        }

        // Not in a toss: start one on free fall OR on a fast spin/flip flick.
        freefallCandidateTime = flying ? freefallCandidateTime + dt : 0
        spinCandidateTime = spinRate > spinStartRate ? spinCandidateTime + dt : 0
        if freefallCandidateTime >= freefallConfirmTime || spinCandidateTime >= spinConfirmTime {
            inFreefall = true
            tossTime = max(freefallCandidateTime, spinCandidateTime)
            catchCandidateTime = 0
            // Count the flick that happened just before we noticed.
            var r = TossRotation()
            for h in history {
                r.x += deg(h.rate.x * h.dt)
                r.y += deg(h.rate.y * h.dt)
                r.z += deg(h.rate.z * h.dt)
            }
            tossRotation = r
            events.append(.tossStart)
            return
        }

        // Lift / ollie.
        if upAccel > liftThreshold && s.timestamp - lastLiftTime > liftCooldown {
            lastLiftTime = s.timestamp
            yawSinceLift = 0
            events.append(.lift)
        }
    }

    func drainEvents() -> [GestureEvent] {
        defer { events.removeAll() }
        return events
    }

    // MARK: Debug / simulator injection

    func inject(_ event: GestureEvent) {
        if event == .lift { yawSinceLift = 0 }
        events.append(event)
    }

    func setDebugGravity(_ g: Vec3) { gravity = g }

    func addDebugYaw(_ degrees: Double) { yawSinceLift += degrees }
}
