import Foundation

// MARK: - Inputs / outputs

struct SimInput {
    var gravity = Vec3(0, -0.7, -0.7)
    var yawSinceLift: Double = 0
    var inFreefall = false
    var events: [GestureEvent] = []
    var grabZone: GrabZone?
    var recenter = false
    /// 0...1, how hard the phone was flicked up for the latest lift (ollie power).
    var liftStrength: Double = 1
    /// Live rotation accumulated since the toss started (nil when not tossing).
    var tossLive: TossRotation?
    /// Device rotation rate, rad/s (x, y, z in device axes).
    var rotationRate = Vec3.zero
}

struct SimSettings {
    var goofy = false
    var sensitivity = 1.0
    var invertSteer = false
}

enum PopupStyle { case trick, sketchy, bail, info }

struct Popup: Identifiable, Equatable {
    let id: Int
    var title: String
    var subtitle: String
    var style: PopupStyle
    var age: Double = 0
}

/// How the rider model should be posed this frame (degrees unless noted).
struct RiderPose {
    var spin = 0.0
    var flip = 0.0
    var roll = 0.0
    var slideYaw = 0.0
    var bodyLean = 0.0
    var crouch = 0.0          // 0 standing, 1 deep crouch
    var grab: GrabZone?
    var faceLeft = false      // true when goofy XOR switch
    var tumbleAngle = 0.0     // radians
    var tumbleAxis = Vec3.unitX
    var bailed = false
}

enum RiderState: Equatable { case countdown, riding, air, grind, bailed, finished }

enum AirKind: Equatable { case ollie, kicker }

enum TrickPhase: Equatable {
    case none
    case window(remaining: Double)          // slow-mo, waiting for the toss
    case tossing                            // phone in the air, world frozen
    case playing(TossTrick, rawSpin: Double, rawFlip: Double, rawRoll: Double)
    case straight                           // no toss, grabs allowed
}

// MARK: - Simulation

final class GameSim {
    static let gravityAccel = 9.81
    /// Games feel floaty with real gravity in the air; this makes airs snappier.
    static let airGravityScale = 1.4

    let course: Course
    var settings: SimSettings

    // Public state (read by renderer / HUD)
    private(set) var state: RiderState = .countdown
    private(set) var position = Vec3()
    private(set) var heading = 0.0          // radians, 0 = straight downhill, + = toward +x
    private(set) var speed = 0.0
    private(set) var velocity = Vec3()      // used in the air
    private(set) var pose = RiderPose()
    private(set) var cameraRoll = 0.0       // degrees, counter-rotation while sliding
    private(set) var score = 0
    private(set) var combo = 1
    private(set) var comboTimer = 0.0
    static let comboWindow = 6.0
    private(set) var popups: [Popup] = []
    private(set) var countdown = 3.5
    private(set) var hint: String?
    private(set) var balance = 0.0          // degrees, ±25 = stack it
    private(set) var tricksLanded = 0
    private(set) var bestTrick: (name: String, points: Int)?
    private(set) var ridingSwitch = false
    private(set) var airKind: AirKind = .ollie
    private(set) var trickPhase: TrickPhase = .none
    private(set) var regripTimer = 0.0

    var timeScale: Double {
        guard state == .air, airKind == .kicker else { return 1 }
        switch trickPhase {
        case .window: return 0.12
        case .tossing: return 0
        case .playing: return 0.55
        default: return 1
        }
    }

    var grabsAllowed: Bool {
        guard state == .air else { return false }
        if airKind == .ollie { return true }
        return trickPhase == .straight
    }

    var effectiveGoofy: Bool { settings.goofy != ridingSwitch }
    var speedKmh: Int { Int((speed * 3.6).rounded()) }
    var isGrinding: Bool { state == .grind }

    // Private
    private var steerFrame = TiltFrame(gravity: Vec3(0, -0.7, -0.7))
    private var clock = 0.0
    private var lastLandClock = -100.0
    private var nextPopupID = 0
    private(set) var frameEvents: [FeelEvent] = []
    private var earlyToss = false
    private var airTimeSinceCatch = 0.0
    private var airRemainingAtCatch = 1.0
    private var grabHold = 0.0
    private var grabActive: GrabZone?
    private var grabTime = 0.0
    private var bestGrab: (zone: GrabZone, time: Double)?
    private var steer = 0.0
    private var lean = 0.0
    private var bailTimer = 0.0
    private var respawnZ = 0.0
    private var grind = GrindState()
    private var lastGravity = Vec3(0, -0.7, -0.7)

