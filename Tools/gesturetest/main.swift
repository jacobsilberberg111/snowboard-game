import Foundation

// Gesture detector harness: synthetic but physically consistent IMU streams.
//
// The synthesizer moves a rigid phone through the world (attitude from body
// rates, centre-of-mass acceleration from a script or free fall) and produces
// what CoreMotion would report: gravity (attitude-derived), userAcceleration
// (accelerometer minus gravity, including centripetal/tangential terms of a
// sensor that sits a few cm off the rotation centre) and rotationRate.
// CoreMotion convention: raw accelerometer = gravity + userAcceleration, reads
// (0,0,-1) g lying face up and 0 in free fall.

var failures = 0
var passes = 0
func check(_ c: Bool, _ msg: String) {
    print(c ? "PASS" : "FAIL", msg)
    if c { passes += 1 } else { failures += 1 }
}

// MARK: - Synthesizer

let G = 9.81
let worldDown = Vec3(0, 0, -1)

struct Rng {
    var r = SeededRandom(seed: 7)
    mutating func gauss() -> Double {
        let u1 = max(r.unit(), 1e-12), u2 = r.unit()
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }
    mutating func vec(_ s: Double) -> Vec3 { Vec3(gauss() * s, gauss() * s, gauss() * s) }
}

final class Phone {
    var q: Quat               // device -> world
    var t = 0.0
    var offset = Vec3(0.01, 0.02, 0.0)   // accelerometer position from rotation centre, m (body)
    var omega = Vec3.zero
    var rng = Rng()
    var gyroNoise = 0.01      // rad/s
    var accNoise = 0.01       // g
    let detector = GestureDetector()
    var events: [(t: Double, e: GestureEvent)] = []
    var liveSeen: [TossRotation] = []
    var inFreefallSeen = false
    var strengthAtLift = 0.0
    // Torque-free flight inertia (phone 147 x 71 x 8 mm, kg m^2 scaled)
    let inertia = Vec3(0.147 * 0.147 + 0.008 * 0.008, 0.071 * 0.071 + 0.008 * 0.008, 0.147 * 0.147 + 0.071 * 0.071)

    /// Portrait, screen up, top raised by `pitch` degrees.
    let startPitch: Double

    init(pitch: Double = 45) {
        startPitch = pitch
        q = Quat(rotationVector: Vec3(rad(pitch), 0, 0))
    }

    var gravityDevice: Vec3 { q.conjugate.rotate(worldDown) }

    /// Advance `duration` s. `omega(t)` body rate rad/s (nil = keep / torque-free),
    /// `accel(t)` world CoM acceleration m/s^2 (nil = free fall).
    func run(_ duration: Double,
             omega omegaFn: ((Double) -> Vec3)? = nil,
             accel: ((Double) -> Vec3)? = { _ in .zero },
             torqueFree: Bool = false,
             extraUA: ((Double) -> Vec3)? = nil) {
        let sub = 10
        let n = Int((duration * 100).rounded())
        let phaseStart = t
        for _ in 0..<n {
            var prevOmega = omega
            var alpha = Vec3.zero
            var lt = t - phaseStart
            for _ in 0..<sub {
                let h = 0.01 / Double(sub)
                if let f = omegaFn {
                    omega = f(lt)
                } else if torqueFree {
                    // Euler's equations: I w' = (I w) x w
                    let I = inertia
                    let L = Vec3(I.x * omega.x, I.y * omega.y, I.z * omega.z)
                    let c = L.cross(omega)
                    omega += Vec3(c.x / I.x, c.y / I.y, c.z / I.z) * h
                }
                alpha = (omega - prevOmega) * (1 / h)
                prevOmega = omega
                q = (q * Quat(rotationVector: omega * h)).normalized
                lt += h
            }
            t += 0.01
            let localT = t - phaseStart
            // Sensor acceleration (world) = CoM accel + rotation terms.
            let aCom = accel?(localT) ?? (worldDown * G)
            let rot = omega.cross(omega.cross(offset)) + alpha.cross(offset)
            let aSensor = aCom + q.rotate(rot)
            // CoreMotion raw accel in g: gravity - kinematic acceleration.
            let raw = q.conjugate.rotate((worldDown * G - aSensor) * (1 / G))
            let grav = gravityDevice
            var ua = raw - grav + rng.vec(accNoise)
            if let e = extraUA { ua += e(localT) }
            let sample = MotionSample(timestamp: t, gravity: grav, userAcceleration: ua,
                                      rotationRate: omega + rng.vec(gyroNoise))
            detector.feed(sample)
            for e in detector.drainEvents() {
                events.append((t, e))
                if e == .lift { strengthAtLift = detector.liftStrength }
            }
            if let l = detector.tossLive { liveSeen.append(l) }
            if detector.inFreefall { inFreefallSeen = true }
        }
    }

