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
    /// Phone left the hand (free fall detected) or started a fast trick rotation.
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

/// Debug / telemetry about the most recent finished toss.
struct TossTelemetry: Equatable {
    /// Rotation integrated in the phone's frame at the start of the toss, deg
    /// (x = flip, y = roll, z = spin). Exact for any fixed-axis rotation.
    var raw: TossRotation
    /// Rotation integrated per body axis, deg (what a naive gyro sum gives).
    var rawBody: TossRotation
    /// What was reported in `.tossCatch` (raw snapped to the intended axis).
    var reported: TossRotation
    /// Total rotation angle, deg (|raw|).
    var totalAngle: Double
    /// Unit rotation axis in the start frame.
    var axis: Vec3
    /// Peak rotation rate along the toss axis, deg/s.
    var peakRate: Double
    /// Seconds from the start of the rotation (incl. pre-release) to the catch.
    var duration: Double
    /// True if the phone actually left the hand (free fall seen).
    var sawFreefall: Bool
    /// What committed the toss.
    var startedBySpin: Bool
}

/// Turns raw 100 Hz motion samples into game gestures.
///
/// * Lift (ollie): a sharp, mostly vertical acceleration onset. Fires on the
///   rising edge (2 samples over threshold), sign-agnostic, with the threshold
///   raised while the phone is being rolled (carving) so carves don't pop.
/// * Toss: committed either by free fall (accelerometer ~0 g, compensated for
///   the centripetal reading of a spinning phone) or by a fast rotation that has
///   already turned far enough that it can't be a carve. Rotation is integrated
///   with quaternions from where the flick actually started (adaptive
///   pre-release window), accumulated in the phone's start frame (so a wobbly or
///   precessing flip still counts as one clean flip), then snapped to the
///   intended axis. The catch is when the rotation along the toss axis stops and
///   the phone is supported again; that also covers in-hand wrist spins.
final class GestureDetector {
    // MARK: Tunables

    // Lift
    var liftThreshold = 0.55          // g of vertical user acceleration
    var liftRollPenalty = 0.10        // extra g per rad/s of roll (y) rotation
    var liftSpinPenalty = 0.05        // extra g per rad/s of spin (z) rotation
    var liftOnsetMax = 0.25           // g, signal must have been below this...
    var liftOnsetWindow = 0.15        // ...within this many seconds (sharp onset)
    var liftDominance = 1.1           // vertical must beat lateral by this factor
    var liftCooldown = 0.45           // s
    var liftRefineTime = 0.12         // s after the lift that liftStrength keeps refining
    var liftStrengthLow = 0.5         // g peak -> strength 0
    var liftStrengthHigh = 2.6        // g peak -> strength 1
    var liftPeakLookahead = 0.012     // s of slope extrapolation for the rising-edge estimate

    // Toss
    var freefallThreshold = 0.35      // g of total acceleration
    var freefallConfirmTime = 0.06    // s below threshold before we call it a toss
    var freefallSpinConfirmTime = 0.03 // s, same while clearly spinning (see freefallSpinRate)
    var freefallSpinRate = 8.0        // rad/s
    var freefallAfterLiftConfirmTime = 0.12 // s, within 0.3 s of a lift
    var sensorOffset = 0.04           // m, accelerometer distance from spin axis (rough)
    var maxFlightAngAccel = 60.0      // rad/s^2, a flying phone's rate barely changes
    var segmentStartRate = 2.5        // rad/s, start tracking a possible trick rotation
    var segmentEndRate = 1.5          // rad/s, along-axis rate below which a candidate dies
    var segmentDropTime = 0.06        // s of slow before a candidate is dropped
    var spinStartRate = 5.0           // rad/s peak needed to commit a rotation-only toss
    var commitAngleSpin = 115.0       // deg turned before a spin (z) commits without free fall
                                      // (> a ~90° slide-yaw twist onto a rail, with overshoot)
    var commitAngleFlip = 100.0       // deg for flips (x)
    var commitAngleRoll = 150.0       // deg for rolls (y) - carves are rolls, so be strict
    var commitAngleTiltExtra = 35.0   // extra deg for z spins whose axis is horizontal
    var preReleaseWindow = 0.25       // s max of rotation before detection that still counts
    var preRollMinRate = 0.8          // rad/s along the flick direction to extend the pre-roll
    var spinEndRate = 2.0             // rad/s along the toss axis = stopped
    var spinEndFraction = 0.3         // ...or this fraction of the toss's peak rate
    var catchThreshold = 0.6          // g of total acceleration = supported by a hand
    var catchConfirmTime = 0.015      // s of stopped + supported
    var minTossTime = 0.15            // s, shorter (and barely rotated) = cancelled
    var minFlightTime = 0.2           // s weightless, less (and barely rotated) = cancelled
    var maxTossTime = 3.0             // s, longer = timeout (counted as a catch)
    var tossCooldown = 0.25           // s after a catch before a new toss can start
    var liftLockoutAfterToss = 0.35   // s after a catch with no lifts (catch jolt)