    private struct GrindState {
        var railIndex = 0
        var kind: SlideKind?
        var sketchy = false
        var yawAtSnap = 0.0
        var lockTimer = 0.0
        var frame: TiltFrame?
        var drift = 0.0
        var time = 0.0
        var phase = 0.0
    }

    init(course: Course = .standard, settings: SimSettings = SimSettings()) {
        self.course = course
        self.settings = settings
        restart()
    }

    func restart() {
        state = .countdown
        countdown = 3.5
        position = Vec3(0, 0, course.startZ)
        heading = 0
        speed = 0
        velocity = .zero
        pose = RiderPose()
        cameraRoll = 0
        score = 0
        combo = 1
        comboTimer = 0
        popups = []
        hint = "HOLD STILL"
        balance = 0
        tricksLanded = 0
        bestTrick = nil
        ridingSwitch = false
        trickPhase = .none
        regripTimer = 0
        lastLandClock = -100
    }

    /// Advances the game. `realDt` is wall-clock seconds since the last frame.
    @discardableResult
    func step(realDt: Double, input: SimInput) -> [FeelEvent] {
        frameEvents.removeAll()
        let realDt = clamp(realDt, 0, 1.0 / 20)
        clock += realDt
        lastGravity = input.gravity

        for i in popups.indices { popups[i].age += realDt }
        popups.removeAll { $0.age > 1.8 }

        if input.recenter && state != .countdown {
            steerFrame = TiltFrame(gravity: input.gravity)
            addPopup("RECENTERED", "", .info)
        }

        let dt = realDt * timeScale

        switch state {
        case .countdown: updateCountdown(realDt, input)
        case .riding: updateRiding(dt, realDt, input)
        case .air: updateAir(dt, realDt, input)
        case .grind: updateGrind(dt, realDt, input)
        case .bailed: updateBailed(dt, realDt, input)
        case .finished: updateFinished(dt)
        }

        if state == .riding || state == .air || state == .grind {
            if comboTimer > 0 {
                comboTimer -= realDt
                if comboTimer <= 0 { combo = 1 }
            }
        }

        // Camera counter-rotation: while sliding you're holding the phone turned
        // ~90°, so rotate the view back to keep the horizon level.
        let rollTarget = state == .grind ? input.yawSinceLift : 0
        cameraRoll = approach(cameraRoll, rollTarget, rate: 10, dt: realDt)

        pose.faceLeft = effectiveGoofy
        return frameEvents
    }

    // MARK: Countdown

    private func updateCountdown(_ realDt: Double, _ input: SimInput) {
        countdown -= realDt
        if countdown > 3 {
            hint = "HOLD STILL"
        } else if countdown > 0 {
            hint = "\(Int(countdown.rounded(.up)))"
        } else {
            steerFrame = TiltFrame(gravity: input.gravity)
            state = .riding
            speed = 13
            hint = nil
            addPopup("SEND IT", "", .info)
            emit(.go)
        }
    }

    // MARK: Riding

    private func readSteering(_ input: SimInput) {
        if regripTimer > 0 || input.inFreefall {
            steer = 0
            lean = 0
            return
        }
        // Tested on device: positive roll needs to steer left.
        var roll = -steerFrame.roll(input.gravity)
        if settings.invertSteer { roll = -roll }
        let deadzone = 1.5
        let rollLive = abs(roll) < deadzone ? 0 : roll - deadzone * (roll > 0 ? 1 : -1)
        let raw = clamp(rollLive / 20 * settings.sensitivity, -1, 1)
        // Gentle curve: fine control near centre, full carve at the edges.
        steer = (raw < 0 ? -1 : 1) * pow(abs(raw), 1.3)
        let pitch = steerFrame.pitch(input.gravity)
        lean = clamp(-pitch / 18, -1, 1)
        if abs(lean) < 0.12 { lean = 0 }
    }