    func hold(_ d: Double) { run(d, omega: { _ in .zero }) }

    var kinds: [String] {
        events.map {
            switch $0.e {
            case .lift: return "lift"
            case .tossStart: return "start"
            case .tossCatch: return "catch"
            case .tossCancel: return "cancel"
            }
        }
    }

    var catchResult: (TossRotation, Double)? {
        for e in events { if case .tossCatch(let r, let a) = e.e { return (r, a) } }
        return nil
    }

    func time(of kind: String) -> Double? {
        for (i, k) in kinds.enumerated() where k == kind { return events[i].t }
        return nil
    }
}

func fmt(_ r: TossRotation) -> String {
    String(format: "(x %.0f, y %.0f, z %.0f)", r.x, r.y, r.z)
}

/// Smooth 0->1->0 bump over [0, d].
func bump(_ t: Double, _ d: Double) -> Double {
    guard t >= 0, t <= d else { return 0 }
    return sin(.pi * t / d)
}

/// Trapezoid rate profile: ramp up over `up`, hold, ramp down over `down`;
/// returns the hold duration so the total angle equals `angle` (rad).
func holdTime(angle: Double, rate: Double, up: Double, down: Double) -> Double {
    max(0, angle / rate - (up + down) / 2)
}

/// Throw (in hand, spinning up) -> free flight -> catch. Rate profile along `axis`.
func tossTrick(_ p: Phone, axis: Vec3, degrees: Double, rate: Double,
               throwTime: Double = 0.1, catchDecay: Double = 0.04,
               torqueFree: Bool = false, wobble: Bool = false) {
    let a = axis.normalized
    let total = rad(degrees)
    let flight = holdTime(angle: total, rate: rate, up: throwTime, down: catchDecay)
    // Throw: accelerate up while spinning up.
    p.run(throwTime, omega: { t in a * (rate * t / throwTime) },
          accel: { t in Vec3(0, 0, 1) * (G * 1.6 * bump(t, throwTime) * 1.5) })
    // Flight.
    if torqueFree {
        p.run(flight, omega: nil, accel: nil, torqueFree: true)
    } else {
        p.run(flight, omega: { _ in a * rate }, accel: nil)
    }
    // Catch: the hand stops it, big jolt.
    let wEnd = p.omega
    p.run(catchDecay, omega: { t in wEnd * max(0, 1 - t / catchDecay) },
          accel: { t in Vec3(0, 0, 1) * (G * 2.2 * bump(t, catchDecay * 1.5)) })
    if wobble {
        // Sloppy: the phone rattles in the hand, rocking across axes.
        p.run(0.35, omega: { t in
            let e = exp(-t / 0.12)
            return Vec3(4.5 * sin(2 * .pi * 7 * t), 3.5 * sin(2 * .pi * 5 * t + 1), 1.5 * sin(2 * .pi * 9 * t)) * e
        }, accel: { t in Vec3(0.3 * sin(40 * t), 0.2, 1) * (G * 0.8 * exp(-t / 0.08)) })
    }
    p.hold(0.4)
}

/// In-hand wrist spin: ramp up, hold, ramp down; never leaves the hand.
func inHand(_ p: Phone, axis: Vec3, degrees: Double, rate: Double, ramp: Double = 0.08) {
    let a = axis.normalized
    let hold = holdTime(angle: rad(degrees), rate: rate, up: ramp, down: ramp)
    p.run(ramp, omega: { t in a * (rate * t / ramp) })
    p.run(hold, omega: { _ in a * rate })
    p.run(ramp, omega: { t in a * (rate * (1 - t / ramp)) })
    p.hold(0.4)
}

func classify(_ r: TossRotation) -> TossTrick {
    TrickBook.classify(r, goofy: false, ridingSwitch: false)
}