    // Intent snapping
    var snapCone = 24.0               // deg: axis this close to a pure axis = pure trick
    var snapOffAxis = 100.0           // deg: ...or off-axis component at most this
    var comboMinComponent = 40.0      // deg: smaller combo components are dropped
    var worldAxisMinSeparation = 38.0 // deg: world vertical/forward vs phone axes of other tricks
    var bodyTrustFit = 0.96           // cos: per-body-axis integral this pure wins outright

    // MARK: Outputs

    /// Steering gravity: CoreMotion gravity, 1€-filtered and gyro-predicted a
    /// little ahead (unit vector, device axes). Use this for steering/balance.
    private(set) var gravity = Vec3(0, -0.7071, -0.7071)
    /// Gravity exactly as CoreMotion delivered it.
    private(set) var rawGravity = Vec3(0, -0.7071, -0.7071)
    /// True while a toss is in progress (phone flying and/or spinning).
    private(set) var inFreefall = false
    /// Degrees rotated around the screen normal since the last `lift` event.
    private(set) var yawSinceLift: Double = 0
    /// 0...1 strength of the most recent lift. Estimated at the rising edge when
    /// `.lift` fires, then refined (only upward) for `liftRefineTime` seconds.
    private(set) var liftStrength: Double = 1
    /// Rotation accumulated so far in the current toss (snapped like the catch
    /// result), nil when not tossing. Updated every sample.
    private(set) var tossLive: TossRotation?
    /// Latest raw rotation rate, rad/s.
    private(set) var rotationRate = Vec3.zero
    /// Tilt relative to the auto-recentred neutral (see TiltTracker).
    var tiltRoll: Double { tilt.roll }
    var tiltPitch: Double { tilt.pitch }
    var tiltRollRate: Double { tilt.rollRate }
    var tiltPitchRate: Double { tilt.pitchRate }
    private(set) var tilt = TiltTracker()

    // Telemetry
    /// The most recent finished toss.
    private(set) var lastToss: TossTelemetry?
    /// Peak vertical acceleration of the most recent lift, g.
    private(set) var lastLiftPeak: Double = 0
    /// Total accelerometer magnitude, g (≈0 in free fall).
    private(set) var totalAccel: Double = 1
    /// Live rotation rate along the current toss axis, deg/s (0 if none).
    private(set) var tossRate: Double = 0

    // MARK: State

    private struct Segment {
        var q = Quat.identity            // current attitude relative to start
        var theta = Vec3.zero            // rad, integrated in the start frame
        var body = Vec3.zero             // rad, integrated per body axis
        var flyTime = 0.0                // s spent weightless
        var time = 0.0
        var peak = 0.0                   // rad/s along axis
        var slowTime = 0.0
        var sawFreefall = false
        var bySpin = false
        var lastSpaceRate = Vec3.zero
        var catchTime = 0.0
        var up: Vec3                     // world up in the start frame

        init(up: Vec3) { self.up = up }

        mutating func integrate(_ w: Vec3, _ dt: Double) {
            // Midpoint rotation of the body rate into the start frame.
            let mid = q * Quat(rotationVector: w * (dt / 2))
            let ws = mid.rotate(w)
            theta += ws * dt
            body += w * dt
            q = (q * Quat(rotationVector: w * dt)).normalized
            lastSpaceRate = ws
            time += dt
        }