    private func updateRiding(_ dt: Double, _ realDt: Double, _ input: SimInput) {
        if regripTimer > 0 {
            regripTimer -= realDt
            hint = "REGRIP"
            if regripTimer <= 0 {
                // Only recenter if the grip actually changed a lot (e.g. you caught
                // it upside down). Otherwise we'd lock in whatever carve you're in.
                if abs(steerFrame.roll(input.gravity)) > 35 || abs(steerFrame.pitch(input.gravity)) > 35 {
                    steerFrame = TiltFrame(gravity: input.gravity)
                }
                hint = nil
            }
        }
        readSteering(input)

        let onKickerBefore = course.kicker(atX: position.x, z: position.z)

        for e in input.events {
            switch e {
            case .lift:
                if onKickerBefore == nil {
                    ollie(vy: 5.1)
                    return
                }
            case .tossStart:
                if onKickerBefore != nil { earlyToss = true }
            default: break
            }
        }

        // Ground physics.
        let gs = Self.gravityAccel * sin(course.slopeAngle)
        // Direct steering: tilt picks which way the board points (level = straight
        // downhill), instead of how fast it turns. Much easier to control.
        let maxCarve = 1.05   // radians (~60°) at full tilt
        let response = 6.0 * (0.5 + 0.5 * min(speed / 10, 1))
        heading = approach(heading, steer * maxCarve, rate: response, dt: dt)
        heading = clamp(heading, -1.25, 1.25)
        let downhill = cos(heading)
        let friction = 0.15 + abs(steer) * 0.3 + max(0, -lean) * 5
        let drag = lean > 0 ? lerp(0.0042, 0.0025, lean) : 0.0042
        speed += (gs * downhill - friction - drag * speed * speed) * dt
        speed = clamp(speed, 0, 30)
        if downhill > 0.5 && speed < 9 { speed = min(9, speed + 6 * dt) }

        position.x += sin(heading) * speed * dt
        position.z -= cos(heading) * speed * dt
        keepInsideRun(&position, bounceHeading: true)

        // Kicker launch: we were on a ramp and just went past its lip.
        if let k = onKickerBefore, position.z < k.zLip {
            launch(from: k, input: input)
            return
        }
        if course.kicker(atX: position.x, z: position.z) == nil { earlyToss = false }
        position.y = course.groundHeight(x: position.x, z: position.z)

        // Rails and boxes at ground level.
        for (i, r) in course.rails.enumerated() where position.z <= r.zStart && position.z >= r.zEnd {
            let lateral = abs(position.x - r.x)
            if r.isBox {
                if lateral < r.width / 2 + 0.3 {
                    if r.zStart - position.z < 4 {
                        snapToRail(i, input: input)
                    } else {
                        bail("Hit the box")
                    }
                    return
                }
            } else if lateral < 0.4 {
                bail("Ate the rail")
                return
            }
        }

        if position.z <= course.finishZ {
            state = .finished
            hint = nil
            addPopup("FINISH", "\(score) PTS", .info)
            emit(.finish(score: score))
            return
        }

        pose.crouch = approach(pose.crouch, max(0, lean) * 0.55, rate: 8, dt: realDt)
        pose.bodyLean = approach(pose.bodyLean, steer * 22, rate: 8, dt: realDt)
        pose.slideYaw = approach(pose.slideYaw, 0, rate: 10, dt: realDt)
        pose.grab = nil
        if regripTimer <= 0 { hint = nil }
    }

    private func keepInsideRun(_ p: inout Vec3, bounceHeading: Bool) {
        let limit = course.halfWidth - 0.8
        if abs(p.x) > limit {
            p.x = limit * (p.x > 0 ? 1 : -1)
            if bounceHeading && (heading * p.x) > 0 {
                heading = -heading * 0.3
                speed *= 0.97
            }
            if !bounceHeading { velocity.x = 0 }
        }
    }

    // MARK: Taking off

    private func resetAirTracking() {
        grabHold = 0
        grabActive = nil
        grabTime = 0
        bestGrab = nil
        airTimeSinceCatch = 0
    }

    private func ollie(vy: Double) {
        velocity = Vec3(sin(heading) * speed, vy, -cos(heading) * speed)
        state = .air
        airKind = .ollie
        trickPhase = .none
        resetAirTracking()
        pose.crouch = 0.4
        emit(.ollie(strength: 1))
    }

    private func launch(from k: Kicker, input: SimInput) {
        let vy = speed * k.rampSlope * 1.2
        velocity = Vec3(sin(heading) * speed, vy, -cos(heading) * speed)
        position.y = k.height
        state = .air
        airKind = .kicker
        resetAirTracking()
        if earlyToss && input.inFreefall {
            trickPhase = .tossing
        } else {
            trickPhase = .window(remaining: 1.0)
        }
        earlyToss = false
        emit(.kickerLaunch(speed: speed))
    }