func expectTrick(_ name: String, _ p: Phone, expect: (TossRotation) -> Bool, trick: String? = nil) {
    let k = p.kinds
    guard k == ["start", "catch"] || k == ["lift", "start", "catch"], let (r, air) = p.catchResult else {
        check(false, "\(name): events \(k)")
        return
    }
    let tr = classify(r)
    let lt = p.detector.lastToss
    let detail = String(format: "%@ air %.2fs raw %@ peak %.0f°/s ff %@ -> %@ %@", fmt(r), air,
                        lt.map { fmt($0.raw) } ?? "-", lt?.peakRate ?? 0,
                        (lt?.sawFreefall ?? false) ? "y" : "n", tr.name, "\(tr.quality)")
    var ok = expect(r) && tr.quality != .bail
    if let trick { ok = ok && tr.name == trick }
    check(ok, "\(name): \(detail)")
    check(!p.liveSeen.isEmpty && p.detector.tossLive == nil && !p.detector.inFreefall,
          "\(name): tossLive seen \(p.liveSeen.count) samples, cleared after catch")
}

// MARK: - Toss tests

// 1. Clean 360 flatspin with free fall.
do {
    let p = Phone()
    p.hold(0.5)
    tossTrick(p, axis: .unitZ, degrees: 360, rate: 15)
    expectTrick("flatspin 360 free fall", p, expect: { abs($0.z - 360) < 30 && $0.x == 0 && $0.y == 0 }, trick: "Frontside 360")
    if let ts = p.time(of: "start") {
        check(ts - 0.5 < 0.15, String(format: "flatspin tossStart latency %.0f ms after throw start", (ts - 0.5) * 1000))
    }
    // tossLive is monotonic-ish and ends near the result.
    let zs = p.liveSeen.map { $0.z }
    check(zs.last.map { abs($0 - 360) < 40 } ?? false && zs.first.map { $0 < 200 } ?? false,
          String(format: "flatspin tossLive %.0f -> %.0f", zs.first ?? 0, zs.last ?? 0))
}

// 2. 360 flatspin in hand (no free fall, centripetal ~0.3-0.5 g).
do {
    let p = Phone()
    p.offset = Vec3(0, 0.035, 0)
    p.hold(0.5)
    inHand(p, axis: .unitZ, degrees: 360, rate: 11)
    expectTrick("flatspin 360 in hand", p, expect: { abs($0.z - 360) < 35 }, trick: "Frontside 360")
}

// 2b. Hand spin in place, slower, clockwise (negative z), phone held flatter.
do {
    let p = Phone(pitch: 20)
    p.offset = Vec3(0.0, 0.02, 0)
    p.hold(0.5)
    inHand(p, axis: Vec3(0, 0, -1), degrees: 360, rate: 7.5, ramp: 0.12)
    expectTrick("hand spin in place -360", p, expect: { abs($0.z + 360) < 35 }, trick: "Backside 360")
}

// 2c. Partial toss: fast wrist 180 that never leaves the hand.
do {
    let p = Phone()
    p.hold(0.5)
    inHand(p, axis: .unitZ, degrees: 180, rate: 12, ramp: 0.05)
    expectTrick("wrist 180 in hand", p, expect: { abs($0.z - 180) < 30 }, trick: "Frontside 180")
}

// 2d. In-hand spin about the WORLD vertical with the phone pitched 45°.
do {
    let p = Phone(pitch: 45)
    p.hold(0.5)
    let up = -p.gravityDevice
    inHand(p, axis: up, degrees: 360, rate: 11)
    expectTrick("spin about world vertical (pitched phone)", p, expect: { abs($0.z - 360) < 35 && $0.y == 0 }, trick: "Frontside 360")
}

// 3. Backflip (+x) with free fall.
do {
    let p = Phone()
    p.hold(0.5)
    tossTrick(p, axis: .unitX, degrees: 360, rate: 14)
    expectTrick("backflip", p, expect: { abs($0.x - 360) < 40 && $0.z == 0 }, trick: "Backflip")
}