        /// Toss axis in the start frame.
        var axis: Vec3 {
            theta.length > rad(10) ? theta.normalized : lastSpaceRate.normalized
        }

        /// Current rotation rate along the toss axis, rad/s (negative = going back).
        var alongRate: Double { lastSpaceRate.dot(axis) }
    }

    private struct HistoryItem {
        var dt: Double
        var rate: Vec3
        var gravity: Vec3
    }

    private var events: [GestureEvent] = []
    private var lastTimestamp: Double?
    private var clock = 0.0
    private var lastLiftTime = -10.0
    private var lastTossEnd = -10.0
    private var freefallCandidateTime = 0.0
    private var candidate: Segment?
    private var toss: Segment?
    private var history: [HistoryItem] = []
    private var verticalHistory: [(t: Double, v: Double)] = []
    private var liftRun = 0
    private var liftSign = 0.0
    private var liftRefineUntil = -10.0
    private var regripCheckAt: Double?
    private var prevRate = Vec3.zero

    // MARK: Feed

    func feed(_ s: MotionSample) {
        let dt: Double
        if let last = lastTimestamp {
            dt = clamp(s.timestamp - last, 0.001, 0.05)
        } else {
            dt = 0.01
        }
        lastTimestamp = s.timestamp
        clock += dt

        let w = s.rotationRate
        rotationRate = w
        rawGravity = s.gravity
        let gUnit = s.gravity.length > 0.1 ? s.gravity.normalized : Vec3(0, -0.7071, -0.7071)
        // Raw accelerometer = gravity + user acceleration. ~0 when flying.
        totalAccel = (s.gravity + s.userAcceleration).length

        // Tilt / steering gravity. No recentering mid-toss or right after one.
        let recenterOK = !inFreefall && clock - lastTossEnd > 1.0
        tilt.update(gravity: s.gravity, rotationRate: w, dt: dt, recenterWeight: recenterOK ? 1 : 0)
        gravity = tilt.gravity
        if let at = regripCheckAt, clock >= at {
            regripCheckAt = nil
            if abs(tilt.roll) > 35 || abs(tilt.pitch) > 35 { tilt.calibrate() }
        }

        yawSinceLift += deg(w.z * dt)

        // While spinning, the accelerometer (a few cm off the phone's centre) feels
        // centripetal acceleration, so a spinning phone never reads ~0 g. Only
        // allow for it when the phone is turning consistently one way (a toss), so
        // violently shaking the phone back and forth can't fake a free fall.
        let spinRate = w.length
        let angAccel = (w - prevRate).length / dt
        prevRate = w
        let consistent = toss != nil
            || ((candidate.map { deg($0.theta.length) >= 30 } ?? false) && angAccel < maxFlightAngAccel)
        let centripetal = spinRate * spinRate * (consistent ? sensorOffset : 0.01) / 9.81
        let flying = totalAccel < freefallThreshold + centripetal
        freefallCandidateTime = flying ? freefallCandidateTime + dt : 0

        let vertical = s.userAcceleration.dot(gUnit)
        defer {
            history.append(HistoryItem(dt: dt, rate: w, gravity: gUnit))
            var span = history.reduce(0) { $0 + $1.dt }
            while span > preReleaseWindow + 0.06, history.count > 1 {
                span -= history.removeFirst().dt
            }
            verticalHistory.append((clock, vertical))
            while let f = verticalHistory.first, clock - f.t > liftOnsetWindow + 0.05 {
                verticalHistory.removeFirst()
            }
        }

        if toss != nil {
            updateToss(w: w, dt: dt, flying: flying)
            return
        }
        tossRate = 0

        if clock - lastTossEnd > tossCooldown {
            if updateCandidate(w: w, dt: dt, gUnit: gUnit, flying: flying) { return }
        }

        updateLift(s, gUnit: gUnit, vertical: vertical, dt: dt)
    }

    // MARK: Toss