    // MARK: Air

    private func updateAir(_ dt: Double, _ realDt: Double, _ input: SimInput) {
        // Trick phases (kicker airs only). These run on real time.
        if airKind == .kicker {
            switch trickPhase {
            case .window(let remaining):
                hint = "TOSS IT!"
                if input.inFreefall || input.events.contains(.tossStart) {
                    trickPhase = .tossing
                } else if remaining - realDt <= 0 {
                    trickPhase = .straight
                } else {
                    trickPhase = .window(remaining: remaining - realDt)
                }
            case .tossing:
                hint = nil
                for e in input.events {
                    if case .tossCatch(let rot, _) = e {
                        let trick = TrickBook.classify(rot, goofy: effectiveGoofy, ridingSwitch: ridingSwitch)
                        trickPhase = .playing(trick, rawSpin: rot.z, rawFlip: rot.x, rawRoll: rot.y)
                        airTimeSinceCatch = 0
                        airRemainingAtCatch = max(0.35, remainingAirTime())
                        emit(.tossCatch(quality: trick.quality))
                    } else if e == .tossCancel {
                        trickPhase = .straight
                    }
                }
            case .straight, .none, .playing:
                break
            }
        }

        if case .playing(let trick, let rs, let rf, let rr) = trickPhase {
            hint = nil
            airTimeSinceCatch += dt
            let p = clamp(airTimeSinceCatch / (airRemainingAtCatch * 0.9), 0, 1)
            let e = p * p * (3 - 2 * p)
            let bail = trick.quality == .bail
            pose.spin = (bail ? rs : trick.spin) * e
            pose.flip = (bail ? rf : trick.flip) * e
            pose.roll = (bail ? rr : trick.roll) * e
            pose.crouch = approach(pose.crouch, 0.7, rate: 6, dt: realDt)
        }

        // Grabs: press and hold a zone, let go before you land.
        if grabsAllowed {
            if grabActive == nil { hint = "HOLD TO GRAB" }
            if let zone = input.grabZone, zone == grabActive || grabActive == nil {
                grabHold += realDt
                if grabHold >= 0.12 {
                    if grabActive == nil { emit(.grabStart(zone)) }
                    grabActive = zone
                    grabTime += dt
                    hint = TrickBook.grabName(zone, goofy: effectiveGoofy).uppercased()
                }
            } else {
                endGrab()
            }
            pose.grab = grabActive
            pose.crouch = approach(pose.crouch, grabActive != nil ? 1 : 0.45, rate: 10, dt: realDt)
        } else {
            pose.grab = nil
        }

        // Ballistic motion in the slope frame.
        let g = Self.gravityAccel * Self.airGravityScale
        velocity.y -= g * cos(course.slopeAngle) * dt
        velocity.z -= g * sin(course.slopeAngle) * dt
        position += velocity * dt
        keepInsideRun(&position, bounceHeading: false)

        if trickPhase == .tossing || trickPhase.isWindow { return }

        // Land on a rail / box?
        if airKind == .ollie || trickPhase == .straight {
            for (i, r) in course.rails.enumerated() {
                let tol = r.isBox ? r.width / 2 + 0.9 : 1.2
                if abs(position.x - r.x) < tol,
                   position.z <= r.zStart + 0.5, position.z > r.zEnd + 1,
                   position.y >= r.height - 0.3, position.y <= r.height + 1.5,
                   velocity.y <= 0.3 {
                    endGrab()
                    bestGrab = nil
                    snapToRail(i, input: input)
                    return
                }
            }
        }

        let ground = course.groundHeight(x: position.x, z: position.z)
        if position.y <= ground && velocity.y <= 0 {
            position.y = ground
            land(input: input)
        }
    }

    private func endGrab() {
        if let active = grabActive {
            if bestGrab == nil || grabTime > bestGrab!.time {
                bestGrab = (active, grabTime)
            }
        }
        grabActive = nil
        grabHold = 0
        grabTime = 0
    }

    /// Seconds until we hit the (flat) landing, in sim time.
    private func remainingAirTime() -> Double {
        let a = Self.gravityAccel * Self.airGravityScale * cos(course.slopeAngle)
        let vy = velocity.y
        let y = max(0, position.y)
        return (vy + sqrt(vy * vy + 2 * a * y)) / a
    }