// 4. Kickflip-ish x 360, thrown 12° off axis, torque-free flight (the flip axis
//    is the phone's unstable intermediate axis, so it wobbles/precesses).
do {
    let p = Phone()
    p.hold(0.5)
    let axis = Vec3(-1, 0.12, 0.18)
    tossTrick(p, axis: axis, degrees: 360, rate: 14, torqueFree: true)
    expectTrick("kickflip-ish frontflip, off-axis, torque-free", p, expect: { abs(abs($0.x) - 360) < 50 && $0.x < 0 }, trick: "Frontflip")
}

// 4b. Barrel roll (y) 360.
do {
    let p = Phone()
    p.hold(0.5)
    tossTrick(p, axis: .unitY, degrees: 360, rate: 15)
    expectTrick("barrel roll", p, expect: { abs($0.y - 360) < 40 })
}

// 5. 540 + flip combo (constant body rate about a tilted axis).
do {
    let p = Phone()
    p.hold(0.5)
    tossTrick(p, axis: Vec3(360, 0, 540), degrees: sqrt(360 * 360 + 540 * 540), rate: 18)
    expectTrick("540 + backflip combo", p, expect: { abs($0.z - 540) < 45 && abs($0.x - 360) < 45 })
}

// 6. Sloppy catch with wobble.
do {
    let p = Phone()
    p.hold(0.5)
    tossTrick(p, axis: Vec3(0.08, -0.1, 1), degrees: 360, rate: 16, catchDecay: 0.07, wobble: true)
    expectTrick("sloppy catch with wobble", p, expect: { abs($0.z - 360) < 45 }, trick: "Frontside 360")
}

// 7. Big 720 flatspin with free fall.
do {
    let p = Phone()
    p.hold(0.5)
    tossTrick(p, axis: Vec3(0, 0, -1), degrees: 720, rate: 22)
    expectTrick("backside 720", p, expect: { abs($0.z + 720) < 45 }, trick: "Backside 720")
}

// MARK: - Things that must NOT trigger

// 8. Aggressive carving: fast edge-to-edge rolls, twist, lateral jerks, noise.
do {
    let p = Phone()
    p.offset = Vec3(0, 0.0, 0.025)
    p.hold(0.5)
    p.run(5, omega: { t in
        // Roll angle profile: square-ish wave +-40° at 1.1 Hz -> peak rate ~7 rad/s.
        let f = 1.1
        let rollRate = 7.0 * pow(abs(sin(2 * .pi * f * t)), 3) * (cos(2 * .pi * f * t / 2) >= 0 ? 1 : -1)
        return Vec3(0.8 * sin(2 * .pi * 0.7 * t), rollRate, 2.0 * sin(2 * .pi * f * t))
    }, accel: { t in
        Vec3(G * 0.6 * sin(2 * .pi * 1.1 * t), G * 0.15 * sin(9 * t), G * 0.25 * sin(2 * .pi * 2.2 * t))
    })
    p.hold(0.3)
    check(p.events.isEmpty, "aggressive carving -> no events \(p.kinds)")
}

// 8b. Steering-wheel style carving (phone near vertical, twist about z, +-50°).
do {
    let p = Phone(pitch: 75)
    p.hold(0.5)
    // +-50° swings at 1 Hz -> peak 5.5 rad/s, 100° per swing.
    p.run(4, omega: { t in Vec3(0, 0, 5.5 * sin(2 * .pi * 1.0 * t)) },
          accel: { t in Vec3(G * 0.4 * sin(2 * .pi * t), 0, G * 0.2 * sin(2 * .pi * 2 * t)) })
    p.hold(0.3)
    check(p.events.isEmpty, "steering-wheel carving -> no events \(p.kinds)")
}

// 9. Bumps: taps (single-sample spikes), bus bounce, lateral knock.
do {
    let p = Phone()
    p.hold(0.5)
    var r = SeededRandom(seed: 99)
    var spikes: [Int: Vec3] = [:]
    for i in stride(from: 10, to: 300, by: 37) {
        spikes[i] = Vec3(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1)).normalized * 2.0
    }
    p.run(3, accel: { t in Vec3(0, 0, G * 0.35 * sin(2 * .pi * 3 * t)) }, extraUA: { t in
        spikes[Int((t * 100).rounded())] ?? .zero
    })
    p.run(0.04, accel: { _ in Vec3(G * 1.0, 0, 0) })   // knock from the side
    p.hold(0.5)
    check(p.events.isEmpty, "bumps -> no events \(p.kinds)")
}

