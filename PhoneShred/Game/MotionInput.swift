import CoreMotion
import Foundation

/// Wraps CoreMotion. Samples arrive at 100 Hz on a background queue and are
/// fed to the GestureDetector; the game reads a snapshot once per frame.
final class MotionInput {
    static let shared = MotionInput()

    struct Frame {
        var gravity: Vec3
        var yawSinceLift: Double
        var inFreefall: Bool
        var events: [GestureEvent]
        var liftStrength: Double
        var tossLive: TossRotation?
        var rotationRate: Vec3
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
        return Frame(
            gravity: detector.gravity,
            yawSinceLift: detector.yawSinceLift,
            inFreefall: detector.inFreefall,
            events: detector.drainEvents(),
            liftStrength: detector.liftStrength,
            tossLive: detector.tossLive,
            rotationRate: detector.rotationRate
        )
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