    private func land(input: SimInput) {
        let horizontal = sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
        heading = clamp(atan2(velocity.x, -velocity.z), -1.25, 1.25)
        speed = horizontal * 0.97

        if case .playing(let trick, _, _, _) = trickPhase {
            if trick.quality == .bail {
                bail(trick.residual > 120 ? "Way off the rotation" : "Under-rotated")
                return
            }
            award(trick.name, trick.points, sketchy: trick.quality == .sketchy)
            if trick.switchesStance { ridingSwitch.toggle() }
            regripTimer = 1.0
        } else {
            if grabActive != nil {
                bail("Held the grab too long")
                return
            }
            endGrab()
            if let g = bestGrab {
                award(TrickBook.grabName(g.zone, goofy: effectiveGoofy), TrickBook.grabPoints(holdTime: g.time), sketchy: false)
            } else if airKind == .kicker {
                award("Straight Air", 50, sketchy: false)
            }
        }

        pose.spin = 0
        pose.flip = 0
        pose.roll = 0
        pose.grab = nil
        trickPhase = .none
        state = .riding
        emit(.land(quality: .clean, impact: 0.5))
    }

    // MARK: Rails

    private func snapToRail(_ index: Int, input: SimInput) {
        let r = course.rails[index]
        state = .grind
        grind = GrindState()
        grind.railIndex = index
        grind.yawAtSnap = input.yawSinceLift
        grind.phase = Double(index) * 1.37 + clock
        speed = max(5, sqrt(velocity.x * velocity.x + velocity.z * velocity.z), speed)
        velocity = .zero
        position.y = r.height
        trickPhase = .none
        pose.grab = nil
        if let s = TrickBook.slide(forYaw: input.yawSinceLift, goofy: effectiveGoofy, final: false) {
            grind.kind = s.0
            grind.sketchy = s.sketchy
        } else {
            grind.lockTimer = 0.25
        }
        emit(.railLock(grind.kind ?? .fiftyFifty, onBox: r.isBox))
    }

    private func updateGrind(_ dt: Double, _ realDt: Double, _ input: SimInput) {
        let r = course.rails[grind.railIndex]

        if grind.kind == nil {
            grind.lockTimer -= realDt
            if let s = TrickBook.slide(forYaw: input.yawSinceLift, goofy: effectiveGoofy, final: grind.lockTimer <= 0) {
                grind.kind = s.0
                grind.sketchy = s.sketchy
                grind.yawAtSnap = input.yawSinceLift
            }
        }

        position.x = approach(position.x, r.x, rate: 18, dt: dt)
        heading = approach(heading, 0, rate: 12, dt: dt)
        let gs = Self.gravityAccel * sin(course.slopeAngle)
        speed = clamp(speed + (gs - (r.isBox ? 0.6 : 0.4)) * dt, 5, 24)
        position.z -= speed * dt
        position.y = r.height
        grind.time += dt

        if let kind = grind.kind {
            let target: Double = kind == .fiftyFifty ? 0 : (grind.yawAtSnap >= 0 ? 90 : -90)
            pose.slideYaw = approach(pose.slideYaw, target, rate: 14, dt: realDt)
            hint = TrickBook.slideName(kind, onBox: r.isBox).uppercased()

            if grind.frame == nil && grind.time >= 0.12 {
                grind.frame = TiltFrame(gravity: input.gravity)
            }
            if let f = grind.frame {
                var measured = f.roll(input.gravity)
                if settings.invertSteer { measured = -measured }
                let lean = measured + grind.drift
                let instability = r.isBox ? 1.1 : 1.6
                var wobble: Double
                switch kind {
                case .fiftyFifty: wobble = 7
                case .boardslide: wobble = 10
                case .lipslide: wobble = 12
                }
                if r.isBox { wobble *= 0.6 }
                if grind.sketchy { wobble *= 1.4 }
                let t = grind.time + grind.phase
                let push = wobble * (sin(t * 1.7) + 0.6 * sin(t * 3.3 + 1.1))
                grind.drift += (instability * lean + push) * dt
                balance = lean
                pose.bodyLean = clamp(lean * 1.4, -40, 40)
                if abs(lean) > 25 {
                    bail("Lost it on the rail")
                    return
                }
            }
        }

        let popped = input.events.contains(.lift) && grind.time > 0.25
        if position.z <= r.zEnd || popped {
            let kind = grind.kind ?? .fiftyFifty
            award(TrickBook.slideName(kind, onBox: r.isBox),
                  TrickBook.slidePoints(kind: kind, time: grind.time, sketchy: grind.sketchy),
                  sketchy: grind.sketchy)
            balance = 0
            velocity = Vec3(0, popped ? 4.3 : 1.4, -speed)
            state = .air
            airKind = .ollie
            trickPhase = .none
            resetAirTracking()
            hint = nil
        }
    }

