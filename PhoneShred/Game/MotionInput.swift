import CoreMotion
import Foundation

/// Wraps CoreMotion. Samples arrive at 100 Hz on a background queue and are
/// fed to the GestureDetector; the game reads a snapshot once per frame.
final class MotionInput {
    static let shared = MotionInput()

    struct Frame {
        /// Steering gravity (unit, device axes): CoreMotion gravity, 1€-filtered
        /// and predicted ~30 ms ahead with the gyro. Drop-in for the old raw value.
        var gravity: Vec3
        var yawSinceLift: Double
        var inFreefall: Bool
        var events: [GestureEvent]
        /// 0...1 ollie power. Estimated on the rising edge when `.lift` fires and
        /// refined upward for ~0.12 s after, so it can be re-read on later frames.
        var liftStrength: Double
        /// Live rotation of the current toss (deg, snapped like the catch result).
        var tossLive: TossRotation?
        /// Raw device rotation rate, rad/s.
        var rotationRate: Vec3

        // Added by the input pass
        /// Gravity exactly as CoreMotion delivered it.
        var rawGravity: Vec3 = Vec3(0, -0.7071, -0.7071)
        /// Side tilt vs the auto-recentred neutral, deg (+ = right edge dipped,
        /// same sign as TiltFrame.roll; GameSim negates it for steering).
        var tiltRoll: Double = 0
        /// Forward/back tilt vs neutral, deg (- = top of phone tipped away).
        var tiltPitch: Double = 0
        /// Gyro-derived tilt rates, deg/s (same signs as tiltRoll / tiltPitch).
        var tiltRollRate: Double = 0
        var tiltPitchRate: Double = 0
        /// Live rotation rate along the current toss axis, deg/s (0 if none).
        var tossRate: Double = 0
        /// Telemetry of the most recent finished toss.
        var lastToss: TossTelemetry?
    }

    private let manager = CMMotionManager()
    private let detector = GestureDetector()
    private let lock = NSLock()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "motion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()

    /// False in the Simulator. The game then shows on-screen debug controls.
    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func start() {
        guard isAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 100.0
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let m = motion else { return }
            let sample = MotionSample(
                timestamp: m.timestamp,
                gravity: Vec3(m.gravity.x, m.gravity.y, m.gravity.z),
                userAcceleration: Vec3(m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z),
                rotationRate: Vec3(m.rotationRate.x, m.rotationRate.y, m.rotationRate.z)
            )
            self.lock.lock()
            self.detector.feed(sample)
            self.lock.unlock()
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }

    func read() -> Frame {
        lock.lock()
        defer { lock.unlock() }
        var f = Frame(
            gravity: detector.gravity,
            yawSinceLift: detector.yawSinceLift,
            inFreefall: detector.inFreefall,
            events: detector.drainEvents(),
            liftStrength: detector.liftStrength,
            tossLive: detector.tossLive,
            rotationRate: detector.rotationRate
        )
        f.rawGravity = detector.rawGravity
        f.tiltRoll = detector.tiltRoll
        f.tiltPitch = detector.tiltPitch
        f.tiltRollRate = detector.tiltRollRate
        f.tiltPitchRate = detector.tiltPitchRate
        f.tossRate = detector.tossRate
        f.lastToss = detector.lastToss
        return f
    }

    /// Makes the way the phone is held right now the neutral for tiltRoll/tiltPitch.
    /// Call when the run starts and when the player hits recenter.
    func recalibrate() {
        lock.lock()
        detector.calibrate()
        lock.unlock()
    }

    // MARK: Debug controls (Simulator)

    func debugInject(_ event: GestureEvent) {
        lock.lock()
        detector.inject(event)
        lock.unlock()
    }

    func debugSetTilt(roll degrees: Double) {
        let r = rad(degrees)
        lock.lock()
        detector.setDebugGravity(Vec3(-sin(r), -cos(r) * 0.7071, -cos(r) * 0.7071))
        lock.unlock()
    }

    func debugAddYaw(_ degrees: Double) {
        lock.lock()
        detector.addDebugYaw(degrees)
        lock.unlock()
    }
}