    /// Returns true if a toss was committed this sample.
    private func updateCandidate(w: Vec3, dt: Double, gUnit: Vec3, flying: Bool) -> Bool {
        if var c = candidate {
            c.integrate(w, dt)
            c.peak = max(c.peak, c.alongRate)
            c.slowTime = c.alongRate < segmentEndRate ? c.slowTime + dt : 0
            candidate = c
            if c.slowTime >= segmentDropTime || c.time > 1.2 {
                candidate = nil
            }
        }
        if candidate == nil && w.length > segmentStartRate {
            candidate = makeSegment(startingWith: w, dt: dt, gUnit: gUnit, maxSpan: preReleaseWindow)
        }

        // Commit on a big fast rotation (works with the phone still in the hand).
        if var c = candidate, c.peak >= spinStartRate {
            let t = c.theta
            let ax = abs(t.x), ay = abs(t.y), az = abs(t.z)
            let need: Double
            if az >= ax && az >= ay {
                // A z twist that tips gravity (phone held upright, steering-wheel
                // style) is a carve, not a flatspin: ask for more of it.
                let alongUp = abs(c.axis.dot(c.up))
                need = commitAngleSpin + commitAngleTiltExtra * (1 - alongUp)
            } else if ax >= ay {
                need = commitAngleFlip
            } else {
                need = commitAngleRoll
            }
            if deg(t.length) >= need {
                c.bySpin = true
                c.sawFreefall = freefallCandidateTime > 0
                commit(c)
                return true
            }
        }

        // Commit on free fall. Sooner if it is also clearly spinning (nothing else
        // does that); later right after a lift, because stopping a hard ollie flick
        // reads as ~0 g for a moment.
        let afterLift = clock - lastLiftTime < 0.3
        var confirm = afterLift ? freefallAfterLiftConfirmTime : freefallConfirmTime
        let turned = candidate.map { deg($0.theta.length) } ?? 0
        if (w.length > freefallSpinRate && turned >= 30) || (!afterLift && turned >= 45) {
            confirm = freefallSpinConfirmTime
        }
        if freefallCandidateTime >= confirm {
            var c: Segment
            if let existing = candidate {
                c = existing
            } else {
                // Rebuild the flight so far (plus a little pre-roll) from history.
                c = makeSegment(startingWith: w, dt: dt, gUnit: gUnit,
                                maxSpan: freefallCandidateTime - dt + 0.05, alwaysSpan: true)
            }
            c.sawFreefall = true
            c.flyTime = freefallCandidateTime
            c.peak = max(c.peak, c.alongRate)
            commit(c)
            return true
        }
        return false
    }

    /// Builds a segment from recent history + the current sample. The pre-roll
    /// extends back while the phone was already turning the same way.
    private func makeSegment(startingWith w: Vec3, dt: Double, gUnit: Vec3,
                             maxSpan: Double, alwaysSpan: Bool = false) -> Segment {
        let dir = w.length > 1e-6 ? w.normalized : Vec3.zero
        var startIndex = history.count
        var span = 0.0
        while startIndex > 0 {
            let h = history[startIndex - 1]
            if span + h.dt > maxSpan + 1e-9 { break }
            if !alwaysSpan && h.rate.dot(dir) < preRollMinRate { break }
            span += h.dt
            startIndex -= 1
        }
        let up = -(startIndex < history.count ? history[startIndex].gravity : gUnit)
        var seg = Segment(up: up)
        for i in startIndex..<history.count {
            seg.integrate(history[i].rate, history[i].dt)
            seg.peak = max(seg.peak, seg.alongRate)
        }
        seg.integrate(w, dt)
        seg.peak = max(seg.peak, seg.alongRate)
        return seg
    }

    private func commit(_ c: Segment) {
        candidate = nil
        toss = c
        inFreefall = true
        freefallCandidateTime = 0
        tossLive = snapped(c)
        tossRate = deg(c.alongRate)
        events.append(.tossStart)
    }