    // MARK: Bails

    private func bail(_ reason: String) {
        state = .bailed
        bailTimer = 1.8
        combo = 1
        comboTimer = 0
        balance = 0
        trickPhase = .none
        grabActive = nil
        hint = nil
        pose.bailed = true
        pose.grab = nil
        let ax = Vec3(sin(clock * 7.1), 0.4, cos(clock * 3.3)).normalized
        pose.tumbleAxis = ax
        pose.tumbleAngle = 0
        addPopup("STACKED IT", reason.uppercased(), .bail)
        emit(.bail(severity: 1))

        let uphillFeatures = course.featureStarts.filter { $0 > position.z }
        if let nearest = uphillFeatures.min() {
            respawnZ = min(course.startZ, nearest + 30)
        } else {
            respawnZ = course.startZ
        }
    }

    private func updateBailed(_ dt: Double, _ realDt: Double, _ input: SimInput) {
        bailTimer -= realDt
        // Slide and tumble to a stop.
        speed = max(0, speed - 9 * realDt)
        position.x += sin(heading) * speed * realDt
        position.z -= cos(heading) * speed * realDt
        position.y = max(course.groundHeight(x: position.x, z: position.z), position.y - 4 * realDt)
        keepInsideRun(&position, bounceHeading: false)
        if bailTimer > 1.0 {
            pose.tumbleAngle += realDt * 9
        }

        if bailTimer <= 0 {
            position = Vec3(0, 0, respawnZ)
            heading = 0
            speed = 13
            velocity = .zero
            ridingSwitch = false
            pose = RiderPose()
            regripTimer = 0.6
            state = .riding
            addPopup("GO AGAIN", "", .info)
        }
    }

    private func updateFinished(_ dt: Double) {
        speed = max(0, speed - 6 * dt)
        position.z -= speed * dt
        position.x += sin(heading) * speed * dt
        keepInsideRun(&position, bounceHeading: false)
        pose.crouch = approach(pose.crouch, 0, rate: 4, dt: dt)
        pose.bodyLean = approach(pose.bodyLean, 0, rate: 4, dt: dt)
    }

    // MARK: Scoring

    private func award(_ name: String, _ points: Int, sketchy: Bool) {
        if clock - lastLandClock < Self.comboWindow {
            combo = min(combo + 1, 5)
        } else {
            combo = 1
        }
        lastLandClock = clock
        comboTimer = Self.comboWindow
        let total = points * combo
        score += total
        tricksLanded += 1
        if bestTrick == nil || total > bestTrick!.points {
            bestTrick = (name, total)
        }
        let sub = "+\(total)" + (combo > 1 ? "  X\(combo)" : "")
        addPopup(sketchy ? "SKETCHY " + name.uppercased() : name.uppercased(), sub, sketchy ? .sketchy : .trick)
        emit(.trickAwarded(name: name, points: total, combo: combo, quality: sketchy ? .sketchy : .clean))
    }

    private func emit(_ e: FeelEvent) { frameEvents.append(e) }

    /// Continuous feel values for haptics / audio / visuals, sampled every frame.
    var feelState: FeelState {
        var f = FeelState()
        f.speed = speed
        f.speed01 = clamp(speed / 30, 0, 1)
        f.carve = clamp(steer, -1, 1)
        f.onGround = state == .riding
        f.airborne = state == .air
        f.grinding = state == .grind
        f.balance01 = clamp(balance / 25, -1, 1)
        if case .window = trickPhase { f.slowMo = true }
        if case .tossing = trickPhase { f.tossing = true }
        f.timeScale = timeScale
        return f
    }

    private func addPopup(_ title: String, _ subtitle: String, _ style: PopupStyle) {
        nextPopupID += 1
        popups.append(Popup(id: nextPopupID, title: title, subtitle: subtitle, style: style))
        if popups.count > 3 { popups.removeFirst(popups.count - 3) }
    }
}

private extension TrickPhase {
    var isWindow: Bool {
        if case .window = self { return true }
        return false
    }
}