// 10. Real ollie flick: pop up ~7 cm in 0.14 s with a nose-up wrist flick.
func ollie(height: Double, duration: Double, flick: Double) -> Phone {
    let p = Phone()
    p.offset = Vec3(0, 0.06, 0)   // wrist behind the phone
    p.hold(0.5)
    // Min-jerk vertical: a(t) = h * (60 s - 180 s^2 + 120 s^3) / T^2 (s = t/T)
    p.run(duration, omega: { t in Vec3(flick * sin(2 * .pi * t / duration), 0, 0) },
          accel: { t in
              let s = t / duration
              return Vec3(0, 0, height * (60 * s - 180 * s * s + 120 * s * s * s) / (duration * duration))
          })
    p.hold(0.5)
    return p
}
do {
    let p = ollie(height: 0.07, duration: 0.14, flick: 5)
    let lt = p.time(of: "lift")
    check(p.kinds == ["lift"], "ollie flick -> \(p.kinds)")
    check(lt.map { $0 - 0.5 <= 0.045 } ?? false, String(format: "ollie fires on the rising edge: %.0f ms after motion start", ((lt ?? 9) - 0.5) * 1000))
    check(p.detector.liftStrength > 0.6, String(format: "strong ollie strength %.2f (peak %.2f g)", p.detector.liftStrength, p.detector.lastLiftPeak))
    let soft = ollie(height: 0.04, duration: 0.17, flick: 3)
    check(soft.kinds == ["lift"] && soft.detector.liftStrength < p.detector.liftStrength,
          String(format: "soft ollie -> %@ strength %.2f", "\(soft.kinds)", soft.detector.liftStrength))
}

// 11. Slow pickup: lift the phone 35 cm over 0.7 s while tilting it 40°.
do {
    let p = Phone(pitch: 10)
    p.hold(0.5)
    let T = 0.7, h = 0.35
    p.run(T, omega: { t in Vec3(rad(40) / T * (1 - cos(2 * .pi * t / T)), 0, 0) },
          accel: { t in
              let s = t / T
              return Vec3(0, 0, h * (60 * s - 180 * s * s + 120 * s * s * s) / (T * T))
          })
    p.hold(0.5)
    check(p.events.isEmpty, "slow pickup -> no events \(p.kinds)")
}

// 12. Ollie flick deceleration must not turn into a toss.
do {
    let p = ollie(height: 0.10, duration: 0.12, flick: 6)
    check(!p.kinds.contains("catch") && !p.kinds.contains("start") || p.kinds.contains("cancel"),
          "hard ollie flick -> no toss \(p.kinds)")
}

// 12b. Wristy ollie: big nose-up flick (10 rad/s) with the pop.
do {
    let p = ollie(height: 0.09, duration: 0.13, flick: 10)
    check(p.kinds == ["lift"], "wristy ollie (10 rad/s nose flick) -> \(p.kinds)")
}

// 13. Grind yaw: rotate the phone 90° flat after an ollie -> yawSinceLift ~90.
do {
    let p = ollie(height: 0.07, duration: 0.14, flick: 4)
    p.run(0.35, omega: { t in Vec3(0, 0, rad(90) / 0.35 * (1 - cos(2 * .pi * t / 0.35))) })
    p.hold(0.2)
    check(abs(p.detector.yawSinceLift - 90) < 10, String(format: "slide yaw after lift %.0f°", p.detector.yawSinceLift))
}


// MARK: - Robustness sweeps (randomised, deterministic seeds)

func expectedName(kind: Int, degrees: Double, sign: Double) -> String {
    switch kind {
    case 0: return "\(sign > 0 ? "Frontside" : "Backside") \(Int(degrees))"
    case 1: return sign > 0 ? "Backflip" : "Frontflip"
    default: return sign > 0 ? "Tamedog" : "Wildcat"
    }
}

