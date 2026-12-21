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

/// How loudly the HUD shows a popup: `.minor` = small and short, `.big` = brief headline flash.
enum PopupWeight { case minor, normal, big }

struct Popup: Identifiable, Equatable {
    let id: Int
    var title: String
    var subtitle: String
    var style: PopupStyle
    var age: Double = 0
    var weight: PopupWeight = .normal
    /// Points awarded (trick / named combo popups), 0 otherwise.
    var points = 0
    var perfect = false
    var repeated = false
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
    case tossing                            // phone in the air, world (nearly) frozen
    case playing(TossTrick, rawSpin: Double, rawFlip: Double, rawRoll: Double)
    case straight                           // no toss, grabs allowed
}

// MARK: - Simulation

final class GameSim {
    static let gravityAccel = 9.81
    /// Games feel floaty with real gravity in the air; this makes airs snappier.
    static let airGravityScale = 1.4

    // MARK: Tuning — steering
    /// Degrees of side tilt ignored around level (sensor noise, hand tremor).
    static let steerDeadzone = 1.8
    /// Degrees of side tilt (after the deadzone) for full lock.
    static let steerFullTilt = 15.0
    /// 0 = linear, 1 = pure cubic. Small tilts give small corrections.
    static let steerExpo = 0.3
    /// Low-pass on the steering input (1/s). High = responsive, still kills jitter.
    static let steerFilterRate = 28.0
    /// Heading (radians) at full tilt. Tilt picks the direction, not a turn rate.
    static let maxCarve = 1.1
    static let headingLimit = 1.3
    /// Cap on how fast the board can swing (rad/s), so big inputs read as carves.
    static let maxTurnSpeed = 5.5
    /// Extra swing speed when going edge to edge (snappy transitions).
    static let edgeSwitchBoost = 1.35
    /// Steering assist: input above this (0...1) turns the assist fully off.
    static let assistReleaseSteer = 0.25
    static let assistStrength = 0.4

    // MARK: Tuning — speed
    static let startSpeed = 13.0
    static let maxSpeed = 30.0
    /// Arcade boost on the slope's pull so speed builds quickly and holds.
    static let groundGravityScale = 1.3
    static let rollingFriction = 0.12
    static let dragCoefficient = 0.0042      // terminal ~27.5 m/s
    static let tuckDragCoefficient = 0.0029  // tucked: reaches the 30 cap
    static let tuckPush = 0.6
    static let brakeDecel = 7.5
    static let turnScrub = 0.02
    static let lowSpeedPush = 1.2
    static let cleanLandBoost = 1.5
    static let perfectLandBoost = 3.0
    static let sketchyLandLoss = 2.0
    static let railExitBoost = 1.0

    // MARK: Tuning — park terrain
    /// How hard a bank's sideways slope steers you down its fall line (rad per unit slope).
    static let bankSteer = 1.4
    /// Share of gravity along local terrain slopes (rollers, berms, landings).
    static let terrainSlopeScale = 1.0
    /// Riding into terrain steeper than this (rise / run) is a slam.
    static let wallSlope = 0.9
    /// After the ground drops away (roller crest, knuckle) a lift this soon still pops.
    static let terrainCoyote = 0.2
    /// Share of the surface's upward speed added to an ollie (roller pop).
    static let rollerPopGain = 0.8
    /// Hips: how much of the ramp's angle your heading takes on at the lip.
    static let hipDeflect = 0.65
    /// Normal speed into the surface (m/s): above `hardNormalSpeed` = sketchy, above
    /// `slamNormalSpeed` = bail. A landing slope keeps it low; flat bottoms don't.
    static let hardNormalSpeed = 13.5
    static let slamNormalSpeed = 18.0

    // MARK: Tuning — pops
    static let ollieMinVy = 3.4
    static let ollieMaxVy = 6.3
    static let lipPopMinVy = 0.8
    static let lipPopMaxVy = 2.0
    static let perfectPopMultiplier = 1.35
    /// A lift this long (real s) before the lip still pops off it.
    static let lipPopEarly = 0.3
    /// Within this of the lip (either side) = perfect pop.
    static let perfectPopWindow = 0.12
    /// Coyote time after leaving a kicker lip / rail end where a pop still counts.
    static let lipCoyote = 0.15
    static let railCoyote = 0.18
    /// Degrees of lean on a rail before you stack it.
    static let railStackLimit = 30.0
    static let railPopMinVy = 3.2
    static let railPopMaxVy = 5.6
    /// Riding into a rail: this long (real s) to still pop onto it.
    static let railLatePopGrace = 0.3

    // MARK: Tuning — air
    static let hangBand = 2.0          // |vy| (m/s) where gravity eases off near the apex
    static let hangGravity = 0.6       // gravity multiplier right at the apex
    static let fallGravity = 1.12      // multiplier once falling fast
    static let kickerWindow = 1.2      // real seconds of slow-mo to start the toss
    static let windowTimeScale = 0.12
    static let tossTimeScale = 0.05
    static let playTimeScale = 0.45
    static let ollieSpinTimeScale = 0.8
    static let regripKicker = 0.55
    static let regripOllie = 0.35
    static let regripRamp = 0.25

    // MARK: Tuning — surface physics (pipes, walls, shapes, pitched runs)
    /// Wall blend (steepness relative to the run's base surface): below
    /// `wallStart` steering works as on the run; by `wallFull` tilt carves
    /// relative to the surface and gravity turns you down the fall line.
    static let wallStart = rad(10)
    static let wallFull = rad(35)
    /// Turn rate (rad/s) at full tilt on a wall.
    static let wallCarveRate = 2.4
    /// Longest move (m along the surface) per physics substep over shapes.
    static let substepLength = 0.25
    /// Leave the surface when your ballistic path ends up this far (m, along the
    /// normal) above it within one substep.
    static let takeoffSeparation = 0.004
    /// Speed into a face (m/s along its normal) that slams you when the surface
    /// also turns more than 25° in one substep (no transition).
    static let slamImpactSpeed = 8.5
    /// Vert assist: takeoffs off pipe / quarterpipe / bowl walls steeper than this
    /// lose their outward drift (you come back into the transition)...
    static let vertAssistSteepness = rad(62)
    /// ...and keep this much (m/s) drift back toward the middle.
    static let vertAssistInward = 0.4
    /// Vert air height cap (m above the coping): airs up to `vertAirKnee` are
    /// untouched; above it the height is compressed softly toward `vertAirMax`, so
    /// more speed / a pop still goes higher but a hard-carved 18° pipe can't throw
    /// you 8-10 m out (2.2 m natural -> 2.2, 4 -> 3.3, 8 -> 4.3, 12 -> 4.5).
    static let vertAirKnee = 2.2
    static let vertAirMax = 4.6
    /// Big-air rule (see `isBigLaunch`).
    static let bigAirMinSteepness = rad(20)
    static let bigAirTime = 0.85
    static let dropAirTime = 1.2

    // MARK: Tuning — mountains (winding trails; nothing here touches a plain run)
    /// The steering reference (`travelHeading`) follows the trail's direction at
    /// this rate (1/s), swinging at most `travelMaxRate` rad/s.
    static let travelFollowRate = 6.0
    static let travelMaxRate = 1.6
    /// Natural side slopes (a trail's banks, a cross-slope off-piste) turn you
    /// down their fall line: rad of heading per unit of world side slope above 0.04.
    static let naturalBankSteer = 1.3
    /// Push on flat trails and traverses (m/s² below `trailCruise`), so you never
    /// stall on a cat track.
    static let trailPush = 2.4
    static let trailCruise = 12.5
    /// Hard ceiling on mountain steeps: `maxSpeed` + this.
    static let mountainSpeedMargin = 1.5

    // MARK: Tuning — combos
    static let comboWindow = 6.0
    static let maxCombo = 6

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
    private(set) var popups: [Popup] = []
    private(set) var countdown = 3.5
    private(set) var hint: String?
    private(set) var balance = 0.0          // degrees, ±railStackLimit = stack it
    private(set) var tricksLanded = 0
    private(set) var bestTrick: (name: String, points: Int)?
    private(set) var ridingSwitch = false
    private(set) var airKind: AirKind = .ollie
    private(set) var trickPhase: TrickPhase = .none
    private(set) var regripTimer = 0.0

    // MARK: Visual / feel outputs (read-only, for camera, rider animation, audio)
    /// Current sim speed multiplier (eased, so slow-mo blends in and out).
    private(set) var timeScale: Double = 1
    /// 0...1, 0 = real time, 1 = deepest (kicker window) slow-mo.
    var slowMoBlend: Double { clamp((1 - timeScale) / (1 - Self.windowTimeScale), 0, 1) }
    /// 0...1, spikes on touchdown (scaled by impact) and springs back. Crouch/camera dip.
    private(set) var landingCompression = 0.0
    /// 0...1, rises in the last ~0.5 s before a kicker lip (crouch / camera push-in).
    private(set) var popAnticipation = 0.0
    /// Degrees, signed lean into the current carve (+ = leaning right), from lateral g.
    private(set) var carveLean = 0.0
    /// -1...1, how hard the board is on an edge right now (sign = turn direction).
    private(set) var edge = 0.0
    /// 0...1, decaying kick after a speed boost (FOV punch, wind gust).
    private(set) var speedBoost = 0.0
    /// 0...1 tuck (nose down) and skid/brake (tilt back) amounts.
    private(set) var tuck = 0.0
    private(set) var skid = 0.0
    /// 0...1 high-speed edge chatter.
    private(set) var edgeChatter = 0.0
    /// Seconds (sim) since takeoff; 0 on the ground.
    private(set) var airTime = 0.0
    /// 0...1 progress of the trick rotation playback.
    private(set) var trickProgress = 0.0
    /// Rider trick rotation speed, deg/s.
    private(set) var spinRate = 0.0
    /// Filtered steering input -1...1 (after deadzone / expo).
    private(set) var steerInput = 0.0
    /// 0...1 how much the steering assist is currently pulling.
    private(set) var assistAmount = 0.0
    /// Decaying wobble after a sketchy landing (radians of phase amplitude, 0...1).
    private(set) var sketchyWobble = 0.0
    /// Name of the last named combo awarded (HUD flourish), nil if none this chain.
    private(set) var lastNamedCombo: String?
    /// Radians, nose-up pitch of the surface under the board (down rails, landings, rollers).
    private(set) var surfacePitch = 0.0
    /// Unit "up" of the surface under the board (smoothed), for tilting the rider model.
    private(set) var surfaceUp = Vec3.unitY
    /// Where the last touchdown was relative to a graded landing (deck / knuckle / sweet spot...).
    private(set) var lastLandingSpot: LandingSpot = .none
    /// Normal speed (m/s) into the surface at the last touchdown.
    private(set) var lastLandingNormalSpeed = 0.0
    /// The feature you're on / just launched off (respawn target after a bail).
    private(set) var lastFeature: FeatureLine?

    // MARK: Surface outputs (rider orientation, camera)
    /// Board's forward direction in the slope frame (unit): along the surface on
    /// the snow (so it pitches up a pipe wall), along the rail while grinding,
    /// along the velocity in the air.
    private(set) var boardForward = Vec3(0, 0, -1)
    /// Angle (radians) between the surface under you and the run's base surface:
    /// 0 on plain snow (whatever the pitch), ~1.45 on a pipe's coping.
    private(set) var surfaceSteepness = 0.0
    /// 0...1: how much you're riding a wall (gravity turns you, tilt carves
    /// relative to the surface). 0 on normal snow. Cameras can pull back on it.
    private(set) var onTransition = 0.0
    /// The feature you're on / launched off / grinding (nil on plain snow).
    private(set) var currentFeature: FeatureLine?

    // MARK: Travel frame (mountains)
    /// The steering reference (radians, slope-frame heading): the direction a
    /// level phone rides, and the centre of the ±`headingLimit` carve range.
    /// Always 0 (straight downhill) on a plain run. On a mountain trail it's the
    /// trail's direction a few metres ahead (so a level phone follows a bend);
    /// off-piste it's the natural fall line. Held while airborne.
    private(set) var travelHeading = 0.0
    /// Mountains: the trail you're on (index into `course.trails`), nil off-piste.
    private(set) var trailIndex: Int?
    var trailID: String? { trailIndex.map { course.trails[$0].id } }
    /// Direction of the nearest trail at the rider (nil off every trail's reach).
    private(set) var trailHeading: Double?
    /// Metres across the trail from its centreline (+ = right of travel).
    private(set) var trailOffset = 0.0
    /// Plan heading of the natural fall line under the rider (0 on a plain run).
    private(set) var fallLineDirection = 0.0
    /// `heading` relative to `travelHeading` (what the steering curve sets).
    var relativeHeading: Double { remainder(heading - travelHeading, 2 * .pi) }
    /// In a big air (kicker-style: toss window and slow-mo). See `isBigLaunch`.
    var isBigAir: Bool { state == .air && airKind == .kicker }