    private func updateToss(w: Vec3, dt: Double, flying: Bool) {
        guard var c = toss else { return }
        c.integrate(w, dt)
        let along = c.alongRate
        c.peak = max(c.peak, along)
        if flying {
            c.sawFreefall = true
            c.flyTime += dt
        }

        // Caught = rotation along the toss axis has stopped AND the phone is
        // supported again (not weightless). In-hand spins are always supported,
        // so they end as soon as the wrist stops. Wobble after a sloppy catch
        // swings back and forth across the axis, which also reads as "stopped".
        let stopRate = max(spinEndRate, c.peak * spinEndFraction)
        let supported = totalAccel > catchThreshold
        c.catchTime = (along < stopRate && supported) ? c.catchTime + dt : 0
        toss = c
        tossLive = snapped(c)
        tossRate = deg(along)

        if c.catchTime >= catchConfirmTime || c.time >= maxTossTime {
            finishToss(c)
        }
    }

    private func finishToss(_ c: Segment) {
        toss = nil
        candidate = nil
        inFreefall = false
        tossLive = nil
        tossRate = 0
        freefallCandidateTime = 0
        lastTossEnd = clock
        let raw = TossRotation(x: deg(c.theta.x), y: deg(c.theta.y), z: deg(c.theta.z))
        let rep = snapped(c)
        let total = deg(c.theta.length)
        let rawBody = TossRotation(x: deg(c.body.x), y: deg(c.body.y), z: deg(c.body.z))
        lastToss = TossTelemetry(raw: raw, rawBody: rawBody, reported: rep, totalAngle: total, axis: c.axis,
                                 peakRate: deg(c.peak), duration: c.time,
                                 sawFreefall: c.sawFreefall, startedBySpin: c.bySpin)
        if total < 60 && (c.time < minTossTime || c.flyTime < minFlightTime) {
            events.append(.tossCancel)
        } else {
            events.append(.tossCatch(rep, airTime: c.time))
            regripCheckAt = clock + 0.4
        }
    }

    /// Turns the integrated rotation into what the player meant.
    ///
    /// Rotation is integrated in the start frame, so `theta` is (axis x angle) for
    /// any fixed-axis toss. If that axis is close to a pure trick axis, the whole
    /// angle goes to that trick (a flatspin thrown 15° off-axis is still a clean
    /// 360, not a 348 with a 93° flip). Spins may be about the screen normal or
    /// about the world vertical; rolls about the long edge or the horizontal
    /// forward direction (phone held pitched). Otherwise it's a combo, decomposed
    /// by projecting onto the phone axes (spin = z, flip = x, roll = y).
    /// The per-body-axis integral is snapped too and wins when it fits a pure
    /// axis better (a wobbly roll); the start-frame one wins for flips (the
    /// flip axis is the phone's unstable one, so the body twists mid-air).
    private func snapped(_ c: Segment) -> TossRotation {
        let up = c.up.length > 0.5 ? c.up.normalized : Vec3.unitZ
        let space = snap(c.theta, up: up)
        // Body-axis integral: the right answer when the phone cones around its
        // long axis (rolls), where the start-frame axis tilts a lot.
        let body = snap(c.body, up: nil)
        if body.pure && body.fit >= bodyTrustFit { return body.rotation }
        if space.pure { return space.rotation }
        return body.pure ? body.rotation : space.rotation
    }