do {
    var r = SeededRandom(seed: 2024)
    var ok = 0, total = 0
    var misses: [String] = []
    for i in 0..<60 {
        let kind = i % 3
        let sign: Double = r.unit() < 0.5 ? -1 : 1
        let degrees: Double = kind == 0 ? [180, 360, 360, 540, 720][Int(r.unit() * 5)] : 360
        var axis = kind == 0 ? Vec3.unitZ : (kind == 1 ? Vec3.unitX : Vec3.unitY)
        // Off-axis throw up to ~15°.
        let tilt = rad(r.range(0, 15)), az = r.range(0, 2 * .pi)
        var perp = axis.cross(Vec3(0.3, 0.5, 0.8)).normalized
        perp = Quat(rotationVector: axis * az).rotate(perp)
        axis = (axis * cos(tilt) + perp * sin(tilt)) * sign
        let rate = max(r.range(9, 20), degrees >= 540 ? 17 : 0)
        let p = Phone(pitch: r.range(15, 60))
        p.offset = Vec3(r.range(-0.03, 0.03), r.range(-0.03, 0.03), r.range(-0.005, 0.005))
        p.hold(0.5)
        let inHandSpin = kind == 0 && degrees <= 360 && r.unit() < 0.4
        if inHandSpin {
            inHand(p, axis: axis, degrees: degrees, rate: min(rate, 13), ramp: r.range(0.04, 0.12))
        } else {
            tossTrick(p, axis: axis, degrees: degrees, rate: rate,
                      throwTime: r.range(0.07, 0.14), catchDecay: r.range(0.03, 0.08),
                      torqueFree: r.unit() < 0.5, wobble: r.unit() < 0.5)
        }
        total += 1
        let want = expectedName(kind: kind, degrees: degrees, sign: sign)
        if let (rot, _) = p.catchResult, p.kinds.filter({ $0 != "lift" }) == ["start", "catch"] {
            let tr = classify(rot)
            if tr.name == want && tr.quality != .bail { ok += 1 } else {
                let lt = p.detector.lastToss
                misses.append("\(want)\(inHandSpin ? " in-hand" : "") pitch \(Int(p.startPitch)) -> \(tr.name) \(tr.quality) \(fmt(rot)) space \(lt.map { fmt($0.raw) } ?? "-") body \(lt.map { fmt($0.rawBody) } ?? "-")")
            }
        } else {
            misses.append("\(want)\(inHandSpin ? " in-hand" : "") -> events \(p.kinds)")
        }
    }
    for m in misses { print("   miss:", m) }
    check(ok == total, "random toss sweep: \(ok)/\(total) read as intended")
}

do {
    var r = SeededRandom(seed: 77)
    var falsePositives: [String] = []
    for i in 0..<30 {
        let p = Phone(pitch: r.range(15, 70))
        p.offset = Vec3(0, r.range(-0.03, 0.03), r.range(0, 0.03))
        p.hold(0.5)
        let amp = rad(r.range(15, 50)), f = r.range(0.6, 1.6), twist = rad(r.range(0, 20))
        let lat = r.range(0, 0.7), vert = r.range(0, 0.3), ph = r.range(0, 6)
        p.run(4, omega: { t in
            Vec3(rad(8) * 2 * .pi * 0.7 * cos(2 * .pi * 0.7 * t),
                 amp * 2 * .pi * f * cos(2 * .pi * f * t + ph),
                 twist * 2 * .pi * f * cos(2 * .pi * f * t))
        }, accel: { t in
            Vec3(G * lat * sin(2 * .pi * f * t), G * 0.1 * sin(7 * t), G * vert * sin(2 * .pi * 2 * f * t))
        })
        p.hold(0.3)
        if !p.events.isEmpty {
            let lt = p.detector.lastToss
            falsePositives.append("carve \(i) amp \(Int(deg(amp)))° f \(String(format: "%.1f", f)) pitch \(Int(p.startPitch)) -> \(p.kinds) last: space \(lt.map { fmt($0.raw) } ?? "-") bySpin \(lt?.startedBySpin ?? false)")
        }
    }
    for m in falsePositives { print("   fp:", m) }
    check(falsePositives.isEmpty, "random carving sweep: \(falsePositives.count) noisy sessions")
}