    var grabsAllowed: Bool {
        guard state == .air else { return false }
        switch trickPhase {
        case .none, .straight: return true
        default: return false
        }
    }

    var effectiveGoofy: Bool { settings.goofy != ridingSwitch }
    var speedKmh: Int { Int((speed * 3.6).rounded()) }
    var isGrinding: Bool { state == .grind }
    var heightAboveGround: Double {
        state == .air ? max(0, position.y - course.groundHeight(x: position.x, z: position.z)) : 0
    }

    // Private
    private var steerFrame = TiltFrame(gravity: Vec3(0, -0.7, -0.7))
    private var clock = 0.0
    private var nextPopupID = 0
    private(set) var frameEvents: [FeelEvent] = []
    private var earlyToss = false
    private var grabHold = 0.0
    private var grabActive: GrabZone?
    private var grabTime = 0.0
    private var bestGrab: (zone: GrabZone, time: Double)?
    private var steer = 0.0
    private var lean = 0.0
    private var bailTimer = 0.0
    private var respawnZ = 0.0
    private var respawnX = 0.0
    private var respawnSpeed = GameSim.startSpeed
    private var respawnHeading = 0.0
    private var grind = GrindState()
    private var lastGravity = Vec3(0, -0.7, -0.7)
    private var yawRate = 0.0               // rad/s of heading change (smoothed)
    private var lastEdgeSign = 0.0
    private var lastEdgeEventClock = -10.0
    private var wallDepth = 0.0
    private var lipPopBuffer: (time: Double, strength: Double)?
    private var lipCoyoteUntil = -10.0
    private var railCoyoteUntil = -10.0
    private var launchClock = -10.0
    private var lipPopped = false
    private var railContact: (index: Int, time: Double)?
    private var groundYawRef = 0.0
    private var yawAtTakeoff = 0.0
    private var takeoffByLift = false
    private var apexEmitted = false
    private var tossLiveLatest: TossRotation?
    private var playFrom = (spin: 0.0, flip: 0.0, roll: 0.0)
    private var playTo = (spin: 0.0, flip: 0.0, roll: 0.0)
    private var playT = 0.0
    private var playDuration = 1.0
    private var slowMoActive = false
    private var lastRotMag = 0.0
    private var lastRailWarn = -10.0
    private var lastRailWarnBucket = -1
    private var comboChain: [TrickCategory] = []
    private var comboNames: Set<String> = []
    private var recentTricks: [String] = []
    private var wobblePhase = 0.0
    private let features: [FeatureLine]
    /// Vertical speed of the surface you're riding on (m/s), for rollers / knuckles.
    private var groundVy = 0.0
    /// Airborne because the ground fell away (roller crest, knuckle), not a pop or a lip.
    private var naturalAir = false
    private var terrainCoyoteUntil = -10.0
    private var terrainTakeoffVy = 0.0
    /// Heading the air control treats as "straight" (a hip's sideways throw).
    private var airHeadingBias = 0.0
    /// The buffered lift is a wall pop (fires at the coping) rather than a kicker pop.
    private var lipPopOnTerrain = false
    /// Transition air (vert assist): no air steering, so it comes back in.
    private var airNoSteer = false
    private var stuckTimer = 0.0

    private struct GrindState {
        var railIndex = 0
        var kind: SlideKind?
        var sketchy = false
        var yawAtSnap = 0.0
        var yawRef = 0.0
        var spinOn = 0
        var lockTimer = 0.0
        var frame: TiltFrame?
        var drift = 0.0
        var time = 0.0
        var phase = 0.0
        /// Arc length along the rail, travel direction (+1 = start -> end) and
        /// plan offset from the rail's centre line (decays as you lock on).
        var s = 0.0
        var dirSign = 1.0
        var offset = 0.0
    }

    init(course: Course = .standard, settings: SimSettings = SimSettings()) {
        self.course = course
        self.settings = settings
        self.features = course.featureLines
        restart()
    }

    func restart() {
        state = .countdown
        countdown = 3.5
        position = Vec3(0, 0, course.startZ)
        heading = 0
        travelHeading = 0
        trailIndex = nil
        trailHeading = nil
        trailOffset = 0
        fallLineDirection = 0
        if course.hasMountain {
            position.y = course.groundHeight(x: 0, z: course.startZ)
            updateTravel(0, snap: true)
            heading = travelHeading
        }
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
        timeScale = 1
        resetFeel()
        comboChain = []
        comboNames = []
        recentTricks = []
        lastNamedCombo = nil
        lastFeature = nil
        lastLandingSpot = .none
        lastLandingNormalSpeed = 0
        currentFeature = nil
        boardForward = Vec3(0, 0, -1)
    }

    private func resetFeel() {
        landingCompression = 0
        popAnticipation = 0
        carveLean = 0
        edge = 0
        speedBoost = 0
        tuck = 0
        skid = 0
        edgeChatter = 0
        airTime = 0
        trickProgress = 0
        spinRate = 0
        steer = 0
        steerInput = 0
        lean = 0
        yawRate = 0
        assistAmount = 0
        sketchyWobble = 0
        wallDepth = 0
        lipPopBuffer = nil
        railContact = nil
        earlyToss = false
        slowMoActive = false
        lastRotMag = 0
        groundVy = 0
        naturalAir = false
        terrainCoyoteUntil = -10
        surfacePitch = 0
        surfaceUp = .unitY
        lipPopOnTerrain = false
        airNoSteer = false
        stuckTimer = 0
        onTransition = 0
        surfaceSteepness = 0
    }

    /// Test / debug hook: drop the rider onto the run already riding.
    func debugPlace(x: Double = 0, z: Double, speed: Double, heading: Double = 0,
                    calibrate gravity: Vec3 = Vec3(0, -0.7071, -0.7071)) {
        restart()
        countdown = 0
        hint = nil
        state = .riding
        position = Vec3(x, course.groundHeight(x: x, z: z), z)
        self.speed = speed
        self.heading = heading
        if course.hasMountain {
            // `heading` is absolute; the steering reference snaps to the trail here.
            travelHeading = heading
            trailIndex = nil
            updateTravel(0, snap: true)
        }
        steerFrame = TiltFrame(gravity: gravity)
    }

    /// Steering response curve: side tilt (degrees, + = right) -> steer -1...1.
    static func steerCurve(roll: Double, sensitivity: Double = 1) -> Double {
        let a = abs(roll)
        guard a > steerDeadzone else { return 0 }
        let x = clamp((a - steerDeadzone) / (steerFullTilt - steerDeadzone) * sensitivity, 0, 1)
        let y = x * (1 - steerExpo) + x * x * x * steerExpo
        return roll < 0 ? -y : y
    }

    /// Inverse of `steerCurve` (for bots / debug tilt sliders): steer -> degrees of tilt.
    static func tiltForSteer(_ s: Double, sensitivity: Double = 1) -> Double {
        let target = min(abs(s), 1)
        guard target > 0 else { return 0 }
        var x = target
        for _ in 0..<12 {
            let f = x * (1 - steerExpo) + x * x * x * steerExpo - target
            let d = (1 - steerExpo) + 3 * x * x * steerExpo
            x = clamp(x - f / d, 0, 1)
        }
        let deg = steerDeadzone + x * (steerFullTilt - steerDeadzone) / sensitivity
        return s < 0 ? -deg : deg
    }

    /// Heading swing response (1/s): quickest at mid speeds, a touch heavier at the top end.
    static func turnResponse(speed: Double) -> Double {
        let s = clamp(speed, 0, 30)
        return s < 15 ? lerp(8, 12, s / 15) : lerp(12, 10, (s - 15) / 15)
    }

    /// Air gravity multiplier from vertical speed: hang near the apex, drop snappily.
    static func airGravityProfile(_ vy: Double) -> Double {
        let a = abs(vy)
        if a < hangBand { return lerp(hangGravity, 1, a / hangBand) }
        if vy < 0 { return lerp(1, fallGravity, clamp((a - hangBand) / 3, 0, 1)) }
        return 1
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
            addPopup("RECENTERED", "", .info, weight: .minor)
        }

        updateTimeScale(realDt)
        let dt = realDt * timeScale

        switch state {
        case .countdown: updateCountdown(realDt, input)
        case .riding: updateRiding(dt, realDt, input)
        case .air: updateAir(dt, realDt, input)
        case .grind: updateGrind(dt, realDt, input)
        case .bailed: updateBailed(dt, realDt, input)
        case .finished: updateFinished(dt)
        }

        // Combo timer only runs while you're on the ground between features:
        // airs and grinds are the combo, the snow in between is the grace window.
        if state == .riding && comboTimer > 0 {
            comboTimer -= realDt
            if comboTimer <= 0 {
                comboTimer = 0
                dropCombo()
            }
        }

        // Camera counter-rotation: while sliding you're holding the phone turned
        // ~90°, so rotate the view back to keep the horizon level.
        let rollTarget = state == .grind ? remainder(input.yawSinceLift - grind.yawRef, 360) : 0
        cameraRoll = approach(cameraRoll, rollTarget, rate: 10, dt: realDt)

        // Decaying feel values.
        landingCompression = approach(landingCompression, 0, rate: 7, dt: realDt)
        speedBoost = approach(speedBoost, 0, rate: 2.2, dt: realDt)
        sketchyWobble = approach(sketchyWobble, 0, rate: 2.5, dt: realDt)
        wobblePhase += realDt * 14
        if state != .riding { popAnticipation = approach(popAnticipation, 0, rate: 10, dt: realDt) }
        if state != .air { airTime = 0 }

        let rotMag = abs(pose.spin) + abs(pose.flip) + abs(pose.roll)
        if realDt > 0 {
            let r = state == .air ? abs(rotMag - lastRotMag) / realDt : 0
            spinRate = approach(spinRate, r, rate: 18, dt: realDt)
        }
        lastRotMag = rotMag

        if slowMoBlend > 0.5 { slowMoActive = true }
        if slowMoActive && slowMoBlend < 0.05 {
            slowMoActive = false
            emit(.slowMoEnd)
        }