    /// Snaps one integrated rotation vector (rad). `up` = world up in that frame
    /// (nil for the body-axis integral, where only the phone axes mean anything).
    private func snap(_ t: Vec3, up: Vec3?) -> (rotation: TossRotation, pure: Bool, fit: Double) {
        let total = deg(t.length)
        if total < 1 { return (TossRotation(), true, 1) }
        let u = t.normalized

        // (axis, kind 0 spin / 1 flip / 2 roll, sign fix)
        var candidates: [(Vec3, Int, Double)] = [(Vec3.unitZ, 0, 1), (Vec3.unitX, 1, 1), (Vec3.unitY, 2, 1)]
        if let up {
            candidates.append((up, 0, up.z >= 0 ? 1 : -1))
            var fwd = Vec3.unitY - up * Vec3.unitY.dot(up)
            fwd = fwd.length > 0.3 ? fwd.normalized : Vec3.unitY
            candidates.append((fwd, 2, 1))
        }
        var best = candidates[0]
        var bestDot = -1.0
        for (i, cand) in candidates.enumerated() {
            let d = abs(u.dot(cand.0))
            if i >= 3 {
                // World-referenced axes only count when they are clearly distinct
                // from the phone axes of a different trick (e.g. phone held so
                // steeply that "vertical" is almost the long edge).
                let clash = candidates[0..<3].contains { $0.1 != cand.1 && abs($0.0.dot(cand.0)) > cos(rad(worldAxisMinSeparation)) }
                if clash || d < bestDot + 0.03 { continue }
            }
            if d > bestDot { bestDot = d; best = cand }
        }
        let offAxis = total * sqrt(max(0, 1 - bestDot * bestDot))
        if bestDot >= cos(rad(snapCone)) || offAxis <= snapOffAxis {
            let signed = total * (u.dot(best.0) >= 0 ? 1 : -1) * best.2
            let r: TossRotation
            switch best.1 {
            case 0: r = TossRotation(x: 0, y: 0, z: signed)
            case 1: r = TossRotation(x: signed, y: 0, z: 0)
            default: r = TossRotation(x: 0, y: signed, z: 0)
            }
            return (r, true, bestDot)
        }
        var r = TossRotation(x: deg(t.x), y: deg(t.y), z: deg(t.z))
        if abs(r.x) < comboMinComponent { r.x = 0 }
        if abs(r.y) < comboMinComponent { r.y = 0 }
        if abs(r.z) < comboMinComponent { r.z = 0 }
        return (r, false, bestDot)
    }

    // MARK: Lift

    private func updateLift(_ s: MotionSample, gUnit: Vec3, vertical: Double, dt: Double) {
        let ua = s.userAcceleration
        let vAbs = abs(vertical)
        let lateral = (ua - gUnit * vertical).length
        let w = s.rotationRate

        // Refine the strength of a lift that just fired (peak keeps rising).
        if clock <= liftRefineUntil, vertical * liftSign > 0 {
            lastLiftPeak = max(lastLiftPeak, vAbs)
            liftStrength = max(liftStrength, strength(forPeak: vAbs))
        }

        let threshold = liftThreshold + liftRollPenalty * abs(w.y) + liftSpinPenalty * abs(w.z)
        let sign: Double = vertical >= 0 ? 1 : -1
        if vAbs >= threshold && vAbs >= liftDominance * lateral {
            liftRun = (liftRun > 0 && sign == liftSign) ? liftRun + 1 : 1
            liftSign = sign
        } else {
            liftRun = 0
        }

        guard liftRun >= 2,
              clock - lastLiftTime > liftCooldown,
              clock - lastTossEnd > liftLockoutAfterToss else { return }
        // Sharp onset: the same-direction signal was near zero very recently.
        let recentMin = verticalHistory
            .filter { clock - $0.t <= liftOnsetWindow }
            .map { $0.v * sign }
            .min() ?? 0
        guard recentMin < liftOnsetMax else { return }

        lastLiftTime = clock
        yawSinceLift = 0
        // Predict the peak from the slope so strength is right on the rising edge.
        let prev = verticalHistory.last.map { abs($0.v) } ?? 0
        let slope = max(0, (vAbs - prev) / dt)
        let predicted = min(vAbs + slope * liftPeakLookahead, vAbs * 1.4)
        lastLiftPeak = vAbs
        liftStrength = strength(forPeak: predicted)
        liftRefineUntil = clock + liftRefineTime
        events.append(.lift)
    }

    private func strength(forPeak g: Double) -> Double {
        clamp((g - liftStrengthLow) / (liftStrengthHigh - liftStrengthLow), 0.1, 1)
    }

    // MARK: Events

    func drainEvents() -> [GestureEvent] {
        defer { events.removeAll() }
        return events
    }

    /// Makes the current hold the neutral steering position.
    func calibrate() {
        tilt.calibrate()
        gravity = tilt.gravity
    }

    // MARK: Debug / simulator injection

    func inject(_ event: GestureEvent) {
        if event == .lift { yawSinceLift = 0 }
        events.append(event)
    }

    func setDebugGravity(_ g: Vec3) {
        if !tilt.isCalibrated { tilt.calibrate(Vec3(0, -0.7071, -0.7071)) }
        tilt.reset(gravity: g)
        rawGravity = g
        gravity = g
    }

    func addDebugYaw(_ degrees: Double) { yawSinceLift += degrees }
}