do {
    var r = SeededRandom(seed: 5)
    var good = 0
    var lines: [String] = []
    var strengths: [(Double, Double, Double)] = []
    for _ in 0..<20 {
        let h = r.range(0.03, 0.10), d = r.range(0.10, 0.20), fl = r.range(0, 6)
        let p = ollie(height: h, duration: d, flick: fl)
        let lt = p.time(of: "lift")
        let peakA = 5.77 * h / (d * d) / G
        strengths.append((peakA, p.strengthAtLift, p.detector.liftStrength))
        if p.kinds == ["lift"], let lt, lt - 0.5 <= 0.06 { good += 1 } else {
            lines.append(String(format: "h %.2f d %.2f flick %.1f (peak %.2f g) -> %@", h, d, fl, peakA, "\(p.kinds)"))
        }
    }
    for l in lines { print("   miss:", l) }
    check(lines.isEmpty, "random ollie sweep: \(good) single lifts within 60 ms, \(lines.count) misses")
    let sorted = strengths.sorted { $0.0 < $1.0 }
    print("   strength by peak accel (at event / refined):", sorted.map { String(format: "%.1fg->%.2f/%.2f", $0.0, $0.1, $0.2) }.joined(separator: " "))
    let worst = strengths.map { abs($0.1 - $0.2) }.max() ?? 0
    check(worst < 0.25, String(format: "lift strength at the event is within %.2f of the refined value", worst))
}

// MARK: - Tilt

do {
    // Gyro lead predicts gravity ahead during a steady roll.
    let p = Phone()
    p.hold(0.5)
    p.run(0.3, omega: { _ in Vec3(0, 2.0, 0) })
    let predicted = p.detector.gravity
    let rawNow = p.detector.rawGravity
    p.run(0.03, omega: { _ in Vec3(0, 2.0, 0) })
    let future = p.gravityDevice
    let errPred = deg(acos(clamp(predicted.normalized.dot(future), -1, 1)))
    let errRaw = deg(acos(clamp(rawNow.normalized.dot(future), -1, 1)))
    check(errPred < errRaw * 0.5, String(format: "lead: steering gravity %.1f° from +30ms truth vs raw %.1f°", errPred, errRaw))

    // Roll rate sign agrees with roll.
    let p2 = Phone()
    p2.hold(0.5)
    let r0 = p2.detector.tiltRoll
    p2.run(0.2, omega: { _ in Vec3(0, 1.5, 0) })
    let r1 = p2.detector.tiltRoll
    let rr = p2.detector.tiltRollRate
    check((r1 - r0) * rr > 0 && abs(rr - (r1 - r0) / 0.2) < 25,
          String(format: "roll %.1f -> %.1f, rollRate %.0f°/s", r0, r1, rr))

    // Hold a 15° carve for 3 s: neutral must not creep.
    let p3 = Phone()
    p3.gyroNoise = 0.003
    p3.hold(0.5)
    p3.run(0.15, omega: { _ in Vec3(0, rad(15) / 0.15, 0) })
    p3.hold(0.3)
    let carve0 = p3.detector.tiltRoll
    p3.hold(3)
    let carve1 = p3.detector.tiltRoll
    check(abs(carve1 - carve0) < 0.3 && abs(carve0) > 9, String(format: "held carve %.1f° -> %.1f° after 3 s", carve0, carve1))

    // Hand drifts 4° over 2 s then rides straight: neutral follows.
    let p4 = Phone()
    p4.gyroNoise = 0.003
    p4.hold(0.5)
    p4.run(2, omega: { _ in Vec3(0, rad(4) / 2, 0) })
    let d0 = p4.detector.tiltRoll
    p4.hold(8)
    let d1 = p4.detector.tiltRoll
    check(abs(d1) < 0.6 && abs(d0) > 1.5, String(format: "hand drift %.1f° -> %.1f° after 8 s riding straight", d0, d1))

    // Still phone with noise: steering gravity is steadier than raw.
    let p5 = Phone()
    p5.gyroNoise = 0.02
    p5.hold(0.5)
    var rolls: [Double] = []
    for _ in 0..<100 { p5.hold(0.01); rolls.append(p5.detector.tiltRoll) }
    let mean = rolls.reduce(0, +) / Double(rolls.count)
    let sd = sqrt(rolls.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(rolls.count))
    check(sd < 0.3, String(format: "still-phone roll jitter %.3f°", sd))
}

// MARK: - Calibration at an unusual pitch

do {
    let p = Phone(pitch: 70)
    p.hold(0.5)
    p.detector.calibrate()
    p.run(0.2, omega: { _ in Vec3(0, 0, rad(20) / 0.2) })   // twist toward the right at near-vertical
    check(abs(p.detector.tiltRoll) > 10, String(format: "near-vertical hold, 20° twist -> roll %.1f°", p.detector.tiltRoll))
}

print("\(passes) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