        pose.faceLeft = effectiveGoofy
        return frameEvents
    }

    // MARK: Time scale

    private func targetTimeScale() -> Double {
        guard state == .air else { return 1 }
        switch trickPhase {
        case .window: return Self.windowTimeScale
        case .tossing: return airKind == .kicker ? Self.tossTimeScale : Self.ollieSpinTimeScale
        case .playing:
            let low = airKind == .kicker ? Self.playTimeScale : Self.ollieSpinTimeScale
            // Hold the slow-mo through the first part of the rotation, then ease out
            // so you're back at full speed for the stomp.
            let p = clamp((trickProgress - 0.3) / 0.7, 0, 1)
            return lerp(low, 1, p * p * (3 - 2 * p))
        default: return 1
        }
    }

    private func updateTimeScale(_ realDt: Double) {
        let target = targetTimeScale()
        let rate = target < timeScale ? 22.0 : 9.0
        timeScale = approach(timeScale, target, rate: rate, dt: realDt)
        if abs(timeScale - target) < 0.002 { timeScale = target }
    }

    // MARK: Countdown

    private func updateCountdown(_ realDt: Double, _ input: SimInput) {
        let before = countdown
        countdown -= realDt
        for n in [3, 2, 1] where before > Double(n) && countdown <= Double(n) {
            emit(.countdownTick(n))
        }
        if countdown > 3 {
            hint = "HOLD STILL"
        } else if countdown > 0 {
            hint = "\(Int(countdown.rounded(.up)))"
        } else {
            steerFrame = TiltFrame(gravity: input.gravity)
            state = .riding
            speed = Self.startSpeed
            hint = nil
            emit(.go)
        }
    }

    // MARK: Riding

    private func readSteering(_ input: SimInput, _ realDt: Double) {
        var authority = 1.0
        if regripTimer > 0 {
            authority = regripTimer > Self.regripRamp ? 0 : 1 - regripTimer / Self.regripRamp
        }
        if input.inFreefall { authority = 0 }
        // Right edge dipped = positive roll = carve right. No auto-recenter here:
        // a drifting neutral made gentle carves "unwind" into the opposite turn.
        let rawRoll = steerFrame.roll(input.gravity)
        let rawPitch = steerFrame.pitch(input.gravity)
        var roll = rawRoll
        if settings.invertSteer { roll = -roll }
        let target = Self.steerCurve(roll: roll, sensitivity: settings.sensitivity) * authority
        steer = approach(steer, target, rate: Self.steerFilterRate, dt: realDt)
        steerInput = steer

        // Nose down (pitch negative) = tuck, nose up = brake.
        let pitch = -rawPitch
        let p = abs(pitch) < 4 ? 0 : (pitch - 4 * (pitch > 0 ? 1 : -1))
        let leanTarget = clamp(p / 16, -1, 1) * authority
        lean = approach(lean, leanTarget, rate: 12, dt: realDt)
    }

    private func updateRegrip(_ realDt: Double, _ input: SimInput) {
        guard regripTimer > 0 else { return }
        let before = regripTimer
        regripTimer = max(0, regripTimer - realDt)
        hint = regripTimer > Self.regripRamp ? "REGRIP" : nil
        if before > Self.regripRamp && regripTimer <= Self.regripRamp {
            // Only recenter if the grip actually changed a lot (e.g. you caught
            // it upside down). Otherwise we'd lock in whatever carve you're in.
            if abs(steerFrame.roll(input.gravity)) > 35 || abs(steerFrame.pitch(input.gravity)) > 35 {
                steerFrame = TiltFrame(gravity: input.gravity)
            }
        }
    }

    /// Unit tangent of the surface along plan heading `h` (slope frame).
    private func surfaceDir(_ h: Double, _ sp: SurfacePoint) -> Vec3 {
        let px = sin(h), pz = -cos(h)
        return Vec3(px, sp.hx * px + sp.hz * pz, pz).normalized
    }

    /// Frame-space gravity (true, unscaled).
    private var frameGravity: Vec3 {
        Vec3(0, -Self.gravityAccel * cos(course.slopeAngle), -Self.gravityAccel * sin(course.slopeAngle))
    }

    /// Plan heading of the fall line on a surface (where gravity pulls you along it).
    private func fallLineHeading(_ sp: SurfacePoint) -> Double {
        let G = frameGravity
        let gt = G - sp.normal * G.dot(sp.normal)
        guard hypot(gt.x, gt.z) > 1e-6 else { return heading }
        return atan2(gt.x, -gt.z)
    }

    /// Angle between the surface and the run's base surface under it (0 on plain
    /// snow, whatever the run's pitch).
    /// `h` clamped to ±`lim` of the steering reference (`travelHeading`). Plain
    /// `clamp(h, -lim, lim)` on a plain run.
    private func relClamp(_ h: Double, _ lim: Double) -> Double {
        guard course.hasMountain else { return clamp(h, -lim, lim) }
        let R = travelHeading
        return remainder(R + clamp(remainder(h - R, 2 * .pi), -lim, lim), 2 * .pi)
    }

    private func relSteepness(_ sp: SurfacePoint, x: Double, z: Double) -> Double {
        acos(clamp(sp.normal.dot(course.naturalNormal(x: x, z: z)), -1, 1))
    }

    /// Plain snow on the frame-flat run, legacy mounds and kicker ramps ride the
    /// original (tuned) model: horizontal speed, terrain slope as a climb term.
    /// Analytic shapes and pitched sections ride the full surface model.
    private func ridesLegacy(_ sp: SurfacePoint, onKicker: Bool) -> Bool {
        onKicker || (sp.shape == nil && abs(course.baseSlope(atZ: position.z)) < 1e-9 && !course.hasMountain)
    }

    /// Mountains: follow the trail / fall line under the rider with the steering
    /// reference. `snap` jumps straight to it (restart, respawn). No-op (and
    /// `travelHeading` stays 0) on a plain run.
    private func updateTravel(_ dt: Double, snap: Bool = false) {
        guard course.hasMountain else { return }
        let look = clamp(speed * 0.35, 3, 12)
        let ref = course.travelReference(x: position.x, z: position.z, heading: snap ? travelHeading : heading,
                                         current: trailIndex, lookahead: look)
        fallLineDirection = course.fallLine(x: position.x, z: position.z).heading
        trailIndex = ref.trail
        if let smp = ref.sample {
            trailHeading = smp.heading
            trailOffset = smp.offset
        } else {
            trailHeading = nil
            trailOffset = 0
        }
        let d = remainder(ref.heading - travelHeading, 2 * .pi)
        if snap || dt <= 0 {
            if snap { travelHeading = ref.heading }
            return
        }
        let step = clamp(d * (1 - exp(-Self.travelFollowRate * dt)), -Self.travelMaxRate * dt, Self.travelMaxRate * dt)
        travelHeading = remainder(travelHeading + step, 2 * .pi)
    }

    private func updateRiding(_ dt: Double, _ realDt: Double, _ input: SimInput) {
        updateRegrip(realDt, input)
        readSteering(input, realDt)
        groundYawRef = input.yawSinceLift

        let onKickerIndex = course.kickerIndex(atX: position.x, z: position.z)
        let onKicker = onKickerIndex.map { course.kickers[$0] }
        var sp = course.surface(x: position.x, z: position.z)
        let legacy = ridesLegacy(sp, onKicker: onKicker != nil)
        let shape = sp.shape.map { course.shapes[$0] }
        let steepRel = relSteepness(sp, x: position.x, z: position.z)
        let wallK = legacy ? 0 : smoothstep(Self.wallStart, Self.wallFull, steepRel)
        onTransition = wallK
        surfaceSteepness = steepRel

        for e in input.events {
            switch e {
            case .lift:
                if onKicker != nil {
                    // Pop timing forgiveness: remember it, it fires at the lip.
                    lipPopBuffer = (clock, input.liftStrength)
                    lipPopOnTerrain = false
                } else if let rc = railContact {
                    railContact = nil
                    yawAtTakeoff = input.yawSinceLift
                    snapToRail(rc.index, yaw: 0, late: true)
                    return
                } else if let s = shape, s.kind.vertAssist, steepRel > rad(35),
                          surfaceDir(heading, sp).y > 0.25 {
                    // Climbing a pipe / quarterpipe wall: the pop fires at the coping.
                    lipPopBuffer = (clock, input.liftStrength)
                    lipPopOnTerrain = true
                } else {
                    ollie(strength: input.liftStrength, input: input)
                    return
                }
            case .tossStart:
                if onKicker != nil { earlyToss = true }
            default: break
            }
        }
        // A buffered wall pop that never reached the coping: pop where you are.
        if lipPopOnTerrain, let b = lipPopBuffer, clock - b.time > Self.lipPopEarly {
            lipPopBuffer = nil
            lipPopOnTerrain = false
            ollie(strength: b.strength, input: input)
            return
        }

        // --- Steering: tilt picks which way the board points (level = straight
        // downhill). Response curve -> soft walls -> feature assist -> eased swing.
        // On a mountain "straight" is the trail's direction (`travelHeading`, 0 on
        // a plain run): the carve range, walls and assist are all relative to it.
        updateTravel(dt)
        let R = travelHeading
        let grad = course.terrainGradient(x: position.x, z: position.z)
        var target = R + steer * Self.maxCarve
        target = applySoftWalls(target)
        target = applyAssist(target)
        // Banks (and the sloped sides of features) push you down their fall line,
        // so riding up a berm turns you back across the hill. On real walls the
        // gravity turn below takes over.
        if legacy && onKicker == nil && abs(grad.hx) > 0.08 {
            target -= clamp(grad.hx * Self.bankSteer, -0.9, 0.9)
        }
        if course.hasMountain && onKicker == nil && sp.shape == nil {
            // Natural side slope across the line of travel (a trail's sidewalls, a
            // cross-slope or banked bend): it turns you down it, like a berm, so you
            // drift back into the trail instead of riding up the bank.
            let ng = course.naturalGradient(x: position.x, z: position.z)
            let side = (ng.hx * cos(R) + ng.hz * sin(R)) * cos(course.slopeAngle)
                + sin(course.slopeAngle) * sin(R)
            let excess = abs(side) > 0.04 ? side - (side > 0 ? 0.04 : -0.04) : 0
            target -= clamp(excess * Self.naturalBankSteer, -0.6, 0.6)
        }
        // Relative to the reference, unwrapped (so ±pi never flips).
        var rt = clamp(course.hasMountain ? remainder(target - R, 2 * .pi) : target - R,
                       -Self.headingLimit, Self.headingLimit)
        target = rt + R
        let rh = course.hasMountain ? remainder(heading - R, 2 * .pi) : heading - R
        if course.hasMountain { rt = target - R }

        let rate = Self.turnResponse(speed: speed)
        var delta = (rt - rh) * (1 - exp(-rate * dt))
        let switching = rh * rt < 0 && abs(rt - rh) > 0.5
        let cap = Self.maxTurnSpeed * (switching ? Self.edgeSwitchBoost : 1) * dt
        delta = clamp(delta, -cap, cap)
        if wallK > 0.001 {
            // On walls, tilt carves (a turn rate, relative to the surface) instead
            // of picking an absolute heading, and gravity swings you down the fall
            // line: ride up a pipe wall and it brings you back down.
            delta = delta * (1 - wallK) + wallK * steer * Self.wallCarveRate * dt
            let d = surfaceDir(heading, sp)
            let G = frameGravity
            let gt = G - sp.normal * G.dot(sp.normal)
            let lat = gt - d * gt.dot(d)
            let L = lat.length
            if L > 1e-6 {
                let a = min(0.5, wallK * L / max(speed, 1.5) * dt)
                let d2 = d * cos(a) + lat * (sin(a) / L)
                if hypot(d2.x, d2.z) > 1e-6 {
                    delta += remainder(atan2(d2.x, -d2.z) - heading, 2 * .pi)
                }
            }
        }
        heading = remainder(heading + delta, 2 * .pi)
        if dt > 0 {
            yawRate = approach(yawRate, delta / dt, rate: 20, dt: realDt)
        }

        // Edge feel: lateral g gives lean + edge intensity; holding a traverse
        // still has a little edge on.
        let latAcc = speed * yawRate
        let leanTarget = clamp(deg(atan(latAcc / Self.gravityAccel)), -50, 50)
        carveLean = approach(carveLean, leanTarget, rate: 12, dt: realDt)
        let edgeTarget = clamp(0.75 * latAcc / 16 + 0.25 * steer, -1, 1)
        edge = approach(edge, edgeTarget, rate: 14, dt: realDt)
        let sign: Double = yawRate > 0 ? 1 : -1
        if abs(yawRate) > 1.2 {
            if sign != lastEdgeSign && clock - lastEdgeEventClock > 0.25 {
                emit(.edgeChange(intensity: clamp(abs(yawRate) / 4, 0.2, 1)))
                lastEdgeEventClock = clock
            }
            lastEdgeSign = sign
        } else if clock - lastEdgeEventClock > 0.8 {
            lastEdgeSign = 0
        }

        // --- Speed
        tuck = approach(tuck, max(0, lean), rate: 8, dt: realDt)
        skid = approach(skid, max(0, -lean), rate: 10, dt: realDt)
        let gs = Self.gravityAccel * sin(course.slopeAngle) * Self.groundGravityScale
        // How lined up the board is with "downhill": the run's fall line on a plain
        // run, the trail's direction on a mountain.
        let downhill = course.hasMountain ? cos(heading - R) : cos(heading)
        let drag = lerp(Self.dragCoefficient, Self.tuckDragCoefficient, tuck)
        let dir = surfaceDir(heading, sp)
        // World rise per metre along the board (+ = climbing).
        let rise = dir.y * cos(course.slopeAngle) + dir.z * sin(course.slopeAngle)
        var accel = -Self.rollingFriction - drag * speed * speed
        if legacy {
            accel += gs * downhill
            accel += tuck * Self.tuckPush
        } else if rise < 0 {
            // (Gravity itself is applied below, energy-exact, as you move.)
            accel += tuck * Self.tuckPush
        }
        accel -= skid * Self.brakeDecel
        accel -= abs(yawRate) * speed * Self.turnScrub
        accel -= wallDepth * 2.5
        if legacy && onKicker == nil {
            // Local terrain: climbing a roller / berm / step costs speed, dropping in
            // pays it back. (Kicker ramps are left out: their launch is tuned on its own.)
            let climb = grad.hx * sin(heading) - (grad.hz + course.baseSlope(atZ: position.z)) * cos(heading)
            accel -= Self.gravityAccel * cos(course.slopeAngle) * climb * Self.terrainSlopeScale
        }
        // Below cruising speed you "push" harder, so you're back up to pace fast.
        let pushOK = legacy || rise < -0.05
        if pushOK {
            accel += Self.lowSpeedPush * clamp((18 - speed) / 5, 0, 1) * max(0, downhill)
        }
        if course.hasMountain && !legacy && sp.shape == nil && rise > -0.06 && rise < 0.08
            && wallK < 0.3 && skid < 0.3 {
            // Cat tracks and gentle traverses: a small arcade skate so you never
            // stall where the trail flattens out.
            accel += Self.trailPush * clamp((Self.trailCruise - speed) / 4, 0, 1) * max(0, downhill)
        }
        speed += accel * dt
        speed = max(0, speed)

        let chatterTarget = clamp((abs(latAcc) - 18) / 30, 0, 1) * clamp(speed / Self.maxSpeed, 0, 1)
            + skid * clamp(speed / 15, 0, 1) * 0.8
        edgeChatter = approach(edgeChatter, clamp(chatterTarget, 0, 1), rate: 12, dt: realDt)

        if legacy {
            if speed > Self.maxSpeed { speed = max(Self.maxSpeed, speed - 3 * dt) }
            if downhill > 0.5 && speed < 9 && skid < 0.3 { speed = min(9, speed + 6 * dt) }

            let prevX = position.x, prevZ = position.z
            let yBefore = position.y
            position.x += sin(heading) * speed * dt
            position.z -= cos(heading) * speed * dt
            keepInsideRun(&position, bounceHeading: true)

            // Kicker launch: we were on a ramp and just went past its lip.
            if let k = onKicker, let ki = onKickerIndex, k.isPastLip(x: position.x, z: position.z) {
                launch(from: k, index: ki, input: input)
                return
            }
            let kickerHere = course.kicker(atX: position.x, z: position.z)
            if kickerHere == nil { earlyToss = false }

            // Rode straight into a steep face (the front of a step-up / landing): slam.
            let moved = hypot(position.x - prevX, position.z - prevZ)
            if kickerHere == nil && onKicker == nil && moved > 0.02 {
                let rise = course.terrainHeight(x: position.x, z: position.z) - course.terrainHeight(x: prevX, z: prevZ)
                if rise > 0.12 && rise / moved > Self.wallSlope {
                    position.x = prevX
                    position.z = prevZ
                    bail("Hit the wall", severity: 0.9)
                    return
                }
            }

            // Ground following. When the ground falls away faster than you'd fall
            // (roller crest, knuckle, end of a deck) you leave it and fly.
            let ground = course.groundHeight(x: position.x, z: position.z)
            if dt > 0 {
                let gAir = Self.gravityAccel * Self.airGravityScale * Self.airGravityProfile(groundVy) * cos(course.slopeAngle)
                let yBall = yBefore + groundVy * dt - 0.5 * gAir * dt * dt
                if ground < yBall - 0.004 && speed > 6 && kickerHere == nil {
                    takeOffNatural(y: yBall, vy: groundVy, input: input)
                    return
                }
                groundVy = clamp((ground - yBefore) / dt, -25, 25)
            }
            position.y = ground
            sp = course.surface(x: position.x, z: position.z)
        } else {
            // Full surface model: move along the 3D tangent in short substeps;
            // gravity is applied from the height you actually gained or lost (so
            // climbing can never add speed), and you leave the surface wherever it
            // curves away faster than gravity would bend your path (lips, copings,
            // crests, cliff edges).
            earlyToss = false
            let n = sp.shape != nil ? max(1, min(12, Int((speed * dt / Self.substepLength).rounded(.up)))) : 1
            let h = dt / Double(n)
            let ca = cos(course.slopeAngle), sa = sin(course.slopeAngle)
            for _ in 0..<n {
                let d0 = surfaceDir(heading, sp)
                let vel = d0 * speed
                let p0 = position
                position.x += vel.x * h
                position.z += vel.z * h
                keepInsideRun(&position, bounceHeading: true)
                let next = course.surface(x: position.x, z: position.z)
                if h > 0 && next.kicker == nil && course.kickerIndex(atX: position.x, z: position.z) == nil {
                    let gy = Self.gravityAccel * Self.airGravityScale * Self.airGravityProfile(vel.y) * ca
                    let gz = Self.gravityAccel * Self.airGravityScale * sa
                    let ball = Vec3(p0.x + vel.x * h, p0.y + vel.y * h - 0.5 * gy * h * h, p0.z + vel.z * h - 0.5 * gz * h * h)
                    let under = course.surface(x: ball.x, z: ball.z)
                    let sep = (ball.y - under.height) * under.normal.y
                    // A sharp convex edge inside one substep (coping, cliff lip):
                    // you're moving away from the new surface faster than gravity
                    // can pull you back onto it.
                    let away = speed * d0.dot(next.normal)
                    let gn = Self.gravityAccel * Self.airGravityScale * ca * max(next.normal.y, 0.1)
                    let edge = away > 0.3 + gn * h
                    if (sep > Self.takeoffSeparation || edge) && (speed > 6 || relSteepness(sp, x: p0.x, z: p0.z) > rad(40)) {
                        let lift = Vec3(ball.x, max(ball.y, under.height + 0.01), ball.z)
                        takeOffTerrain(at: lift, velocity: Vec3(vel.x, vel.y - gy * h, vel.z - gz * h), face: sp,
                                       input: input)
                        return
                    }
                }
                // Riding into a face that's too abrupt (no transition to speak of): slam.
                let d1 = surfaceDir(heading, next)
                let cosA = clamp(d0.dot(d1), -1, 1)
                let into = speed * max(0, -d0.dot(next.normal))
                if into > Self.slamImpactSpeed && cosA < cos(rad(25)) {
                    position = p0
                    bail("Hit the wall", severity: 0.9)
                    return
                }
                if cosA < cos(rad(10)) { speed *= max(0, cosA) }
                position.y = next.height
                let dw = (position.y - p0.y) * ca + (position.z - p0.z) * sa
                var v2 = speed * speed - 2 * Self.gravityAccel * dw
                if dw < 0 {
                    // The arcade pull: only on the run's own downhill, never more
                    // than 30% on top of real gravity.
                    let extra = (Self.groundGravityScale - 1) * Self.gravityAccel * sa * max(0, -(position.z - p0.z))
                    v2 += 2 * min(extra, (Self.groundGravityScale - 1) * Self.gravityAccel * -dw)
                }
                speed = sqrt(max(0, v2))
                sp = next
            }
            groundVy = speed * surfaceDir(heading, sp).y
            if speed > Self.maxSpeed { speed = max(Self.maxSpeed, speed - 3 * dt) }
            if course.hasMountain { speed = min(speed, Self.maxSpeed + Self.mountainSpeedMargin) }
            let riseNow = surfaceDir(heading, sp).dot(Vec3(0, ca, sa))
            let steepNow = relSteepness(sp, x: position.x, z: position.z)
            if downhill > 0.5 && speed < 9 && skid < 0.3 && riseNow < -0.05 && steepNow < Self.wallStart {
                speed = min(9, speed + 6 * dt)
            }
            // Stalled on a wall: slide back down its fall line.
            if steepNow > rad(30) && speed < 0.8 {
                heading = fallLineHeading(sp)
                speed = 0.8
            }
            // Stuck in the bottom of a closed bowl / ditch: put you back on the hill.
            if sp.shape != nil && speed < 1.2 && skid < 0.3 {
                stuckTimer += dt
                if stuckTimer > 3.5 {
                    stuckTimer = 0
                    bail("Stuck", severity: 0.3)
                    return
                }
            } else {
                stuckTimer = 0
            }
        }
        surfaceSteepness = relSteepness(sp, x: position.x, z: position.z)
        updateSurfaceUp(realDt)
        trackFeature()

        // Pop anticipation: last ~0.5 s before a lip.
        var anticipation = 0.0
        for k in course.kickers {
            let l = k.local(x: position.x, z: position.z)
            guard abs(l.t) <= k.width / 2 + 0.5, l.s <= k.length, l.s >= -12 else { continue }
            let along = max(speed * cos(heading - k.yaw), 1)
            let t = (k.length - l.s) / along
            anticipation = max(anticipation, clamp(1 - t / 0.5, 0, 1))
        }
        popAnticipation = approach(popAnticipation, anticipation, rate: 14, dt: realDt)

        // Rails and boxes at ground level.
        var touching: Int?
        for i in course.rails(nearX: position.x, z: position.z, radius: 1.5) {
            let r = course.rails[i]
            let c = r.closestPlan(x: position.x, z: position.z)
            guard c.before <= 0, c.after <= 0 else { continue }
            // A rail well above the snow (gap rail over a ditch) passes overhead.
            let clearance = r.point(at: c.s).y - position.y
            guard clearance < 1.8, clearance > -0.4 else { continue }
            let lateral = abs(c.lateral)
            if r.isBox || r.style == .poleJam {
                if lateral < r.width / 2 + 0.3 {
                    if c.s < (r.isBox ? 8 : 3) {
                        yawAtTakeoff = groundYawRef
                        snapToRail(i, yaw: 0, late: false)
                        return
                    } else if r.isBox {
                        bail("Hit the box", severity: 1)
                        return
                    }
                }
                if r.isBox { continue }
            }
            if lateral < 0.4 {
                touching = i
                if let rc = railContact, rc.index == i {
                    if clock - rc.time > Self.railLatePopGrace {
                        railContact = nil
                        bail("Ate the rail", severity: 0.9)
                        return
                    }
                } else {
                    railContact = (i, clock)
                }
            }
        }
        if touching == nil { railContact = nil }

        if position.z <= course.finishZ {
            state = .finished
            hint = nil
            addPopup("FINISH", "\(score) PTS", .info, weight: .big)
            emit(.finish(score: score))
            return
        }

        // Pose.
        let crouchTarget = max(tuck * 0.55, popAnticipation * 0.6)
        pose.crouch = max(approach(pose.crouch, crouchTarget, rate: 10, dt: realDt), landingCompression)
        let wobble = sketchyWobble * 18 * sin(wobblePhase)
        pose.bodyLean = approach(pose.bodyLean, clamp(carveLean * 0.7 + steer * 14 + wobble, -45, 45),
                                 rate: 12, dt: realDt)
        let skidYaw = skid * 50 * (relativeHeading < -0.05 ? -1 : 1)
        pose.slideYaw = approach(pose.slideYaw, skidYaw, rate: 10, dt: realDt)
        pose.spin = 0
        pose.flip = 0
        pose.roll = 0
        pose.grab = nil
        if regripTimer <= 0 { hint = popAnticipation > 0.35 && lipPopBuffer == nil ? "POP!" : nil }
    }

    /// Smoothly tilts the rider's "up" to the surface under the board, and keeps
    /// `boardForward` current.
    private func updateSurfaceUp(_ realDt: Double) {
        let n: Vec3
        switch state {
        case .riding:
            n = course.surfaceNormal(x: position.x, z: position.z, eps: 0.35)
            let sp = course.surface(x: position.x, z: position.z)
            boardForward = surfaceDir(heading, sp)
        case .grind:
            let r = course.rails[grind.railIndex]
            let t = r.tangent(at: grind.s) * grind.dirSign
            n = (Vec3.unitY - t * t.y).normalized
            boardForward = t
        default:
            n = .unitY
        }
        let k = 1 - exp(-14 * realDt)
        surfaceUp = (surfaceUp + (n - surfaceUp) * k).normalized
        // Nose-up pitch along the travel direction.
        let fwd = Vec3(sin(heading), 0, -cos(heading))
        surfacePitch = -atan2(surfaceUp.dot(fwd), max(surfaceUp.y, 1e-3))
    }

    /// Tracks the feature under you: `currentFeature` (+ a `featureEntered` event
    /// when it changes) and, for terrain (rollers, berms, pipes, bowls...), the
    /// feature to respawn before.
    private func trackFeature() {
        let f = course.feature(atX: position.x, z: position.z)
        setCurrentFeature(f)
        if let f = f, f.kind == .terrain { lastFeature = f }
    }

    private func setCurrentFeature(_ f: FeatureLine?) {
        if let f = f, f.id != currentFeature?.id || f.index != currentFeature?.index || f.source != currentFeature?.source {
            emit(.featureEntered(id: f.id, name: f.name))
        }
        currentFeature = f
    }

    private func takeOffNatural(y: Double, vy: Double, input: SimInput) {
        position.y = y
        velocity = Vec3(sin(heading) * speed, min(vy, 8), -cos(heading) * speed)
        state = .air
        airKind = .ollie
        trickPhase = .none
        resetAirTracking()
        naturalAir = true
        terrainTakeoffVy = max(0, vy)
        terrainCoyoteUntil = clock + Self.terrainCoyote
        yawAtTakeoff = input.yawSinceLift
        takeoffByLift = false
        pose.slideYaw = 0
    }

    /// Leaving an analytic surface (pipe / quarterpipe coping, spine ridge, ball,
    /// cliff edge, roller crest on a pitched section...). `face` = the surface
    /// you were riding just before.
    private func takeOffTerrain(at p: Vec3, velocity v: Vec3, face: SurfacePoint, input: SimInput) {
        position = p
        velocity = v
        // The shape you left (on a cliff's flat top the profile hasn't started
        // yet, so look where you're flying off to).
        let shapeIdx = face.shape ?? course.surface(x: p.x, z: p.z).shape ?? course.shapes(atX: p.x, z: p.z).first
        let shape = shapeIdx.map { course.shapes[$0] }
        state = .air
        airKind = .ollie
        trickPhase = .none
        resetAirTracking()
        naturalAir = true
        terrainTakeoffVy = max(0, v.y)
        terrainCoyoteUntil = clock + Self.terrainCoyote
        yawAtTakeoff = input.yawSinceLift
        takeoffByLift = false
        pose.slideYaw = 0
        // Vert assist: off a (near-)vertical pipe / quarterpipe / bowl wall, square
        // the air up so it comes back down into the transition, not onto the deck.
        let faceSteep = relSteepness(face, x: p.x, z: p.z)
        var vertTakeoff = false
        if let s = shape, s.kind.vertAssist, faceSteep > Self.vertAssistSteepness {
            let nh = Vec3(face.normal.x, 0, face.normal.z)
            let l = nh.length
            if l > 1e-3 {
                let u = nh * (1 / l)
                let c = velocity.x * u.x + velocity.z * u.z
                velocity.x += (Self.vertAssistInward - c) * u.x
                velocity.z += (Self.vertAssistInward - c) * u.z
            }
            airNoSteer = true
            vertTakeoff = true
        }
        // Spine transfer assist: off the ridge, trim the drift across it so the
        // air comes down on the far transition instead of the flat beyond it.
        if let s = shape, case .spine(let g) = s.geometry, faceSteep > rad(35) {
            let nh = Vec3(face.normal.x, 0, face.normal.z)
            let l = nh.length
            if l > 1e-3 {
                let u = nh * (-1 / l)       // across the ridge, toward the far side
                let c = velocity.x * u.x + velocity.z * u.z
                let gy = Self.gravityAccel * Self.airGravityScale * cos(course.slopeAngle)
                let T = max(0.3, 2 * max(velocity.y, 0) / gy)
                let gu = Self.gravityAccel * Self.airGravityScale * sin(course.slopeAngle) * -u.z
                let want = clamp((g.wall.run * 0.6 - 0.5 * gu * T * T) / T, -3, max(c, 0.5))
                velocity.x += (want - c) * u.x
                velocity.z += (want - c) * u.z
                airNoSteer = true
            }
        }
        var popped = false
        if lipPopOnTerrain, let b = lipPopBuffer, clock - b.time <= Self.lipPopEarly {
            velocity.y += lipPop(strength: b.strength, timing: clock - b.time)
            popped = true
            naturalAir = false
            takeoffByLift = true
        }
        lipPopBuffer = nil
        lipPopOnTerrain = false
        if vertTakeoff { capVertAir() }
        let f = shapeIdx.flatMap { course.featureLine(shape: $0) }
        if isBigLaunch(shape: shape, steepness: faceSteep, natural: !popped) {
            promoteToBigAir(feature: f, popped: popped)
        }
    }

    /// The big-air rule: launches that open the slow-mo toss window like a kicker.
    ///  * off a transition (surface steeper than 20°) of a "big air" shape (pipe,
    ///    quarterpipe, spine, ball, bowl, bank, wallride, cliff...) with a
    ///    predicted airtime of at least `bigAirTime` (0.85 s), or
    ///  * off a drop (cliff, pillow line) with at least `bigAirTime`, or
    ///  * any natural (un-popped) takeoff with at least `dropAirTime` (1.2 s) of
    ///    air (cliff drops, big rollovers).
    /// Moguls, gullies and berms never count; ollies on plain snow never count.
    private func isBigLaunch(shape: TerrainShape?, steepness: Double, natural: Bool) -> Bool {
        if let s = shape, !s.kind.bigAir { return false }
        let t = predictAirTime()
        if shape != nil && steepness > Self.bigAirMinSteepness && t >= Self.bigAirTime { return true }
        if let s = shape, s.kind.isDrop, t >= Self.bigAirTime { return true }
        return natural && t >= Self.dropAirTime
    }

    private func promoteToBigAir(feature: FeatureLine?, popped: Bool) {
        airKind = .kicker
        trickPhase = .window(remaining: Self.kickerWindow)
        naturalAir = false
        terrainCoyoteUntil = -10
        launchClock = clock
        if let f = feature { lastFeature = f }
        emit(.kickerLaunch(speed: velocity.length))
        emit(.slowMoStart)
        if !popped && !lipPopped { lipCoyoteUntil = clock + Self.lipCoyote }
        earlyToss = false
    }

    /// Soft walls: the last few metres before the edge of the run gently steer
    /// you back in and scrub a little speed (deep powder), so you rarely hit the
    /// hard limit.
    private func applySoftWalls(_ target: Double) -> Double {
        let limit = course.halfWidth - 0.8
        let zone = 4.5
        let a = abs(position.x)
        guard a > limit - zone else {
            wallDepth = 0
            return target
        }
        let depth = clamp((a - (limit - zone)) / zone, 0, 1)
        wallDepth = depth
        let outward: Double = position.x > 0 ? 1 : -1
        return target - outward * depth * depth * 1.4
    }

    /// Steering assist: when you're roughly lined up with a feature and not
    /// steering hard, gently pull onto its line. Hard input always wins.
    private func applyAssist(_ target: Double) -> Double {
        assistAmount = 0
        let input = abs(steer)
        guard input < Self.assistReleaseSteer else { return target }
        if course.hasMountain { return applyTrailAssist(target, input: input) }
        var best: FeatureLine?
        for f in features where f.kind != .terrain {
            let dz = position.z - f.zStart
            guard dz >= 2, dz <= 42, abs(position.x - f.x) < Self.assistCapture(f) else { continue }
            if best == nil || dz < position.z - best!.zStart { best = f }
        }
        guard let f = best else { return target }
        let capture = Self.assistCapture(f)
        let off = position.x - f.x
        let aimX: Double
        switch f.kind {
        case .kicker, .hip:
            let inner = max(0, f.halfWidth - 1.3)
            aimX = f.x + clamp(off, -inner, inner)
        case .rail:
            aimX = f.x
        case .box:
            aimX = f.x + clamp(off, -f.halfWidth * 0.4, f.halfWidth * 0.4)
        case .terrain:
            return target
        }
        let dz = position.z - f.zStart
        let aimHeading = atan2(aimX - position.x, max(dz * 0.5, 4))
        let falloff = 1 - abs(off) / capture
        let distFade = dz > 30 ? clamp((42 - dz) / 12, 0, 1) : 1
        let w = Self.assistStrength * (1 - input / Self.assistReleaseSteer) * (0.35 + 0.65 * falloff) * distFade
        assistAmount = w
        return lerp(target, aimHeading, w)
    }

    /// `applyAssist` on a mountain: the same pull, measured along each feature's
    /// own axis (features sit at any angle on a winding trail).
    private func applyTrailAssist(_ target: Double, input: Double) -> Double {
        var best: FeatureLine?
        var bestAhead = 0.0
        for f in features where f.kind != .terrain {
            let l = f.entryLocal(x: position.x, z: position.z)
            guard l.ahead >= 2, l.ahead <= 42, abs(l.lateral) < Self.assistCapture(f) else { continue }
            // Only when you're riding roughly along its axis.
            guard abs(remainder(heading - f.axisYaw, 2 * .pi)) < 1.0 else { continue }
            if best == nil || l.ahead < bestAhead { best = f; bestAhead = l.ahead }
        }
        guard let f = best else { return target }
        let capture = Self.assistCapture(f)
        let l = f.entryLocal(x: position.x, z: position.z)
        let off = l.lateral
        let aimLat: Double
        switch f.kind {
        case .kicker, .hip:
            let inner = max(0, f.halfWidth - 1.3)
            aimLat = clamp(off, -inner, inner)
        case .rail:
            aimLat = 0
        case .box:
            aimLat = clamp(off, -f.halfWidth * 0.4, f.halfWidth * 0.4)
        case .terrain:
            return target
        }
        let aimHeading = f.axisYaw + atan2(aimLat - off, max(l.ahead * 0.5, 4))
        let falloff = 1 - abs(off) / capture
        let distFade = l.ahead > 30 ? clamp((42 - l.ahead) / 12, 0, 1) : 1
        let w = Self.assistStrength * (1 - input / Self.assistReleaseSteer) * (0.35 + 0.65 * falloff) * distFade
        assistAmount = w
        return target + remainder(aimHeading - target, 2 * .pi) * w
    }

    static func assistCapture(_ f: FeatureLine) -> Double {
        switch f.kind {
        case .kicker, .hip: return f.halfWidth + 3.5
        case .rail: return 3.2
        case .box: return f.halfWidth + 3.0
        case .terrain: return 0
        }
    }

    private func keepInsideRun(_ p: inout Vec3, bounceHeading: Bool) {
        let limit = course.halfWidth - 0.8
        if abs(p.x) > limit {
            p.x = limit * (p.x > 0 ? 1 : -1)
            if bounceHeading && (heading * p.x) > 0 {
                // Slide along the wall instead of pinballing off it.
                heading *= 0.25
                speed *= 0.985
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
        airTime = 0
        apexEmitted = false
        trickProgress = 0
        tossLiveLatest = nil
        lipPopped = false
        lipCoyoteUntil = -10
        railCoyoteUntil = -10
        railContact = nil
        naturalAir = false
        terrainCoyoteUntil = -10
        terrainTakeoffVy = 0
        airHeadingBias = 0
        airNoSteer = false
    }

    private func ollieVy(_ strength: Double) -> Double {
        lerp(Self.ollieMinVy, Self.ollieMaxVy, clamp(strength, 0, 1))
    }

    private func ollie(strength: Double, input: SimInput) {
        let sp = course.surface(x: position.x, z: position.z)
        let onKicker = course.kickerIndex(atX: position.x, z: position.z) != nil
        if ridesLegacy(sp, onKicker: onKicker) {
            // Popping off the up-slope of a roller adds the ground's own upward speed.
            let vy = ollieVy(strength) + max(0, groundVy) * Self.rollerPopGain
            velocity = Vec3(sin(heading) * speed, vy, -cos(heading) * speed)
        } else {
            // Pop off the surface: along its normal on gentle terrain, half way to
            // straight up on walls (so a wall pop goes up, not sideways).
            let d = surfaceDir(heading, sp)
            let steepRel = relSteepness(sp, x: position.x, z: position.z)
            let popDir = steepRel < rad(30) ? sp.normal : (sp.normal + Vec3.unitY).normalized
            velocity = d * speed + popDir * ollieVy(strength)
        }
        state = .air
        airKind = .ollie
        trickPhase = .none
        resetAirTracking()
        yawAtTakeoff = 0
        takeoffByLift = true
        pose.crouch = 0.4
        pose.slideYaw = 0
        emit(.ollie(strength: clamp(strength, 0, 1)))
        lipPopBuffer = nil
        lipPopOnTerrain = false
        // Popping off a transition (spine, ball, bank, wall) can be a big air.
        let steepHere = relSteepness(sp, x: position.x, z: position.z)
        if let si = sp.shape, steepHere > Self.bigAirMinSteepness {
            lipPopped = true
            if isBigLaunch(shape: course.shapes[si], steepness: steepHere, natural: false) {
                promoteToBigAir(feature: course.featureLine(shape: si), popped: true)
            }
        }
        // The same flick can start a spin-in-hand straight away.
        if input.events.contains(.tossStart) { beginToss() }
    }

    /// Extra pop at a kicker lip. `timing` = real seconds between the lift and the lip.
    private func lipPop(strength: Double, timing: Double) -> Double {
        let perfect = abs(timing) <= Self.perfectPopWindow
        var extra = lerp(Self.lipPopMinVy, Self.lipPopMaxVy, clamp(strength, 0, 1))
        if perfect { extra *= Self.perfectPopMultiplier }
        lipPopped = true
        emit(.ollie(strength: clamp(strength, 0, 1)))
        if perfect {
            emit(.perfectPop)
            addPopup("PERFECT POP", "", .info, weight: .minor)
        }
        return extra
    }

    private func launch(from k: Kicker, index: Int, input: SimInput) {
        // Only the part of your speed going up the ramp gets launched.
        let along = max(0.3, cos(heading - k.yaw))
        var vy = speed * along * k.rampSlope * 1.2
        // On a pitched section the whole ramp tilts with the base surface.
        if course.hasMountain {
            // ... and on a mountain with the natural surface (the pad under it).
            let ng = course.naturalGradient(x: position.x, z: position.z)
            vy += speed * (ng.hx * sin(heading) - ng.hz * cos(heading))
            position.y = course.naturalHeight(x: position.x, z: position.z) + k.lipHeight
        } else {
            vy -= speed * cos(heading) * course.baseSlope(atZ: k.zLip)
            position.y = course.baseHeight(atZ: k.zLip) + k.lipHeight
        }
        lastFeature = course.featureLine(kicker: index)
        setCurrentFeature(lastFeature)
        state = .air
        airKind = .kicker
        resetAirTracking()
        if k.isHip {
            // Hips throw you the way the ramp points, and the air keeps that line.
            let before = heading
            if course.hasMountain {
                let R = travelHeading
                let h = heading + remainder(k.yaw - heading, 2 * .pi) * Self.hipDeflect
                heading = remainder(R + clamp(remainder(h - R, 2 * .pi), -Self.headingLimit, Self.headingLimit), 2 * .pi)
                airHeadingBias = remainder(heading - before, 2 * .pi)
            } else {
                heading = clamp(heading + (k.yaw - heading) * Self.hipDeflect, -Self.headingLimit, Self.headingLimit)
                airHeadingBias = heading - before
            }
        }
        launchClock = clock
        yawAtTakeoff = input.yawSinceLift
        takeoffByLift = false
        emit(.kickerLaunch(speed: speed))
        if let b = lipPopBuffer, clock - b.time <= Self.lipPopEarly {
            vy += lipPop(strength: b.strength, timing: clock - b.time)
        } else if input.events.contains(.lift) {
            vy += lipPop(strength: input.liftStrength, timing: 0)
        } else {
            lipCoyoteUntil = clock + Self.lipCoyote
        }
        lipPopBuffer = nil
        velocity = Vec3(sin(heading) * speed, vy, -cos(heading) * speed)
        pose.slideYaw = 0
        emit(.slowMoStart)
        if earlyToss && input.inFreefall {
            trickPhase = .window(remaining: Self.kickerWindow)
            beginToss()
        } else {
            trickPhase = .window(remaining: Self.kickerWindow)
        }
        earlyToss = false
    }

    // MARK: Air

    private func beginToss() {
        trickPhase = .tossing
        tossLiveLatest = nil
        trickProgress = 0
        hint = nil
        emit(.tossStart)
    }

    private func catchToss(_ rot: TossRotation) {
        let trick = TrickBook.classify(rot, goofy: effectiveGoofy, ridingSwitch: ridingSwitch)
        trickPhase = .playing(trick, rawSpin: rot.z, rawFlip: rot.x, rawRoll: rot.y)
        emit(.tossCatch(quality: trick.quality))
        endGrab()
        playFrom = (pose.spin, pose.flip, pose.roll)
        if trick.quality == .bail {
            playTo = (rot.z, rot.x, rot.y)
        } else {
            playTo = (trick.spin, trick.flip, trick.roll)
        }
        let deltaDeg = max(abs(playTo.spin - playFrom.spin), abs(playTo.flip - playFrom.flip),
                           abs(playTo.roll - playFrom.roll))
        let remaining = predictAirTime()
        playDuration = clamp(min(remaining * 0.88, 0.25 + 0.6 * deltaDeg / 360), 0.08, 3)
        playT = 0
        trickProgress = 0
    }

    private func updateAir(_ dt: Double, _ realDt: Double, _ input: SimInput) {
        airTime += dt

        // Late pops: coyote time off a kicker lip or the end of a rail.
        if input.events.contains(.lift) {
            if airKind == .kicker && !lipPopped && clock <= lipCoyoteUntil {
                velocity.y += lipPop(strength: input.liftStrength, timing: clock - launchClock)
                lipCoyoteUntil = -10
            } else if airKind == .ollie && clock <= railCoyoteUntil {
                velocity.y = max(velocity.y, lerp(Self.railPopMinVy, Self.railPopMaxVy, input.liftStrength))
                railCoyoteUntil = -10
                yawAtTakeoff = 0
                takeoffByLift = true
                emit(.ollie(strength: clamp(input.liftStrength, 0, 1)))
            } else if naturalAir && clock <= terrainCoyoteUntil {
                // Popped right as the roller crest / knuckle threw you: full pop on top.
                let pop = ollieVy(input.liftStrength) + terrainTakeoffVy * Self.rollerPopGain
                velocity.y = max(velocity.y, pop)
                terrainCoyoteUntil = -10
                naturalAir = false
                yawAtTakeoff = 0
                takeoffByLift = true
                emit(.ollie(strength: clamp(input.liftStrength, 0, 1)))
            }
        }

        updateTrickPhase(dt, realDt, input)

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
            pose.spin = approach(pose.spin, 0, rate: 10, dt: realDt)
        } else {
            pose.grab = nil
        }
        pose.slideYaw = approach(pose.slideYaw, 0, rate: 10, dt: realDt)
        let wobble = sketchyWobble * 18 * sin(wobblePhase)
        pose.bodyLean = approach(pose.bodyLean, steer * 10 + wobble, rate: 6, dt: realDt)

        // Air control: a little steering on straight airs (lines up landings and rails).
        let canSteer = (trickPhase == .none || trickPhase == .straight) && !airNoSteer
        if canSteer && !input.inFreefall {
            readSteering(input, realDt)
            let h = atan2(velocity.x, -velocity.z)
            // Level = keep the line you took off on (a hip's throw included).
            let R = travelHeading
            let target = R + clamp(steer * Self.maxCarve + airHeadingBias, -Self.headingLimit, Self.headingLimit)
            let err = course.hasMountain ? remainder(target - h, 2 * .pi) : target - h
            let turn = clamp(err * 3, -0.9, 0.9) * dt
            let c = cos(turn), s = sin(turn)
            let vx = velocity.x, vz = velocity.z
            // Rotate the horizontal velocity (heading measured from -z toward +x).
            velocity.x = vx * c - vz * s
            velocity.z = vx * s + vz * c
        }
        if airNoSteer {
            // Pipe / quarterpipe air: mostly vertical, keep the board's heading
            // stable (it re-reads the surface on landing).
            if hypot(velocity.x, velocity.z) > 0.8 { heading = atan2(velocity.x, -velocity.z) }
        } else {
            heading = relClamp(atan2(velocity.x, -velocity.z), Self.headingLimit)
        }
        boardForward = velocity.length > 1 ? velocity.normalized : Vec3(sin(heading), 0, -cos(heading))

        // Rail magnetism in the air: if you're close to a rail line, drift onto it.
        if airKind == .ollie || trickPhase == .straight {
            for i in course.rails(nearX: position.x, z: position.z, radius: 26) {
                let r = course.rails[i]
                let c = r.closestPlan(x: position.x, z: position.z)
                guard c.before < 22, c.after < -1 else { continue }
                let dx = -c.lateral
                let reach = r.isBox ? r.width / 2 + 3.5 : 4.0
                guard abs(dx) < reach else { continue }
                if abs(steer) > 0.6 && (steer > 0) != (dx > 0) { continue }
                // Nudge the velocity across the rail (its plan "right") toward it.
                let t = r.tangent(at: c.s)
                let tl = max(hypot(t.x, t.z), 1e-6)
                let rx = -t.z / tl, rz = t.x / tl
                let vr = velocity.x * rx + velocity.z * rz
                let nv = approach(vr, clamp(dx * 4, -6, 6), rate: 7, dt: dt)
                velocity.x += (nv - vr) * rx
                velocity.z += (nv - vr) * rz
                break
            }
        }

        // Ballistic motion in the slope frame, with hang time at the apex.
        let g = Self.gravityAccel * Self.airGravityScale
        let vyBefore = velocity.y
        velocity.y -= g * Self.airGravityProfile(velocity.y) * cos(course.slopeAngle) * dt
        velocity.z -= g * sin(course.slopeAngle) * dt
        position += velocity * dt
        keepInsideRun(&position, bounceHeading: false)

        if !apexEmitted && vyBefore > 0 && velocity.y <= 0 {
            apexEmitted = true
            let h = heightAboveGround
            if h > 0.6 { emit(.apex(height: h)) }
        }

        if (trickPhase == .tossing && airKind == .kicker) || trickPhase.isWindow {
            // Never land mid-toss / mid-window; just don't sink into the snow.
            let ground = course.groundHeight(x: position.x, z: position.z)
            if position.y < ground {
                position.y = ground
                velocity.y = max(velocity.y, 0)
            }
            return
        }

        // Land on a rail / box?
        if airKind == .ollie || trickPhase == .straight {
            for i in course.rails(nearX: position.x, z: position.z, radius: 3) {
                let r = course.rails[i]
                let tol = r.isBox ? r.width / 2 + 1.4 : 2.0
                let c = r.closestPlan(x: position.x, z: position.z)
                let t = r.tangent(at: c.s)
                let forward = velocity.x * t.x + velocity.z * t.z >= 0
                // Metres before the end you lock on at / left to slide.
                let before = forward ? c.before : c.after
                let left = forward ? r.length - c.s : c.s
                let rh = r.point(at: c.s).y
                if abs(c.lateral) < tol, before <= 1.5, left > 1,
                   position.y >= rh - 0.6, position.y <= rh + 1.5,
                   velocity.y <= 1.0 {
                    endGrab()
                    bestGrab = nil
                    snapToRail(i, yaw: input.yawSinceLift - yawAtTakeoff, late: false)
                    grind.yawRef = yawAtTakeoff
                    return
                }
            }
        }

        // Touch down: falling onto the surface, or flying into a face that rises
        // above you (coming up short on a step-up / gap).
        let ground = course.groundHeight(x: position.x, z: position.z)
        if position.y <= ground && (velocity.y <= 0 || ground - position.y > 0.25) {
            position.y = ground
            land(input: input)
        }
    }

    private func updateTrickPhase(_ dt: Double, _ realDt: Double, _ input: SimInput) {
        var caught: TossRotation?
        var cancelled = false
        for e in input.events {
            if case .tossCatch(let rot, _) = e { caught = rot }
            if e == .tossCancel { cancelled = true }
        }

        switch trickPhase {
        case .window(let remaining):
            hint = "TOSS IT!"
            if let rot = caught {
                beginToss()
                catchToss(rot)
            } else if input.inFreefall || input.events.contains(.tossStart) {
                beginToss()
            } else if remaining - realDt <= 0 {
                trickPhase = .straight
                hint = nil
            } else {
                trickPhase = .window(remaining: remaining - realDt)
            }
        case .none where airKind == .ollie:
            // Spin-in-hand off a normal ollie / rail pop.
            if let rot = caught {
                beginToss()
                catchToss(rot)
            } else if input.events.contains(.tossStart) {
                beginToss()
            }
        default:
            break
        }

        if trickPhase == .tossing {
            hint = nil
            if let live = input.tossLive { tossLiveLatest = live }
            if let rot = caught {
                catchToss(rot)
            } else if cancelled {
                trickPhase = airKind == .kicker ? .straight : .none
            } else if let live = tossLiveLatest {
                // Kicker: the phone is in the air and you can't watch the screen, so
                // only pre-wind (a hint of the direction) and save the full rotation
                // for the playback right after the catch, when you're looking.
                // Ollie spin-in-hand: you can see it, so mirror it 1:1.
                let kicker = airKind == .kicker
                let f = kicker ? 0.2 : 1.0
                let cap = kicker ? 60.0 : 3600
                pose.spin = approach(pose.spin, clamp(live.z * f, -cap, cap), rate: 16, dt: realDt)
                pose.flip = approach(pose.flip, clamp(live.x * f, -cap, cap), rate: 16, dt: realDt)
                pose.roll = approach(pose.roll, clamp(live.y * f, -cap, cap), rate: 16, dt: realDt)
            }
            pose.crouch = approach(pose.crouch, 0.8, rate: 8, dt: realDt)
        }

        if case .playing = trickPhase {
            hint = nil
            playT += dt
            let p = clamp(playT / playDuration, 0, 1)
            trickProgress = p
            // Ease-out: whip through the rotation, settle just before touchdown.
            let e = 1 - pow(1 - p, 2.6)
            pose.spin = lerp(playFrom.spin, playTo.spin, e)
            pose.flip = lerp(playFrom.flip, playTo.flip, e)
            pose.roll = lerp(playFrom.roll, playTo.roll, e)
            // Tuck through the rotation, extend to spot the landing.
            pose.crouch = approach(pose.crouch, p < 0.85 ? 0.75 : 0.35, rate: 8, dt: realDt)
        }
    }

    private func endGrab() {
        if let active = grabActive {
            if bestGrab == nil || grabTime > bestGrab!.time {
                bestGrab = (active, grabTime)
            }
            emit(.grabEnd(seconds: grabTime))
        }
        grabActive = nil
        grabHold = 0
        grabTime = 0
    }

    /// Height (m) a vertical speed `vy` carries you above where you are, with the
    /// air gravity profile (hang near the apex).
    static func apexHeight(vy: Double, slopeAngle: Double) -> Double {
        guard vy > 0 else { return 0 }
        let g = gravityAccel * airGravityScale * cos(slopeAngle)
        let n = 64
        let dv = vy / Double(n)
        var h = 0.0
        for i in 0..<n {
            let v = (Double(i) + 0.5) * dv
            h += v * dv / (g * airGravityProfile(v))
        }
        return h
    }

    /// Vert air cap: softly compresses the height of an air off a pipe /
    /// quarterpipe / bowl coping toward `vertAirMax` (see the constants).
    private func capVertAir() {
        let vy = velocity.y
        let h = Self.apexHeight(vy: vy, slopeAngle: course.slopeAngle)
        let knee = Self.vertAirKnee, span = Self.vertAirMax - Self.vertAirKnee
        guard h > knee else { return }
        let want = knee + span * (1 - exp(-(h - knee) / span))
        // Invert apexHeight by bisection.
        var lo = 0.0, hi = vy
        for _ in 0..<30 {
            let mid = (lo + hi) / 2
            if Self.apexHeight(vy: mid, slopeAngle: course.slopeAngle) < want { lo = mid } else { hi = mid }
        }
        velocity.y = (lo + hi) / 2
    }

    /// Seconds (sim) until we touch down, following the same gravity profile.
    private func predictAirTime() -> Double {
        let g = Self.gravityAccel * Self.airGravityScale
        let h = 1.0 / 120
        var p = position
        var v = velocity
        var t = 0.0
        while t < 4 {
            v.y -= g * Self.airGravityProfile(v.y) * cos(course.slopeAngle) * h
            v.z -= g * sin(course.slopeAngle) * h
            p += v * h
            t += h
            if v.y <= 0 && p.y <= course.groundHeight(x: p.x, z: p.z) { break }
        }
        return t
    }

    /// How the terrain itself graded a touchdown.
    private struct TerrainVerdict {
        var quality: LandingQuality = .clean
        var note: String?
    }

    private func gradeTouchdown(normal n: Vec3, normalSpeed vn: Double, spot: LandingSpot) -> TerrainVerdict {
        var v = TerrainVerdict()
        if vn >= Self.slamNormalSpeed {
            v.quality = .bail
            if n.z > 0.25 {
                v.note = "Came up short"
            } else if spot == .deck {
                v.note = "Cased it"
            } else {
                v.note = "Flat landing"
            }
        } else if spot == .knuckle {
            v.quality = .sketchy
            v.note = "KNUCKLE"
        } else if spot == .deck && vn > 4 {
            v.quality = .sketchy
            v.note = "CASED IT"
        } else if vn >= Self.hardNormalSpeed {
            v.quality = .sketchy
            v.note = "HARD LANDING"
        }
        return v
    }

    private func land(input: SimInput) {
        // Grade the touchdown against the surface: velocity into the surface normal.
        // A landing slope that matches your fall soaks it up; flat or a knuckle doesn't.
        let n = course.surfaceNormal(x: position.x, z: position.z)
        let into = velocity.dot(n)
        let vn = max(0, -into)
        let spot = course.landingSpot(x: position.x, z: position.z).spot
        lastLandingSpot = spot
        lastLandingNormalSpeed = vn
        var impact = clamp((vn - 1.5) / 11, 0, 1)
        if spot == .knuckle { impact = min(1, impact + 0.25) }
        let verdict = gradeTouchdown(normal: n, normalSpeed: vn, spot: spot)

        // Keep the speed along the surface (a steep landing turns the drop into pace).
        let tangential = velocity - n * into
        let tHoriz = sqrt(tangential.x * tangential.x + tangential.z * tangential.z)
        let horizontal = sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
        let sp = course.surface(x: position.x, z: position.z)
        let legacy = ridesLegacy(sp, onKicker: course.kickerIndex(atX: position.x, z: position.z) != nil)
        // On a wall the board can point anywhere along it; on the snow keep the
        // usual heading range.
        let gentle = legacy || relSteepness(sp, x: position.x, z: position.z) < Self.wallStart
        let lim = gentle ? Self.headingLimit : Double.pi
        if tHoriz > 1e-6 {
            heading = relClamp(atan2(tangential.x, -tangential.z), lim)
        } else {
            heading = relClamp(atan2(velocity.x, -velocity.z), Self.headingLimit)
        }
        // Legacy model: speed is horizontal; surface model: along the surface.
        speed = min((legacy ? max(horizontal, tangential.length) : tangential.length) * 0.97, Self.maxSpeed + 1)
        airNoSteer = false
        // Ground's vertical speed under you from here on (for roller / knuckle air).
        let fwd = Vec3(sin(heading), 0, -cos(heading))
        let ahead = course.groundHeight(x: position.x + fwd.x * 0.25, z: position.z + fwd.z * 0.25)
        let behind = course.groundHeight(x: position.x - fwd.x * 0.25, z: position.z - fwd.z * 0.25)
        groundVy = clamp(speed * (ahead - behind) / 0.5, -25, 25)

        // Tiny hops off the terrain (a roller you didn't pop) land quietly.
        let quietHop = naturalAir && airTime < 0.25 && verdict.quality == .clean && grabActive == nil
            && trickPhase == .none
        if quietHop {
            if impact > 0.15 { emit(.land(quality: .clean, impact: impact * 0.5)) }
            finishLanding(quality: .clean, impact: impact * 0.5)
            return
        }

        var trick: TossTrick?
        var regrip = 0.0
        switch trickPhase {
        case .playing(let t, _, _, _):
            trick = t
            regrip = airKind == .kicker ? Self.regripKicker : Self.regripOllie
        case .tossing:
            // Touched down mid-spin (ollie spin-in-hand): read what we have so far.
            let rot = tossLiveLatest ?? TossRotation(x: 0, y: 0, z: input.yawSinceLift - yawAtTakeoff)
            trick = TrickBook.classify(rot, goofy: effectiveGoofy, ridingSwitch: ridingSwitch)
            regrip = Self.regripOllie
        default:
            // Slow wrist twist that never registered as a toss: use the yaw.
            let yaw = input.yawSinceLift - yawAtTakeoff
            if airKind == .ollie && takeoffByLift && abs(yaw) >= 135 && grabActive == nil {
                trick = TrickBook.classify(TossRotation(x: 0, y: 0, z: yaw), goofy: effectiveGoofy,
                                           ridingSwitch: ridingSwitch)
                regrip = Self.regripOllie
            }
        }

        // Ollie airs: a half-hearted twist (under 135° on every axis — e.g. a
        // boardslide twist that missed the rail) is never a slam, just a wobbly landing.
        var shifty = false
        if airKind == .ollie, let t = trick, t.quality == .bail {
            let raw: TossRotation
            if case .playing(_, let rs, let rf, let rr) = trickPhase {
                raw = TossRotation(x: rf, y: rr, z: rs)
            } else {
                raw = tossLiveLatest ?? TossRotation(x: 0, y: 0, z: input.yawSinceLift - yawAtTakeoff)
            }
            if max(abs(raw.x), abs(raw.y), abs(raw.z)) < 135 {
                trick = nil
                shifty = true
            }
        }

        if let t = trick, t.quality == .bail {
            emit(.land(quality: .bail, impact: impact))
            let reason: String
            if trickPhase == .tossing {
                reason = "Still spinning"
            } else {
                reason = t.underRotated ? "Under-rotated" : "Over-rotated"
            }
            bail(reason, severity: clamp(0.6 + t.residual / 300, 0.6, 1))
            return
        }
        if verdict.quality == .bail {
            emit(.land(quality: .bail, impact: impact))
            bail(verdict.note ?? "Slammed", severity: 1)
            return
        }
        let terrainSketchy = verdict.quality == .sketchy
        if let note = verdict.note, terrainSketchy { addPopup(note, "", .sketchy, weight: .minor) }

        let quality: LandingQuality
        if let t = trick {
            quality = terrainSketchy ? .sketchy : t.quality
            let perfect = t.perfect && !terrainSketchy
            emit(.land(quality: quality, impact: impact))
            if perfect { emit(.perfectLanding) }
            award(t.name, t.points, quality: quality, category: TrickBook.category(of: t), perfect: perfect)
            if t.switchesStance { ridingSwitch.toggle() }
            regripTimer = max(regripTimer, regrip)
            if perfect {
                boost(Self.perfectLandBoost)
            } else if quality == .clean {
                boost(Self.cleanLandBoost)
            } else {
                speed = max(8, speed - Self.sketchyLandLoss)
                sketchyWobble = 1
            }
        } else {
            if grabActive != nil {
                emit(.land(quality: .bail, impact: impact))
                bail("Held the grab too long", severity: 0.8)
                return
            }
            endGrab()
            quality = (shifty || terrainSketchy) ? .sketchy : .clean
            emit(.land(quality: quality, impact: impact))
            if quality == .sketchy {
                sketchyWobble = 1
                regripTimer = max(regripTimer, Self.regripOllie)
            }
            if terrainSketchy { speed = max(8, speed - Self.sketchyLandLoss) }
            if let g = bestGrab {
                award(TrickBook.grabName(g.zone, goofy: effectiveGoofy), TrickBook.grabPoints(holdTime: g.time),
                      quality: quality, category: .grab)
                if quality == .clean { boost(Self.cleanLandBoost * 0.7) }
            } else if airKind == .kicker {
                award("Straight Air", 50, quality: quality, category: .air)
            }
        }
        finishLanding(quality: quality, impact: impact)
    }

    private func finishLanding(quality: LandingQuality, impact: Double) {
        landingCompression = clamp(0.25 + impact * 0.75 + (quality == .sketchy ? 0.2 : 0), 0, 1)
        if naturalAir && airTime < 0.25 { landingCompression = min(landingCompression, 0.3) }
        pose.crouch = max(pose.crouch, landingCompression)
        pose.spin = 0
        pose.flip = 0
        pose.roll = 0
        pose.grab = nil
        trickPhase = .none
        trickProgress = 0
        state = .riding
        airTime = 0
        yawRate = 0
        naturalAir = false
    }

    private func boost(_ amount: Double) {
        let before = speed
        speed = min(speed + amount, Self.maxSpeed + 1.5)
        let added = speed - before
        if added > 0.05 {
            speedBoost = clamp(added / Self.perfectLandBoost, 0.3, 1)
            emit(.speedBoost(amount: added))
        }
    }

    // MARK: Rails

    /// `yaw`: degrees the phone turned flat since takeoff (spin-on / slide type).
    private func snapToRail(_ index: Int, yaw: Double, late: Bool) {
        let r = course.rails[index]
        let wasAir = state == .air
        // Where on the rail, and which way along it you're going.
        let c = r.closestPlan(x: position.x, z: position.z)
        let t = r.tangent(at: c.s)
        let travel = wasAir ? Vec3(velocity.x, 0, velocity.z) : Vec3(sin(heading), 0, -cos(heading))
        state = .grind
        grind = GrindState()
        grind.railIndex = index
        grind.yawAtSnap = yaw
        grind.yawRef = yawAtTakeoff
        grind.phase = Double(index) * 1.37 + clock
        grind.s = clamp(c.s, 0, r.length)
        grind.dirSign = travel.x * t.x + travel.z * t.z >= 0 ? 1 : -1
        grind.offset = clamp(c.lateral, -1.5, 1.5)
        let horizontal = sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
        speed = max(5, wasAir ? horizontal : 0, speed)
        velocity = .zero
        placeOnRail(r)
        lastFeature = course.featureLine(rail: index)
        setCurrentFeature(lastFeature)
        trickPhase = .none
        trickProgress = 0
        pose.grab = nil
        pose.spin = 0
        pose.flip = 0
        pose.roll = 0
        railContact = nil
        if let s = TrickBook.slideSpinOn(yaw: yaw, goofy: effectiveGoofy, final: false) {
            applySlide(s)
        } else {
            grind.lockTimer = 0.25
        }
        if late { grind.sketchy = true }
        lastRailWarn = -10
        lastRailWarnBucket = -1
        emit(.railLock(grind.kind ?? .fiftyFifty, onBox: r.isBox))
    }

    /// Puts the rider on the rail at `grind.s` (+ the decaying plan offset).
    private func placeOnRail(_ r: Rail) {
        let p = r.point(at: grind.s)
        let t = r.tangent(at: grind.s)
        let tl = max(hypot(t.x, t.z), 1e-6)
        position = Vec3(p.x - t.z / tl * grind.offset, p.y, p.z + t.x / tl * grind.offset)
    }

    private func applySlide(_ s: (kind: SlideKind, sketchy: Bool, spinOn: Int, switches: Bool)) {
        grind.kind = s.kind
        grind.sketchy = s.sketchy
        grind.spinOn = s.spinOn
        if s.switches { ridingSwitch.toggle() }
        // The slide's own angle, after any whole half-turns of spin-on.
        if s.spinOn >= 180 {
            let half = floor((abs(grind.yawAtSnap) + 45) / 180) * 180
            grind.yawAtSnap -= grind.yawAtSnap < 0 ? -half : half
        }
    }

    private func updateGrind(_ dt: Double, _ realDt: Double, _ input: SimInput) {
        let r = course.rails[grind.railIndex]
        let relYaw = input.yawSinceLift - grind.yawRef

        if grind.kind == nil {
            grind.lockTimer -= realDt
            if let s = TrickBook.slideSpinOn(yaw: relYaw, goofy: effectiveGoofy, final: grind.lockTimer <= 0) {
                grind.yawAtSnap = relYaw
                applySlide(s)
            }
        }

        // Slide along the rail's 3D polyline: curves, kinks, rainbows, either way.
        let t = r.tangent(at: grind.s) * grind.dirSign
        let railHeading = atan2(t.x, -t.z)
        heading = approach(heading, heading + remainder(railHeading - heading, 2 * .pi), rate: 12, dt: dt)
        let gs = Self.gravityAccel * sin(course.slopeAngle) * -t.z
        // Down rails / kinks pull you along a bit harder; climbing (rainbow, pole
        // jam) slows you.
        let pull = Self.gravityAccel * cos(course.slopeAngle) * -t.y * 0.8
        let climbing = t.y > 0.02
        speed = max(climbing ? 0 : 5, speed + (gs + pull - (r.isBox ? 0.6 : 0.4)) * dt)
        // Grind speed tops out at 24 m/s (feel unchanged); bleed down to it smoothly.
        if speed > 24 { speed = approach(speed, 24, rate: 5, dt: dt) }
        grind.s += grind.dirSign * speed * dt
        grind.offset = approach(grind.offset, 0, rate: 18, dt: dt)
        let atEnd = grind.s >= r.length || grind.s <= 0
        grind.s = clamp(grind.s, 0, r.length)
        placeOnRail(r)
        updateTravel(dt)
        updateSurfaceUp(realDt)
        grind.time += dt
        edge = approach(edge, 0, rate: 10, dt: realDt)
        carveLean = approach(carveLean, 0, rate: 10, dt: realDt)
        tuck = approach(tuck, 0, rate: 10, dt: realDt)
        skid = approach(skid, 0, rate: 10, dt: realDt)
        edgeChatter = approach(edgeChatter, 0, rate: 10, dt: realDt)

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
                let instability = r.isBox ? 0.8 : 1.15
                var wobble: Double
                switch kind {
                case .fiftyFifty: wobble = 7
                case .boardslide: wobble = 10
                case .lipslide: wobble = 12
                }
                wobble *= 0.75
                if r.isBox { wobble *= 0.6 }
                if grind.sketchy { wobble *= 1.4 }
                let t = grind.time + grind.phase
                let push = wobble * (sin(t * 1.7) + 0.6 * sin(t * 3.3 + 1.1))
                grind.drift += (instability * lean + push) * dt
                balance = lean
                pose.bodyLean = clamp(lean * 1.4, -40, 40)
                if abs(lean) > Self.railStackLimit {
                    bail("Lost it on the rail", severity: 0.7)
                    return
                }
                // Balance warnings, rate-limited, re-fired sooner when it gets worse.
                let danger = abs(lean) / Self.railStackLimit
                if danger > 0.55 {
                    let sev = clamp((danger - 0.55) / 0.45, 0, 1)
                    let bucket = Int(sev * 4)
                    let gap = clock - lastRailWarn
                    if gap > 0.35 || (bucket > lastRailWarnBucket && gap > 0.12) {
                        emit(.railBalanceWarning(severity: sev))
                        lastRailWarn = clock
                        lastRailWarnBucket = bucket
                    }
                } else {
                    lastRailWarnBucket = -1
                }
            }
        }

        let popped = input.events.contains(.lift) && grind.time > 0.25
        // Ran out of speed climbing a rainbow / pole jam: you drop off.
        let stalled = climbing && speed < 1.5
        if atEnd || popped || stalled {
            exitRail(r, popped: popped, input: input)
        }
    }

    private func exitRail(_ r: Rail, popped: Bool, input: SimInput) {
        let kind = grind.kind ?? .fiftyFifty
        let slide = TrickBook.slideName(kind, onBox: r.isBox)
        let name = TrickBook.spinOnName(grind.spinOn, slide: slide)
        var points = TrickBook.slidePoints(kind: kind, time: grind.time, sketchy: grind.sketchy)
            + TrickBook.spinOnBonus(grind.spinOn)
        if popped { points = Int((Double(points) * 1.1).rounded()) }
        award(name, points, quality: grind.sketchy ? .sketchy : .clean, category: .grind)
        emit(.railExit(popped: popped))
        balance = 0
        let vy = popped ? lerp(Self.railPopMinVy, Self.railPopMaxVy, clamp(input.liftStrength, 0, 1)) : 1.4
        // You leave along the rail's direction (a down rail's slope included).
        let t = r.tangent(at: grind.s) * grind.dirSign
        velocity = t * speed + Vec3(0, vy, 0)
        state = .air
        airKind = .ollie
        trickPhase = .none
        resetAirTracking()
        if popped {
            yawAtTakeoff = 0
            takeoffByLift = true
            emit(.ollie(strength: clamp(input.liftStrength, 0, 1)))
        } else {
            yawAtTakeoff = input.yawSinceLift
            takeoffByLift = false
            railCoyoteUntil = clock + Self.railCoyote
        }
        if !grind.sketchy { boost(Self.railExitBoost) }
        // Spun onto the rail: the phone's now held differently, so re-check the grip on landing.
        if grind.spinOn >= 180 { regripTimer = max(regripTimer, Self.regripKicker) }
        hint = nil
    }

    // MARK: Bails

    private func bail(_ reason: String, severity: Double) {
        state = .bailed
        bailTimer = 1.8
        dropCombo()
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
        emit(.bail(severity: clamp(severity, 0, 1)))
        landingCompression = 1

        // Back up the hill, just before the feature you stacked on, on its line.
        // On a mountain: back up the trail, facing down it.
        let rp = course.respawn(bailX: position.x, z: position.z, last: lastFeature, heading: heading)
        respawnX = rp.x
        respawnZ = rp.z
        respawnSpeed = rp.speed
        respawnHeading = rp.heading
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
            position = Vec3(respawnX, course.groundHeight(x: respawnX, z: respawnZ), respawnZ)
            heading = respawnHeading
            travelHeading = respawnHeading
            trailIndex = nil
            updateTravel(0, snap: true)
            speed = respawnSpeed
            lastFeature = nil
            velocity = .zero
            ridingSwitch = false
            pose = RiderPose()
            regripTimer = 0.6
            state = .riding
            resetFeel()
            addPopup("GO AGAIN", "", .info, weight: .minor)
        }
    }

    private func updateFinished(_ dt: Double) {
        speed = max(0, speed - 6 * dt)
        position.z -= speed * dt
        position.x += sin(heading) * speed * dt
        keepInsideRun(&position, bounceHeading: false)
        pose.crouch = approach(pose.crouch, 0, rate: 4, dt: dt)
        pose.bodyLean = approach(pose.bodyLean, 0, rate: 4, dt: dt)
        pose.slideYaw = approach(pose.slideYaw, 0, rate: 4, dt: dt)
        edge = 0
        edgeChatter = 0
    }

    // MARK: Scoring

    private func dropCombo() {
        if combo > 1 { emit(.comboLost) }
        combo = 1
        comboChain = []
        comboNames = []
        lastNamedCombo = nil
    }

    private func award(_ name: String, _ points: Int, quality: LandingQuality, category: TrickCategory,
                       perfect: Bool = false) {
        let continuing = comboTimer > 0 && !comboChain.isEmpty
        let previousCombo = combo
        if continuing {
            combo = min(combo + 1, Self.maxCombo)
        } else {
            combo = 1
            comboChain = []
            comboNames = []
            lastNamedCombo = nil
        }
        comboTimer = Self.comboWindow
        comboChain.append(category)

        // Variety: the same trick again soon is worth less.
        let repeats = recentTricks.filter { $0 == name }.count
        let variety = TrickBook.varietyFactor(repeats: repeats)
        recentTricks.append(name)
        if recentTricks.count > 6 { recentTricks.removeFirst(recentTricks.count - 6) }

        let base = Int((Double(points) * variety).rounded())
        let total = base * combo
        score += total
        tricksLanded += 1
        if bestTrick == nil || total > bestTrick!.points {
            bestTrick = (name, total)
        }
        var sub = "+\(total)" + (combo > 1 ? "  X\(combo)" : "")
        if perfect { sub += "  PERFECT" }
        if variety < 0.99 { sub += "  REPEAT" }
        let sketchy = quality == .sketchy
        addPopup(sketchy ? "SKETCHY " + name.uppercased() : name.uppercased(), sub, sketchy ? .sketchy : .trick,
                 weight: perfect && total >= 400 ? .big : .normal, points: total, perfect: perfect, repeated: variety < 0.99)
        emit(.trickAwarded(name: name, points: total, combo: combo, quality: quality))
        if combo > previousCombo && continuing { emit(.comboUp(combo)) }

        if let named = TrickBook.comboName(comboChain), !comboNames.contains(named.name) {
            comboNames.insert(named.name)
            lastNamedCombo = named.name
            score += named.bonus
            addPopup(named.name.uppercased(), "+\(named.bonus) COMBO", .info, weight: named.bonus >= 300 ? .big : .normal,
                     points: named.bonus)
            emit(.namedCombo(name: named.name, bonus: named.bonus))
        }
    }

    private func emit(_ e: FeelEvent) { frameEvents.append(e) }

    /// Continuous feel values for haptics / audio / visuals, sampled every frame.
    var feelState: FeelState {
        var f = FeelState()
        f.speed = speed
        f.speed01 = clamp(speed / Self.maxSpeed, 0, 1)
        f.carve = state == .riding ? clamp(edge, -1, 1) : 0
        f.onGround = state == .riding
        f.airborne = state == .air
        f.grinding = state == .grind
        f.balance01 = clamp(balance / GameSim.railStackLimit, -1, 1)
        if case .window = trickPhase, state == .air { f.slowMo = true }
        if case .tossing = trickPhase, state == .air { f.tossing = true }
        f.timeScale = timeScale
        f.edgeChatter = state == .riding ? edgeChatter : 0
        f.skid = state == .riding ? skid : 0
        f.tuck = state == .riding ? tuck : 0
        f.carveLean = state == .riding ? carveLean : 0
        f.airborneTime = state == .air ? airTime : 0
        f.heightAboveGround = heightAboveGround
        f.verticalSpeed = state == .air ? velocity.y : 0
        f.slowMoBlend = slowMoBlend
        f.landingCompression = landingCompression
        f.popAnticipation = popAnticipation
        f.speedBoost = speedBoost
        f.trickProgress = trickProgress
        f.spinRate = spinRate
        f.grabbing = grabActive != nil && state == .air
        f.railDanger = state == .grind ? clamp(abs(balance) / GameSim.railStackLimit, 0, 1) : 0
        f.comboHeat = combo > 1 ? clamp(comboTimer / Self.comboWindow, 0, 1) : 0
        return f
    }

    private func addPopup(_ title: String, _ subtitle: String, _ style: PopupStyle, weight: PopupWeight = .normal,
                          points: Int = 0, perfect: Bool = false, repeated: Bool = false) {
        nextPopupID += 1
        popups.append(Popup(id: nextPopupID, title: title, subtitle: subtitle, style: style, weight: weight,
                            points: points, perfect: perfect, repeated: repeated))
        if popups.count > 3 { popups.removeFirst(popups.count - 3) }
    }
}

private extension TrickPhase {
    var isWindow: Bool {
        if case .window = self { return true }
        return false
    }
}
