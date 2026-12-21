import Foundation

var failures = 0
func check(_ c: Bool, _ msg: String) {
    print(c ? "PASS" : "FAIL", msg)
    if !c { failures += 1 }
}

let hold = Vec3(0, -0.7071, -0.7071)
/// Gravity for a phone tilted `deg` degrees to the right (sim steers right for +).
func tilt(_ deg: Double, pitch: Double = 0) -> Vec3 {
    let r = rad(deg)
    let p = rad(pitch)
    // Base hold rotated by pitch (nose down = +pitch), then rolled.
    let base = Vec3(0, -cos(rad(45) + p), -sin(rad(45) + p))
    return Vec3(sin(r), base.y * cos(r), base.z * cos(r))
}

// MARK: - Trick classification

print("--- trick classification")
let t1 = TrickBook.classify(TossRotation(x: 5, y: -10, z: 350), goofy: false, ridingSwitch: false)
check(t1.name == "Frontside 360" && t1.quality == .clean && t1.perfect, "fs360 -> \(t1.name) \(t1.quality) perfect=\(t1.perfect) \(t1.points)")
let t2 = TrickBook.classify(TossRotation(x: 0, y: 0, z: -560), goofy: false, ridingSwitch: false)
check(t2.name == "Backside 540" && t2.switchesStance, "bs540 -> \(t2.name)")
let t3 = TrickBook.classify(TossRotation(x: 340, y: 0, z: 10), goofy: false, ridingSwitch: false)
check(t3.name == "Backflip" && t3.quality == .clean, "backflip -> \(t3.name) \(t3.quality)")
let t4 = TrickBook.classify(TossRotation(x: 0, y: 700, z: 720), goofy: false, ridingSwitch: true)
check(t4.name == "Switch Frontside Double Cork 720", "dbl cork -> \(t4.name) \(t4.points)")
let t5 = TrickBook.classify(TossRotation(x: 0, y: 0, z: 100), goofy: false, ridingSwitch: false)
check(t5.quality == .bail, "100 deg -> \(t5.quality)")
let t6 = TrickBook.classify(TossRotation(x: 0, y: 0, z: 300), goofy: true, ridingSwitch: false)
check(t6.name == "Backside 360" && t6.quality == .sketchy && t6.underRotated, "goofy ccw 300 -> \(t6.name) \(t6.quality) under=\(t6.underRotated)")
let t7 = TrickBook.classify(TossRotation(x: 0, y: 0, z: 205), goofy: false, ridingSwitch: false)
check(t7.quality == .clean && !t7.perfect, "205 -> clean, not perfect (\(t7.quality) \(t7.perfect))")
let t8 = TrickBook.classify(TossRotation(x: 280, y: 0, z: 0), goofy: false, ridingSwitch: false)
check(t8.name == "Backflip" && t8.quality == .sketchy, "flip 280 -> \(t8.name) \(t8.quality) (forgiving)")
let t9 = TrickBook.classify(TossRotation(x: 180, y: 0, z: 0), goofy: false, ridingSwitch: false)
check(t9.quality == .bail, "half flip -> \(t9.quality)")
check(t1.points > TrickBook.classify(TossRotation(x: 0, y: 0, z: 330), goofy: false, ridingSwitch: false).points,
      "perfect pays more than plain clean")
let so = TrickBook.slideSpinOn(yaw: 185, goofy: false, final: true)
check(so?.kind == .fiftyFifty && so?.spinOn == 180 && so?.switches == true, "spin-on 185 -> \(String(describing: so))")
let so2 = TrickBook.slideSpinOn(yaw: 80, goofy: false, final: true)
check(so2?.kind == .boardslide && so2?.spinOn == 0, "yaw 80 -> \(String(describing: so2))")

// MARK: - Gesture detector (INPUT agent's code; smoke tests)

print("--- gestures")
let gd = GestureDetector()
var t = 0.0
func feed(_ n: Int, g: Vec3 = hold, ua: Vec3 = .zero, rot: Vec3 = .zero) {
    for _ in 0..<n { t += 0.01; gd.feed(MotionSample(timestamp: t, gravity: g, userAcceleration: ua, rotationRate: rot)) }
}
feed(50)
feed(3, ua: -hold * 1.2)       // lift: accel opposite gravity
feed(20)
var ev = gd.drainEvents()
check(ev == [.lift], "lift events \(ev)")
feed(60, ua: -hold, rot: Vec3(0, 0, 2 * .pi))  // freefall 0.6s spinning 360/s
feed(12)
ev = gd.drainEvents()
if ev.count == 2, case .tossCatch(let r, let air) = ev[1] {
    check(ev[0] == .tossStart && abs(r.z - 216) < 40, "toss rot z=\(Int(r.z)) air=\(air)")
} else { check(false, "toss events \(ev)") }

feed(30)
_ = gd.drainEvents()
let w = 2 * 2 * Double.pi / 0.7
for _ in 0..<70 { t += 0.01; gd.feed(MotionSample(timestamp: t, gravity: hold, userAcceleration: -hold * 0.3, rotationRate: Vec3(0, 0, w))) }
feed(15)
ev = gd.drainEvents()
if ev.count == 2, case .tossCatch(let r, _) = ev[1] { check(abs(r.z - 720) < 60, "spin toss z=\(Int(r.z))") } else { check(false, "spin toss events \(ev)") }
for _ in 0..<40 { t += 0.01; gd.feed(MotionSample(timestamp: t, gravity: hold, userAcceleration: -hold * 0.5, rotationRate: Vec3(2 * .pi / 0.4, 0, 0))) }
feed(15)
ev = gd.drainEvents()
if ev.count == 2, case .tossCatch(let r, _) = ev[1] { check(abs(r.x - 360) < 50, "flip toss x=\(Int(r.x))") } else { check(false, "flip events \(ev)") }
for i in 0..<200 { t += 0.01; gd.feed(MotionSample(timestamp: t, gravity: hold, userAcceleration: .zero, rotationRate: Vec3(0, 1.5 * sin(Double(i) * 0.1), 0.5))) }
ev = gd.drainEvents()
check(ev.isEmpty, "carving no events \(ev)")

// MARK: - Sim helpers

let frame = 1.0 / 60

func evName(_ e: FeelEvent) -> String {
    let s = "\(e)"
    if let i = s.firstIndex(of: "(") { return String(s[..<i]) }
    return s
}

/// Index of each name in order inside `names` (as a subsequence), nil if missing.
func isSubsequence(_ wanted: [String], of names: [String]) -> Bool {
    var i = 0
    for n in names where i < wanted.count && n == wanted[i] { i += 1 }
    return i == wanted.count
}

/// Rides a kicker from `z` with a toss of `rot` once the slow-mo window opens.
/// Returns all event names and the events themselves.
func kickerRun(rot: TossRotation?, popBeforeLip: Double? = nil, tossSeconds: Double = 0.5,
               startZ: Double = -60, x: Double = 0, speed: Double = 20) -> (names: [String], events: [FeelEvent], sim: GameSim, apex: Double) {
    let sim = GameSim(course: .classic)
    sim.debugPlace(x: x, z: startZ, speed: speed)
    var input = SimInput()
    input.gravity = hold
    var all: [FeelEvent] = []
    var tossStartT: Double?
    var simT = 0.0
    var popped = false
    var apex = 0.0
    var launched = false
    for _ in 0..<(60 * 12) {
        simT += frame
        input.events = []
        input.tossLive = nil
        if let pb = popBeforeLip, !popped, sim.state == .riding, let k = sim.course.kickers.first,
           sim.position.z > k.zLip, sim.position.z - k.zLip < pb * sim.speed {
            input.events.append(.lift)
            input.liftStrength = 1
            popped = true
        }
        if let rot = rot {
            if case .window = sim.trickPhase, tossStartT == nil {
                tossStartT = simT
                input.events.append(.tossStart)
                input.inFreefall = true
            }
            if let ts = tossStartT, input.inFreefall {
                let f = min(1, (simT - ts) / tossSeconds)
                input.tossLive = TossRotation(x: rot.x * f, y: rot.y * f, z: rot.z * f)
                if simT - ts >= tossSeconds {
                    input.inFreefall = false
                    input.tossLive = nil
                    input.events.append(.tossCatch(rot, airTime: tossSeconds))
                }
            }
        }
        all += sim.step(realDt: frame, input: input)
        if sim.state == .air { launched = true; apex = max(apex, sim.heightAboveGround) }
        if launched && sim.state != .air { break }
    }
    return (all.map(evName), all, sim, apex)
}

// MARK: - Countdown

print("--- countdown")
do {
    let sim = GameSim(course: .classic)
    var names: [String] = []
    var ticks: [Int] = []
    for _ in 0..<(60 * 4) {
        for e in sim.step(realDt: frame, input: SimInput()) {
            names.append(evName(e))
            if case .countdownTick(let n) = e { ticks.append(n) }
        }
    }
    check(ticks == [3, 2, 1] && names.last == "go" && sim.state == .riding, "countdown ticks \(ticks) then \(names.last ?? "-")")
}

// MARK: - Steering response

print("--- steering")
func steerStep(from: Double, to: Double, speed: Double) -> (t90: Double, final: Double) {
    let sim = GameSim(course: .classic)
    sim.debugPlace(z: -20, speed: speed)
    var input = SimInput()
    input.gravity = tilt(from)
    for _ in 0..<60 { sim.step(realDt: frame, input: input) }
    let h0 = sim.heading
    let target = GameSim.steerCurve(roll: to) * GameSim.maxCarve
    input.gravity = tilt(to)
    var t90 = -1.0
    var settled = 0.0
    for i in 1...45 {
        sim.step(realDt: frame, input: input)
        if t90 < 0 && abs(sim.heading - h0) >= 0.9 * abs(target - h0) { t90 = Double(i) * frame }
        settled = sim.heading
    }
    return (t90, settled)
}
do {
    let s1 = steerStep(from: 0, to: 12, speed: 15)
    check(s1.t90 > 0 && s1.t90 < 0.35, String(format: "12° step @15 m/s: 90%% in %.3fs (heading %.2f rad)", s1.t90, s1.final))
    let s2 = steerStep(from: 0, to: 30, speed: 15)
    check(s2.t90 > 0 && s2.t90 < 0.35, String(format: "full-tilt step @15 m/s: 90%% in %.3fs", s2.t90))
    let s3 = steerStep(from: -30, to: 30, speed: 22)
    check(s3.t90 > 0 && s3.t90 < 0.6, String(format: "edge-to-edge @22 m/s: 90%% in %.3fs", s3.t90))
    let small = GameSim.steerCurve(roll: 4) * GameSim.maxCarve
    let full = GameSim.steerCurve(roll: 25) * GameSim.maxCarve
    check(small > 0.02 && small < 0.16 && full > 1.0, String(format: "small tilt = small correction: 4° -> %.3f rad, 25° -> %.2f rad", small, full))
    check(GameSim.steerCurve(roll: 1.0) == 0, "deadzone eats 1° of tremor")
    let inv = GameSim.steerCurve(roll: GameSim.tiltForSteer(0.37))
    check(abs(inv - 0.37) < 1e-4, "tiltForSteer inverts steerCurve")
    // Soft wall: holding full tilt into the edge never hits the hard limit hard.
    let sim = GameSim(course: .classic)
    sim.debugPlace(z: -20, speed: 20)
    var input = SimInput()
    input.gravity = tilt(30)
    var maxX = 0.0
    for _ in 0..<(60 * 4) { sim.step(realDt: frame, input: input); maxX = max(maxX, sim.position.x) }
    check(maxX <= sim.course.halfWidth - 0.8 + 1e-6 && sim.state == .riding, String(format: "soft wall holds you in (max x %.2f)", maxX))
}

// MARK: - Speed

print("--- speed")
do {
    let sim = GameSim(course: .classic)
    sim.debugPlace(z: 0, speed: 13)
    var input = SimInput()
    input.gravity = hold
    for _ in 0..<(60 * 4) { sim.step(realDt: frame, input: input) }
    let after4 = sim.speed
    input.gravity = tilt(0, pitch: 20)   // tuck
    var maxV = 0.0
    for _ in 0..<(60 * 8) { sim.step(realDt: frame, input: input); maxV = max(maxV, sim.speed) }
    check(after4 > 21, String(format: "builds speed: 13 -> %.1f m/s in 4 s", after4))
    check(maxV <= 30.001 && maxV > 28.5, String(format: "tuck tops out at the cap (%.2f)", maxV))
    input.gravity = tilt(0, pitch: -20)  // brake
    for _ in 0..<60 { sim.step(realDt: frame, input: input) }
    check(sim.speed < maxV - 4 && sim.feelState.skid > 0.5, String(format: "tilt back scrubs speed -> %.1f, skid %.2f", sim.speed, sim.feelState.skid))
}

// MARK: - Ollie strength

print("--- ollie")
func ollieApex(_ strength: Double) -> (apex: Double, events: [String]) {
    let sim = GameSim(course: .classic)
    sim.debugPlace(z: -20, speed: 16)
    var input = SimInput()
    input.gravity = hold
    input.liftStrength = strength
    var apex = 0.0
    var names: [String] = []
    for i in 0..<(60 * 3) {
        input.events = i == 5 ? [.lift] : []
        names += sim.step(realDt: frame, input: input).map(evName)
        apex = max(apex, sim.heightAboveGround)
        if i > 10 && sim.state == .riding { break }
    }
    return (apex, names)
}
do {
    let weak = ollieApex(0.15)
    let strong = ollieApex(1.0)
    check(weak.apex > 0.3 && strong.apex > weak.apex * 2.2,
          String(format: "ollie height scales: small flick %.2f m, big flick %.2f m", weak.apex, strong.apex))
    check(isSubsequence(["ollie", "apex", "land"], of: strong.events), "ollie events \(strong.events)")
}

// MARK: - Kicker trick flow

print("--- kicker")
do {
    let r = kickerRun(rot: TossRotation(x: 0, y: 0, z: 362))
    let order = ["kickerLaunch", "slowMoStart", "tossStart", "tossCatch", "land", "perfectLanding", "trickAwarded"]
    check(isSubsequence(order, of: r.names), "event order \(r.names)")
    check(r.names.contains("slowMoEnd"), "slowMoEnd emitted")
    check(!r.names.contains("bail") && r.sim.tricksLanded == 1, "perfect 360 landed (\(r.sim.bestTrick?.name ?? "-"))")
    if let land = r.events.first(where: { if case .land = $0 { return true }; return false }),
       case .land(let q, let impact) = land {
        check(q == .clean && impact >= 0 && impact <= 1, "land quality \(q) impact \(String(format: "%.2f", impact))")
    }

    let under = kickerRun(rot: TossRotation(x: 0, y: 0, z: 298))
    let sketchyAward = under.events.contains { if case .trickAwarded(_, _, _, .sketchy) = $0 { return true }; return false }
    check(!under.names.contains("bail") && sketchyAward, "mild under-rotation (298) = sketchy, no bail")
    let underFlip = kickerRun(rot: TossRotation(x: 285, y: 0, z: 5), tossSeconds: 0.6)
    check(!underFlip.names.contains("bail"), "under-rotated flip (285) = no bail: \(underFlip.sim.bestTrick?.name ?? "-")")
    let way = kickerRun(rot: TossRotation(x: 0, y: 0, z: 265))
    check(way.names.contains("bail"), "sideways landing (265) bails")
    let straight = kickerRun(rot: nil)
    check(straight.names.contains("kickerLaunch") && straight.sim.bestTrick?.name == "Straight Air", "no toss = straight air")

    // Perfect pop at the lip: more height + perfectPop.
    let pop = kickerRun(rot: nil, popBeforeLip: 0.05)
    check(pop.names.contains("perfectPop") && pop.apex > straight.apex + 0.4,
          String(format: "perfect pop: apex %.2f m vs %.2f m", pop.apex, straight.apex))
    let late = kickerRun(rot: nil, popBeforeLip: 0.25)
    check(late.names.contains("ollie") && !late.names.contains("perfectPop") && late.apex > straight.apex,
          String(format: "early pop still pops (no perfect): apex %.2f m", late.apex))

    // Steering assist: approaching from outside the kicker's width still hits it.
    let assist = kickerRun(rot: nil, startZ: -50, x: 5.3)
    check(assist.names.contains("kickerLaunch"), "assist lines you up from x=5.3 (\(assist.names.prefix(3)))")
}

// MARK: - Ollie spin-in-hand

print("--- ollie spin")
do {
    // Empty park so nothing gets in the way of the combo timer.
    let sim = GameSim(course: Course(kickers: [], rails: []))
    sim.debugPlace(z: -20, speed: 18)
    var input = SimInput()
    input.gravity = hold
    var names: [String] = []
    var awarded: String?
    var tossT = -1.0
    for i in 0..<(60 * 3) {
        input.events = []
        input.tossLive = nil
        if i == 5 { input.events = [.lift]; input.liftStrength = 1 }
        if i == 7 { input.events = [.tossStart]; input.inFreefall = true; tossT = 0 }
        if tossT >= 0 && input.inFreefall {
            tossT += frame
            input.tossLive = TossRotation(x: 0, y: 0, z: 178 * min(1, tossT / 0.25))
            if tossT >= 0.25 {
                input.inFreefall = false
                input.events = [.tossCatch(TossRotation(x: 0, y: 0, z: 178), airTime: 0.25)]
            }
        }
        for e in sim.step(realDt: frame, input: input) {
            names.append(evName(e))
            if case .trickAwarded(let n, _, _, _) = e { awarded = n }
        }
        if i > 10 && sim.state == .riding { break }
    }
    check(awarded == "Frontside 180" && sim.ridingSwitch && !names.contains("bail"),
          "wrist-twist 180 off an ollie -> \(awarded ?? "-"), switch=\(sim.ridingSwitch)")
    // Combo grace: ride on the ground past the window -> comboLost only if combo > 1.
    input.events = [.lift]
    var grabbed: [String] = []
    for i in 0..<(60 * 2) {
        if i > 0 { input.events = [] }
        input.grabZone = (i > 8 && i < 30) ? .nose : nil
        grabbed += sim.step(realDt: frame, input: input).map(evName)
        if i > 40 && sim.state == .riding { break }
    }
    check(isSubsequence(["grabStart", "grabEnd", "land", "trickAwarded", "comboUp", "namedCombo"], of: grabbed),
          "grab chained into a combo: \(grabbed)")
    input.grabZone = nil
    var lost = false
    for _ in 0..<(60 * 7) { lost = lost || sim.step(realDt: frame, input: input).contains(.comboLost) }
    check(lost && sim.combo == 1, "combo lost after the grace window")
}

do {
    // A boardslide-style 90° twist that misses the rail: wobbly landing, never a slam.
    let sim = GameSim(course: Course(kickers: [], rails: []))
    sim.debugPlace(z: -20, speed: 18)
    var input = SimInput()
    input.gravity = hold
    var names: [String] = []
    for i in 0..<(60 * 3) {
        input.events = []
        if i == 5 { input.events = [.lift] }
        if i == 8 { input.events = [.tossStart] }
        if i == 20 { input.events = [.tossCatch(TossRotation(x: 0, y: 0, z: 88), airTime: 0.2)] }
        names += sim.step(realDt: frame, input: input).map(evName)
        if i > 10 && sim.state == .riding { break }
    }
    check(!names.contains("bail") && names.contains("land"), "missed-rail 90° twist doesn't bail \(names)")
}

// MARK: - Rails

print("--- rails")
do {
    // Ollie onto the rail with a 180 = spin-on, then hold a lean to get warnings.
    let sim = GameSim(course: .classic)
    let rail = sim.course.rails[0]
    sim.debugPlace(x: rail.x, z: rail.zStart + 14, speed: 20)
    var input = SimInput()
    input.gravity = hold
    var names: [String] = []
    var awarded: [String] = []
    var lastWarn = -1.0
    var minGap = 10.0
    var simT = 0.0
    var lifted = false
    var grindFrames = 0
    for _ in 0..<(60 * 5) {
        simT += frame
        input.events = []
        if !lifted && sim.position.z < rail.zStart + 9 { input.events = [.lift]; input.yawSinceLift = 0; lifted = true }
        if sim.state == .air && sim.trickPhase == .none { input.yawSinceLift = approach(input.yawSinceLift, 182, rate: 14, dt: frame) }
        if sim.isGrinding { grindFrames += 1; input.gravity = tilt(grindFrames > 15 ? 14 : 0) }
        for e in sim.step(realDt: frame, input: input) {
            names.append(evName(e))
            if case .trickAwarded(let n, _, _, _) = e { awarded.append(n) }
            if case .railBalanceWarning = e {
                if lastWarn >= 0 { minGap = min(minGap, simT - lastWarn) }
                lastWarn = simT
            }
        }
        if sim.state == .bailed || (sim.state == .riding && names.contains("railLock")) { break }
    }
    check(names.contains("railLock"), "ollie onto rail locks")
    check(names.contains("railBalanceWarning") && minGap >= 0.11, String(format: "balance warnings rate-limited (min gap %.2fs)", minGap))

    // Neutral balance: clean 180-on 50-50, popped exit into the air.
    let sim2 = GameSim(course: .classic)
    sim2.debugPlace(x: rail.x, z: rail.zStart + 14, speed: 20)
    input = SimInput()
    input.gravity = hold
    names = []
    awarded = []
    lifted = false
    var popped = false
    for _ in 0..<(60 * 5) {
        input.events = []
        if !lifted && sim2.position.z < rail.zStart + 9 { input.events = [.lift]; input.yawSinceLift = 0; lifted = true }
        if sim2.state == .air && !names.contains("railLock") { input.yawSinceLift = approach(input.yawSinceLift, 182, rate: 14, dt: frame) }
        if sim2.isGrinding && !popped && sim2.position.z < rail.zEnd + 5 {
            input.events = [.lift]; input.yawSinceLift = 0; popped = true
        }
        // Keep balanced by leaning against the measured balance.
        if sim2.isGrinding { input.gravity = tilt(sim2.balance * 0.6) } else { input.gravity = hold }
        for e in sim2.step(realDt: frame, input: input) {
            names.append(evName(e))
            if case .trickAwarded(let n, _, _, _) = e { awarded.append(n) }
        }
        if sim2.state == .bailed || (sim2.state == .riding && names.contains("railExit")) { break }
    }
    check(awarded.first == "180 To 50-50" && names.contains("railExit") && !names.contains("bail"),
          "spin-on: \(awarded) \(names.filter { $0.hasPrefix("rail") })")
    check(isSubsequence(["railLock", "trickAwarded", "railExit", "ollie", "land"], of: names), "rail pop-out order \(names)")
}

// MARK: - Fuzz: random flailing must never produce NaNs or get stuck

print("--- fuzz")
do {
    var rng = SeededRandom(seed: 7)
    var ok = true
    var finished = 0
    for run in 0..<6 {
        let sim = GameSim(course: .classic)
        var input = SimInput()
        var roll = 0.0
        for _ in 0..<(60 * 150) {
            roll = clamp(roll + rng.range(-3, 3), -40, 40)
            input.gravity = tilt(roll, pitch: rng.range(-25, 25))
            input.events = []
            let r = rng.unit()
            if r < 0.01 { input.events.append(.lift) }
            else if r < 0.015 { input.events.append(.tossStart); input.inFreefall = true }
            else if r < 0.02 {
                input.inFreefall = false
                input.events.append(.tossCatch(TossRotation(x: rng.range(-400, 400), y: rng.range(-90, 90), z: rng.range(-800, 800)), airTime: 0.4))
            } else if r < 0.022 { input.events.append(.tossCancel); input.inFreefall = false }
            input.liftStrength = rng.unit()
            input.yawSinceLift += rng.range(-5, 5)
            input.grabZone = rng.unit() < 0.3 ? .nose : nil
            input.tossLive = input.inFreefall ? TossRotation(x: 0, y: 0, z: rng.range(-300, 300)) : nil
            sim.step(realDt: rng.range(0.008, 0.05), input: input)
            let vals = [sim.position.x, sim.position.y, sim.position.z, sim.speed, sim.heading, sim.timeScale,
                        sim.pose.spin, sim.pose.flip, sim.pose.roll, sim.pose.crouch, sim.cameraRoll]
            if vals.contains(where: { !$0.isFinite }) { ok = false; print("NaN in run \(run)"); break }
            if abs(sim.position.x) > sim.course.halfWidth { ok = false; print("escaped run \(run)"); break }
            if sim.state == .finished { finished += 1; break }
        }
    }
    check(ok && finished == 6, "fuzz: 6 random runs finite, in bounds, all finished (\(finished))")
}

// MARK: - Full course bot

print("--- full run bot")
let sim = GameSim(course: .classic)
var input = SimInput()
var lastPopupID = 0
var tossPlan: (start: Double, rot: TossRotation)? = nil
var simT = 0.0
var pendingSlideYaw = 0.0
var lastState = sim.state
var tossIndex = 0
let tosses = [TossRotation(x: 0, y: 0, z: 370)]
var ollieDone = Set<Int>()
var botRoll = 0.0
var runEvents: [String] = []
var bails = 0
for frameIndex in 0..<(60 * 120) {
    simT += 1.0 / 60
    input.events = []
    input.recenter = false
    input.tossLive = nil
    let c = sim.course
    var targetX = 0.0
    let z = sim.position.z
    if let r = c.rails.first(where: { z > $0.zEnd && z < $0.zStart + 45 }) { targetX = r.x }
    else if let k = c.kickers.first(where: { z > $0.zLip && z < $0.zStart + 25 }) { targetX = k.x }
    let desiredHeading = clamp((targetX - sim.position.x) * 0.3, -0.6, 0.6)
    let rollDeg = GameSim.tiltForSteer(clamp(desiredHeading / GameSim.maxCarve, -1, 1))
    if sim.isGrinding { botRoll -= sim.balance * 0.25 } else { botRoll = rollDeg }
    input.gravity = tilt(botRoll)

    for (i, rl) in c.rails.enumerated() where !ollieDone.contains(i) && !rl.isBox && sim.state == .riding && z < rl.zStart + 5 && z > rl.zStart {
        ollieDone.insert(i)
        input.events.append(.lift)
        pendingSlideYaw = 0
    }
    if sim.state == .air && sim.airKind == .ollie { input.yawSinceLift = approach(input.yawSinceLift, pendingSlideYaw, rate: 8, dt: 1.0 / 60) }
    if sim.state == .riding && pendingSlideYaw == 0 { input.yawSinceLift = 0 }

    if case .window = sim.trickPhase, tossPlan == nil, tossIndex < tosses.count {
        tossPlan = (simT, tosses[tossIndex]); tossIndex += 1
        input.events.append(.tossStart)
    }
    if let tp = tossPlan {
        if simT - tp.start < 0.6 {
            input.inFreefall = true
            input.tossLive = TossRotation(x: 0, y: 0, z: tp.rot.z * (simT - tp.start) / 0.6)
        } else { input.inFreefall = false; input.events.append(.tossCatch(tp.rot, airTime: 0.6)); tossPlan = nil }
    }
    let evs = sim.step(realDt: 1.0 / 60, input: input)
    runEvents += evs.map(evName)
    if sim.state != lastState {
        print(String(format: "t=%.1f z=%.1f x=%.1f v=%.1f  %@ -> %@", simT, sim.position.z, sim.position.x, sim.speed, "\(lastState)", "\(sim.state)"))
        lastState = sim.state
        if sim.state == .bailed { ollieDone.removeAll(); bails += 1 }
    }
    for p in sim.popups where p.id > lastPopupID {
        lastPopupID = p.id
        print("   POPUP:", p.title, p.subtitle)
    }
    if sim.state == .finished && frameIndex % 60 == 0 { break }
}
print("score", sim.score, "landed", sim.tricksLanded, "best", sim.bestTrick ?? ("-", 0))
check(sim.state == .finished && bails == 0 && sim.tricksLanded >= 3, "bot finished the course clean (\(sim.tricksLanded) tricks)")
check(runEvents.filter { $0 == "railLock" }.count == 2, "bot hit rail + box")
check(runEvents.contains("comboUp") && runEvents.contains("namedCombo"), "combo chain across the course")
check(runEvents.first == "countdownTick" && runEvents.contains("go") && runEvents.last == "finish", "run starts with countdown and ends with finish")

// MARK: - Big park

print("--- park layout")
let park = Course(spec: .auroraPeak)
do {
    check(park.name == "Aurora Peak Park" && park.finishZ < -1200 && park.halfWidth >= 30,
          "park '\(park.name)': \(Int(-park.finishZ)) m long, \(Int(park.halfWidth * 2)) m wide")
    let feats = park.featureLines
    let kinds = Set(feats.map { "\($0.kind)" })
    check(kinds.isSuperset(of: ["kicker", "hip", "rail", "box", "terrain"]),
          "feature kinds \(kinds.sorted()) (\(park.kickers.count) kickers, \(park.rails.count) rails/boxes, \(park.mounds.count) shapes)")
    var inside = true
    for k in park.kickers {
        let w = k.width / 2 + 1
        for (s, t) in [(0.0, -w), (0.0, w), (k.length, -w), (k.length, w)] {
            let x = k.x + s * sin(k.yaw) + t * cos(k.yaw)
            if abs(x) > park.halfWidth - 1 { inside = false; print("  kicker outside run: \(k.name) x \(x)") }
        }
    }
    for r in park.rails where abs(r.x) > park.halfWidth - 3 { inside = false; print("  rail outside: \(r.name)") }
    check(inside, "every feature sits inside the run")
    // Run-in: the 20 m uphill of each feature's start is clean snow at its approach x
    // (no other feature, no terrain shape), so you can line up after respawning.
    var clear = true
    for f in feats where f.kind != .terrain {
        var z = f.zStart + 20
        let base = park.terrainHeight(x: f.x, z: f.zStart + 1)
        while z > f.zStart + 1.5 {
            let k = park.kicker(atX: f.x, z: z)
            let rail = park.rails.first { z <= $0.zStart + 0.5 && z >= $0.zEnd - 0.5 && abs($0.x - f.x) < 1.5 }
            let terr = abs(park.terrainHeight(x: f.x, z: z) - base)
            if k != nil || rail != nil || terr > 0.35 {
                clear = false
                print("  run-in of \(f.name) (\(f.line.map { $0.title } ?? "-"), z \(Int(f.zStart))) blocked at z \(Int(z)) terr \(terr)")
                break
            }
            z -= 1
        }
    }
    check(clear, "every feature has a clean 20 m run-in")
    // Rails never sit on sculpted terrain.
    let railsFlat = park.rails.allSatisfy { r in
        stride(from: r.zStart, through: r.zEnd, by: -1.0).allSatisfy { abs(park.terrainHeight(x: r.x, z: $0)) < 0.05 }
    }
    check(railsFlat, "rails and boxes stand on flat snow")
    // Features on different lines don't overlap.
    var overlap = false
    for m in park.mounds {
        for k in park.kickers where k.line != m.line && !k.sculpted {
            let l = m.local(x: k.lipX, z: k.zLip)
            if abs(l.t) < m.halfWidth + m.skirt && l.s > m.sRange.lo && l.s < m.sRange.hi { overlap = true; print("  \(k.name) inside \(m.name)") }
        }
        for r in park.rails where r.line != m.line {
            if m.height(x: r.x, z: (r.zStart + r.zEnd) / 2) != 0 { overlap = true; print("  \(r.name) inside \(m.name)") }
        }
    }
    check(!overlap, "lines don't collide (no feature inside another line's shape)")
    let lines = Set(park.featureLines.compactMap { $0.line })
    check(lines == [.jump, .jib, .freeride, .finale], "three lines + finale")
}

// MARK: Park bots

/// Rides `plan` (features in order) down the park, aiming, controlling speed,
/// throwing tricks on kickers and balancing rails. Returns a summary.
struct BotResult {
    var finished = false
    var bails = 0
    var bailReasons: [String] = []
    var launches: [String] = []
    var grinds: [String] = []
    var terrain: [String] = []
    var spots: [LandingSpot] = []
    var events: [String] = []
    var score = 0
    var time = 0.0
    var maxCombo = 1
}

func parkBot(plan: [FeatureLine], course: Course = park, route: String? = nil, verbose: Bool = false,
             tossAll: Bool = true, maxSeconds: Double = 240) -> BotResult {
    let sim = GameSim(course: course)
    var input = SimInput()
    input.gravity = hold
    var res = BotResult()
    var simT = 0.0
    var tossPlan: (start: Double, rot: TossRotation)?
    var tossIdx = 0
    let tosses = [TossRotation(x: 0, y: 0, z: 362), TossRotation(x: 358, y: 0, z: 0), TossRotation(x: 0, y: 0, z: -540),
                  TossRotation(x: 0, y: 0, z: 718), TossRotation(x: 0, y: 0, z: -365)]
    var lifted = Set<Int>()
    var popped = Set<Int>()
    var lastState = sim.state
    var lastPopup = 0
    var roll = 0.0
    var planIdx = 0
    var seenTerrain = Set<Int>()
    for _ in 0..<Int(60 * maxSeconds) {
        simT += frame
        input.events = []
        input.tossLive = nil
        let z = sim.position.z, x = sim.position.x
        // Next planned feature still ahead.
        while planIdx < plan.count {
            let f = plan[planIdx]
            let passed: Bool
            switch f.kind {
            case .terrain: passed = z < f.zEnd
            case .rail, .box: passed = z < f.zEnd - 1 && !sim.isGrinding
            default: passed = z < f.zEnd - 1
            }
            if passed { planIdx += 1 } else { break }
        }
        let next = planIdx < plan.count ? plan[planIdx] : nil
        var targetX = 0.0
        var targetSpeed: Double?
        if let f = next {
            if (z - f.zStart > -1 && z - f.zStart < 95) || (f.kind == .terrain && z - f.zStart < 95) {
                targetX = f.x
                if f.kind == .terrain && f.source == .mound {
                    let m = course.mounds[f.index]
                    if m.kind == .berm && z <= m.maxZ + 5 && z > m.minZ + 25 {
                        // Carve up the bank.
                        targetX = m.yaw < 0 ? m.x - 5 : m.x + 5
                    }
                }
                if f.kind == .kicker || f.kind == .hip { targetSpeed = f.entrySpeed }
            } else if let g = (route ?? f.routes.first).flatMap({ course.guide(route: $0) }) ?? course.guide(f.line ?? .jump) {
                targetX = g.x(atZ: z - 25)
            }
        }
        // Steer around features that aren't in the plan (a rail you didn't
        // want sits on the line you're cruising down).
        if !sim.isGrinding {
            for fl in course.featureLines where fl.kind != .terrain {
                if let f = next, fl.kind == f.kind && fl.index == f.index { continue }
                if let f = next, fl.zStart <= f.zStart { continue }
                guard z > fl.zEnd - 2, z - fl.zStart < 30 else { continue }
                let clearance = fl.halfWidth + 3
                if abs(targetX - fl.x) < clearance {
                    targetX = fl.x + (x >= fl.x ? clearance : -clearance)
                }
            }
        }
        let desired = clamp((targetX - x) * 0.22, -0.75, 0.75)
        if verbose && ProcessInfo.processInfo.environment["PB_TRACE"] != nil && Int(simT * 60) % 30 == 0 {
            print(String(format: "   . t=%.1f z=%.0f x=%.1f tx=%.1f v=%.1f %@ next=%@", simT, z, x, targetX, sim.speed, "\(sim.state)", next.map { "\($0.name)" } ?? "-"))
        }
        if sim.isGrinding {
            roll -= sim.balance * 0.25
        } else {
            roll = GameSim.tiltForSteer(clamp(desired / GameSim.maxCarve, -1, 1))
        }
        var pitch = 0.0
        if sim.state == .riding, let ts = targetSpeed {
            if sim.speed > ts + 0.6 { pitch = -12 } else if sim.speed < ts - 1.0 { pitch = 22 }
        }
        // Hold the phone level through the countdown (that's when it calibrates).
        input.gravity = sim.state == .countdown ? hold : tilt(roll, pitch: pitch)

        // Rails: pop on in time; boxes are ridden onto.
        if let f = next, f.kind == .rail, sim.state == .riding, !lifted.contains(f.index),
           abs(x - f.x) < 0.7, z - f.zStart > 0, z - f.zStart < sim.speed * 0.32 {
            lifted.insert(f.index)
            input.events.append(.lift)
            input.liftStrength = 1
            input.yawSinceLift = 0
        }
        if sim.isGrinding, let f = next, f.kind == .rail || f.kind == .box, !popped.contains(f.index),
           z < f.zEnd + 3 {
            popped.insert(f.index)
            input.events.append(.lift)
            input.liftStrength = 0.6
        }
        if sim.state == .riding { input.yawSinceLift = 0 }

        // Kicker tricks.
        if case .window = sim.trickPhase, tossPlan == nil, tossAll {
            tossPlan = (simT, tosses[tossIdx % tosses.count])
            tossIdx += 1
            input.events.append(.tossStart)
        }
        if let tp = tossPlan {
            if simT - tp.start < 0.6 {
                input.inFreefall = true
                let f = (simT - tp.start) / 0.6
                input.tossLive = TossRotation(x: tp.rot.x * f, y: tp.rot.y * f, z: tp.rot.z * f)
            } else {
                input.inFreefall = false
                input.events.append(.tossCatch(tp.rot, airTime: 0.6))
                tossPlan = nil
            }
        }
        let evs = sim.step(realDt: frame, input: input)
        for e in evs {
            res.events.append(evName(e))
            switch e {
            case .kickerLaunch: res.launches.append(sim.lastFeature?.name ?? "?")
            case .railLock: res.grinds.append(sim.lastFeature?.name ?? "?")
            case .land: res.spots.append(sim.lastLandingSpot)
            case .comboUp(let c): res.maxCombo = max(res.maxCombo, c)
            default: break
            }
        }
        if let f = sim.lastFeature, f.kind == .terrain, !seenTerrain.contains(f.index) {
            seenTerrain.insert(f.index)
            res.terrain.append(f.name)
        }
        for p in sim.popups where p.id > lastPopup {
            lastPopup = p.id
            if verbose { print(String(format: "   z=%.0f x=%.1f v=%.1f POPUP %@ %@", sim.position.z, sim.position.x, sim.speed, p.title, p.subtitle)) }
            if p.style == .bail { res.bailReasons.append(p.subtitle) }
        }
        if sim.state != lastState {
            if verbose && (sim.state == .bailed || lastState == .bailed) {
                print(String(format: "   t=%.1f z=%.1f x=%.1f v=%.1f %@ -> %@", simT, sim.position.z, sim.position.x, sim.speed, "\(lastState)", "\(sim.state)"))
            }
            if sim.state == .bailed { res.bails += 1 }
            lastState = sim.state
        }
        if sim.state == .finished { res.finished = true; break }
    }
    res.score = sim.score
    res.time = simT
    return res
}

/// The features a line rider aims for: one per z slot (the garden offers a rail
/// or a box side by side; take the first), plus the finale.
func linePlan(_ line: ParkLine) -> [FeatureLine] {
    var out: [FeatureLine] = []
    for f in park.features(on: line) + park.features(on: .finale) where !out.contains(where: { abs($0.zStart - f.zStart) < 1 }) {
        out.append(f)
    }
    return out.sorted { $0.zStart > $1.zStart }
}

print("--- park line bots")
for line in [ParkLine.jump, .jib, .freeride] {
    let plan = linePlan(line)
    let r = parkBot(plan: plan, verbose: true)
    let kickers = plan.filter { $0.kind == .kicker || $0.kind == .hip }.count
    let rails = plan.filter { $0.kind == .rail || $0.kind == .box }.count
    let terrain = plan.filter { $0.kind == .terrain }.count
    print(String(format: "  %@: %.1fs score %d, launches %@, grinds %@, terrain %@, spots %@", line.title, r.time, r.score,
                 "\(r.launches)", "\(r.grinds)", "\(r.terrain)", "\(r.spots.map { "\($0)" })"))
    check(r.finished && r.bails == 0, "\(line.title): finished clean (bails \(r.bails) \(r.bailReasons))")
    check(r.launches.count == kickers && r.grinds.count == rails && r.terrain.count == terrain,
          "\(line.title): hit every feature (\(r.launches.count)/\(kickers) kickers, \(r.grinds.count)/\(rails) rails, \(r.terrain.count)/\(terrain) terrain)")
    if line == .jump {
        let bad = r.spots.filter { $0 == .knuckle || $0 == .deck }.count
        check(bad == 0, "\(line.title): every jump cleared the knuckle (\(r.spots))")
    }
}

print("--- park: line switcher")
do {
    func pick(_ name: String, _ line: ParkLine, near z: Double) -> FeatureLine {
        park.featureLines.filter { $0.name == name && $0.line == line }.min { abs($0.zStart - z) < abs($1.zStart - z) }!
    }
    let plan = [pick("Small Table", .jump, near: -110), pick("Kinked Rail", .jib, near: -280),
                pick("Banked Turn", .freeride, near: -400), pick("Down Rail", .jib, near: -540),
                pick("Gap Jump", .jump, near: -790), pick("Long Rail", .jib, near: -925),
                pick("Mega Table", .finale, near: -1150)]
    let r = parkBot(plan: plan)
    print("  switcher: launches \(r.launches) grinds \(r.grinds) terrain \(r.terrain) max combo \(r.maxCombo)")
    check(r.finished && r.bails == 0, "line switcher finished clean (bails \(r.bails) \(r.bailReasons))")
    check(r.launches == ["Small Table", "Gap Jump", "Mega Table"] && ["Kinked Rail", "Down Rail", "Long Rail"].allSatisfy(r.grinds.contains)
          && r.terrain.contains("Banked Turn"), "line switcher hit all 7 features across jump / jib / freeride")
}

print("--- park: rails follow their profile")
/// Pops onto rail `ri` from 20 m uphill and records (z, y, pitch, speed) while grinding.
func grindRun(_ ri: Int) -> (samples: [(z: Double, y: Double, pitch: Double, speed: Double)], names: [String], sim: GameSim) {
    let r = park.rails[ri]
    let sim = GameSim(course: park)
    sim.debugPlace(x: r.x, z: r.zStart + 20, speed: 22)
    var input = SimInput()
    input.gravity = hold
    var names: [String] = []
    var samples: [(Double, Double, Double, Double)] = []
    var lifted = false
    var roll = 0.0
    for _ in 0..<(60 * 5) {
        input.events = []
        let d = sim.position.z - r.zStart
        if !lifted && !r.isBox && sim.state == .riding && d > 0 && d < sim.speed * 0.32 {
            input.events = [.lift]; input.liftStrength = 1; lifted = true
        }
        if sim.isGrinding { roll -= sim.balance * 0.25 } else { roll = 0 }
        input.gravity = sim.isGrinding ? tilt(roll) : hold
        names += sim.step(realDt: frame, input: input).map(evName)
        if sim.isGrinding { samples.append((sim.position.z, sim.position.y, sim.surfacePitch, sim.speed)) }
        if names.contains("railExit") || sim.state == .bailed { break }
    }
    return (samples, names, sim)
}
do {
    let di = park.rails.firstIndex { $0.name == "Down Rail" }!
    let dr = park.rails[di]
    let g = grindRun(di)
    let follows = g.samples.allSatisfy { abs($0.y - dr.height(atZ: $0.z)) < 1e-6 }
    let drop = (g.samples.first?.y ?? 0) - (g.samples.last?.y ?? 0)
    let mid = g.samples[g.samples.count / 2]
    check(g.names.contains("railLock") && !g.names.contains("bail") && follows && drop > 0.5,
          String(format: "down rail: grind follows the slope (%.2f m drop over %d frames)", drop, g.samples.count))
    check(mid.pitch < -0.02, String(format: "down rail: rider pitched nose-down mid-rail (%.3f rad)", mid.pitch))
    let fi = park.rails.firstIndex { $0.name == "Flat Rail" }!
    let fg = grindRun(fi)
    let gainDown = (g.samples.last!.speed - g.samples.first!.speed) / Double(g.samples.count)
    let gainFlat = (fg.samples.last!.speed - fg.samples.first!.speed) / Double(fg.samples.count)
    check(gainDown > gainFlat, String(format: "down rail pulls harder than a flat rail (%.4f vs %.4f m/s per frame)", gainDown, gainFlat))

    let ki = park.rails.firstIndex { $0.name == "Kinked Rail" }!
    let kr = park.rails[ki]
    let kg = grindRun(ki)
    let flatPart = kg.samples.filter { $0.z < kr.knots[0].z - 3 && $0.z > kr.knots[1].z + 0.5 }
    let downPart = kg.samples.filter { $0.z < kr.knots[1].z - 4 && $0.z > kr.knots[2].z + 2 }
    let flatOK = !flatPart.isEmpty && flatPart.allSatisfy { abs($0.y - kr.knots[0].h) < 1e-6 && abs($0.pitch) < 0.03 }
    let downOK = downPart.count > 3 && zip(downPart, downPart.dropFirst()).allSatisfy { $1.y < $0.y }
        && downPart.allSatisfy { $0.pitch < -0.01 && abs($0.y - kr.height(atZ: $0.z)) < 1e-6 }
    if !(flatOK && downOK) || kg.names.contains("bail") { print("    kinked events:", kg.names, kg.samples.count) }
    check(kg.names.contains("railLock") && !kg.names.contains("bail") && flatOK && downOK,
          "kinked rail: flat section stays level, slide follows the kink down (\(flatPart.count) flat / \(downPart.count) down frames)")
    let dfd = park.rails.firstIndex { $0.name == "Down-Flat-Down" }!
    let dg = grindRun(dfd)
    check(dg.names.contains("railLock") && !dg.names.contains("bail")
          && dg.samples.allSatisfy { abs($0.y - park.rails[dfd].height(atZ: $0.z)) < 1e-6 },
          "down-flat-down rail: grind follows every knot")
    let dbi = park.rails.firstIndex { $0.name == "Down Box" }!
    let db = grindRun(dbi)
    check(db.names.contains("railLock") && !db.names.contains("bail") && (db.samples.first!.y - db.samples.last!.y) > 0.15,
          "down box: ride on and slide down it")
}

print("--- park: jumps")
/// Rides straight at kicker `ki` from 25 m out at `speed` (optional pop), no trick.
/// Returns the landing spot, impact, verdict and events.
func jumpRun(_ ki: Int, speed: Double, pop: Bool = false, startBack: Double = 25)
    -> (spot: LandingSpot, impact: Double, vn: Double, quality: LandingQuality?, names: [String], popups: [String], sim: GameSim, launchVx: Double, landX: Double) {
    let k = park.kickers[ki]
    let sim = GameSim(course: park)
    sim.debugPlace(x: k.x, z: k.zStart + startBack, speed: speed)
    var input = SimInput()
    input.gravity = hold
    var names: [String] = []
    var popups: [String] = []
    var impact = -1.0
    var quality: LandingQuality?
    var launched = false
    var popped = false
    var launchVx = 0.0
    var lastPopup = 0
    for _ in 0..<(60 * 8) {
        input.events = []
        if pop && !popped && sim.state == .riding, let kk = sim.course.kicker(atX: sim.position.x, z: sim.position.z) {
            if kk.length - kk.local(x: sim.position.x, z: sim.position.z).s < 0.05 * sim.speed {
                input.events = [.lift]; input.liftStrength = 1; popped = true
            }
        }
        // Keep the speed you were given up to the lip.
        if sim.state == .riding && !launched { input.gravity = tilt(0, pitch: sim.speed < speed - 0.3 ? 22 : (sim.speed > speed + 0.3 ? -10 : 0)) }
        else { input.gravity = hold }
        for e in sim.step(realDt: frame, input: input) {
            names.append(evName(e))
            if case .kickerLaunch = e { launchVx = sim.velocity.x; launched = true }
            if case .land(let q, let i) = e, impact < 0 { impact = i; quality = q }
        }
        for p in sim.popups where p.id > lastPopup { lastPopup = p.id; popups.append(p.title) }
        if launched && sim.state != .air { break }
    }
    return (sim.lastLandingSpot, impact, sim.lastLandingNormalSpeed, quality, names, popups, sim, launchVx, sim.position.x)
}
do {
    let gi = park.kickers.firstIndex { $0.name == "Gap Jump" }!
    var knuckle: (Double, Double, Double, LandingQuality?, [String])?
    var sweet: (Double, Double, Double, LandingQuality?)?
    var v = 20.0
    while v < 29 {
        let r = jumpRun(gi, speed: v)
        if r.spot == .knuckle && knuckle == nil { knuckle = (v, r.impact, r.vn, r.quality, r.popups) }
        if r.spot == .sweet && sweet == nil && v > 24 { sweet = (v, r.impact, r.vn, r.quality) }
        v += 0.25
    }
    let over = jumpRun(gi, speed: 30, pop: true)
    let short = jumpRun(gi, speed: 15)
    if let k = knuckle, let s = sweet {
        print(String(format: "  gap: knuckle @%.2f m/s impact %.2f vn %.1f %@ | sweet @%.2f impact %.2f vn %.1f %@ | overshoot %@ vn %.1f | short: %@",
                     k.0, k.1, k.2, "\(k.3.map { "\($0)" } ?? "-")", s.0, s.1, s.2, "\(s.3.map { "\($0)" } ?? "-")",
                     "\(over.spot)", over.vn, "\(short.spot)"))
        check(k.3 == .sketchy && k.4.contains("KNUCKLE"), "gap jump: knuckle landing = sketchy + KNUCKLE")
        check(s.3 == .clean && s.1 < k.1 && s.2 < k.2, "gap jump: landing slope = clean and softer than the knuckle")
        check(over.vn > s.2 + 4 && over.impact > s.1, "gap jump: overshooting to the flat hits harder")
    } else {
        check(false, "gap jump: found knuckle and sweet-spot speeds (\(String(describing: knuckle)), \(String(describing: sweet)))")
    }
    // Way too slow: you drop into the ditch and ride straight into the landing face.
    var shortNames: [String] = []
    var shortPopups: [String] = []
    do {
        let sim = GameSim(course: park)
        let k = park.kickers[gi]
        sim.debugPlace(x: k.x, z: k.zStart + 25, speed: 15)
        var input = SimInput()
        input.gravity = hold
        var lastPopup = 0
        for _ in 0..<(60 * 8) where !shortNames.contains("bail") {
            shortNames += sim.step(realDt: frame, input: input).map(evName)
            for p in sim.popups where p.id > lastPopup { lastPopup = p.id; shortPopups.append(p.title + " " + p.subtitle) }
        }
    }
    check(shortNames.contains("bail") && shortPopups.contains { $0.hasPrefix("STACKED IT") },
          "gap jump: coming up short into the face slams (\(shortPopups))")

    // Small table: casing the deck at low speed is sketchy, not a slam.
    let ti = park.kickers.firstIndex { $0.name == "Small Table" }!
    let cased = jumpRun(ti, speed: 18)
    check(cased.spot == .deck && cased.quality == .sketchy && !cased.names.contains("bail"),
          "small table: casing the deck = sketchy (\(cased.spot) \(cased.popups))")

    // Step-up then step-down.
    let si = park.kickers.firstIndex { $0.name == "Step-Up" }!
    let su = park.kickers[si]
    let sd = park.kickers[si + 1]
    let up = jumpRun(si, speed: 26)
    let deckY = up.sim.position.y
    check(!up.names.contains("bail") && abs(deckY - sd.baseY) < 0.05 && up.sim.state == .riding,
          String(format: "step-up: lands up on the deck (y %.2f, deck %.2f)", deckY, sd.baseY))
    // Keep riding the same sim off the step-down.
    let sim = up.sim
    var input = SimInput()
    input.gravity = hold
    var names: [String] = []
    var launched = false
    for _ in 0..<(60 * 8) {
        names += sim.step(realDt: frame, input: input).map(evName)
        if sim.state == .air { launched = true }
        if launched && sim.state != .air { break }
    }
    check(names.contains("kickerLaunch") && sim.lastFeature?.name == "Step-Down" && !names.contains("bail")
          && sim.lastLandingSpot == .sweet,
          "step-down: launches off the deck end and lands on its landing (\(sim.lastLandingSpot))")
    _ = su

    // Hips throw you sideways, toward the ramp's angle.
    for hi in park.kickers.indices where park.kickers[hi].isHip {
        let h = park.kickers[hi]
        let r = jumpRun(hi, speed: 25)
        let sideways = r.launchVx * h.yaw > 0 && abs(r.launchVx) > 4
        let moved = (r.landX - h.x) * (h.yaw > 0 ? 1 : -1)
        check(sideways && moved > 5 && !r.names.contains("bail") && abs(r.landX) < park.halfWidth - 1,
              String(format: "%@ (yaw %+.2f): launch vx %+.1f, lands %.1f m sideways at x %.1f", h.name, h.yaw, r.launchVx, moved, r.landX))
    }
}

print("--- park: rollers")
do {
    let m = park.mounds.first { $0.kind == .rollers }!
    // Rolling through at speed: the crests throw you into small natural airs.
    let sim = GameSim(course: park)
    sim.debugPlace(x: m.x, z: m.maxZ + 8, speed: 25)
    var input = SimInput()
    input.gravity = hold
    var natural = 0
    var names: [String] = []
    var last = sim.state
    while sim.position.z > m.minZ - 5 {
        names += sim.step(realDt: frame, input: input).map(evName)
        if sim.state == .air && last == .riding { natural += 1 }
        last = sim.state
    }
    check(natural >= 2 && !names.contains("bail") && !names.contains("ollie"),
          "rollers: crests throw natural airs (\(natural)) without slams")

    // Roller pop: lift on the up-slope = the roller adds to your ollie.
    let sim2 = GameSim(course: park)
    sim2.debugPlace(x: m.x, z: m.maxZ - m.waveLength * 1.1, speed: 24)
    var popVy = 0.0
    var done = false
    for _ in 0..<(60 * 3) where !done {
        input.events = []
        let z = sim2.position.z
        let ahead = park.terrainHeight(x: m.x, z: z - 0.5), here = park.terrainHeight(x: m.x, z: z)
        let s = m.local(x: m.x, z: z).s.truncatingRemainder(dividingBy: m.waveLength)
        if sim2.state == .riding && ahead > here && s > m.waveLength * 0.3 { input.events = [.lift]; input.liftStrength = 1 }
        let ev = sim2.step(realDt: frame, input: input)
        if ev.contains(where: { evName($0) == "ollie" }) { popVy = sim2.velocity.y; done = true }
    }
    check(popVy > GameSim.ollieMaxVy + 1.0,
          String(format: "roller pop: ollie off the up-slope leaves at %.1f m/s (flat max %.1f)", popVy, GameSim.ollieMaxVy))
}

print("--- park: respawn after a bail, per line")
/// Rides into feature `f` from 40 m out and does something stupid on it.
func bailOn(_ f: FeatureLine) -> (bailed: Bool, respawn: Vec3?, speed: Double, reason: String, after: [String]) {
    let sim = GameSim(course: park)
    // 40 m out, or just past the previous feature on the same spot.
    var startZ = f.zStart + 40
    for o in park.featureLines where o.kind != .terrain && abs(o.x - f.x) < 3 && o.zEnd > f.zStart && o.zEnd - 4 < startZ {
        startZ = max(f.zStart + 15, o.zEnd - 4)
    }
    sim.debugPlace(x: f.x, z: startZ, speed: max(20, f.entrySpeed))
    var input = SimInput()
    input.gravity = hold
    var bailed = false
    var respawn: Vec3?
    var reason = ""
    var lastPopup = 0
    var tossT = -1.0
    var after: [String] = []
    var lifted = false
    var grindFrames = 0
    var roll = 0.0
    for _ in 0..<(60 * 14) {
        input.events = []
        input.tossLive = nil
        if sim.isGrinding { grindFrames += 1 } else { grindFrames = 0 }
        if respawn != nil {
            // Second go: ride it properly.
            input.gravity = hold
            if f.kind == .rail {
                let d = sim.position.z - f.zStart
                if !lifted && sim.state == .riding && d > 0 && d < sim.speed * 0.32 {
                    input.events = [.lift]; input.liftStrength = 1; lifted = true
                }
                if sim.isGrinding { roll -= sim.balance * 0.25; input.gravity = tilt(roll) } else { roll = 0 }
            }
        } else {
            switch f.kind {
            case .kicker, .hip:
                // Toss a sideways 265: always a slam.
                if case .window = sim.trickPhase, tossT < 0 { tossT = 0; input.events = [.tossStart]; input.inFreefall = true }
                if tossT >= 0 && input.inFreefall {
                    tossT += frame
                    if tossT > 0.5 { input.inFreefall = false; input.events = [.tossCatch(TossRotation(x: 0, y: 0, z: 265), airTime: 0.5)] }
                }
            case .rail, .box:
                let d = sim.position.z - f.zStart
                if f.kind == .rail && !lifted && sim.state == .riding && d > 0 && d < sim.speed * 0.32 {
                    input.events = [.lift]; input.liftStrength = 1; lifted = true
                }
                // Lean way off the rail (once the balance frame has calibrated).
                input.gravity = sim.isGrinding && grindFrames > 15 ? tilt(30) : hold
            case .terrain:
                break
            }
        }
        let ev = sim.step(realDt: frame, input: input)
        if respawn != nil { after += ev.map(evName) }
        for p in sim.popups where p.id > lastPopup {
            lastPopup = p.id
            if p.style == .bail { reason = p.subtitle }
        }
        if sim.state == .bailed { bailed = true }
        if bailed && respawn == nil && sim.state == .riding {
            respawn = sim.position
            if case .rail = f.kind { lifted = false }
        }
        if respawn != nil && after.contains(where: { $0 == "kickerLaunch" || $0 == "railLock" || $0 == "bail" })
            && after.contains(where: { $0 == "land" || $0 == "railExit" || $0 == "bail" }) && sim.state == .riding { break }
    }
    return (bailed, respawn, 0, reason, after)
}
do {
    func pick(_ name: String, _ line: ParkLine) -> FeatureLine { park.features(on: line).first { $0.name == name }! }
    for f in [pick("Medium Table", .jump), pick("Gap Jump", .jump), pick("Down Rail", .jib), pick("Long Box", .jib),
              pick("Hip", .freeride), pick("Side Hit", .freeride)] {
        let r = bailOn(f)
        let ok = r.bailed && r.respawn != nil && abs(r.respawn!.x - f.x) < 0.01
            && abs(r.respawn!.z - (f.zStart + Course.respawnRunIn)) < 0.01
        check(ok, String(format: "%@ %@: bail (%@) -> respawn x %.1f z %.1f (feature x %.1f z %.1f)",
                         f.line?.title ?? "-", f.name, r.reason, r.respawn?.x ?? .nan, r.respawn?.z ?? .nan, f.x, f.zStart))
        let again = r.after.contains("kickerLaunch") || r.after.contains("railLock")
        check(again && !r.after.contains("bail"), "  ...and from there you ride it again clean (\(r.after.filter { $0 == "kickerLaunch" || $0 == "railLock" || $0 == "land" }))")
    }
    // Bail out on the rollers: respawn before them on the freeride line.
    let rl = park.features(on: .freeride).first { $0.name == "Rollers" }!
    let rp = park.respawnPoint(bailX: rl.x + 1, z: rl.zStart - 30, last: rl)
    check(abs(rp.x - rl.x) < 0.01 && abs(rp.z - (rl.zStart + Course.respawnRunIn)) < 0.01, "freeride rollers: respawn uphill of them on the line")
}

do {
    // Grinded the Down Rail, then rode into the Kinked Rail without popping:
    // you respawn before the kinked rail, not back at the down rail.
    let jib = park.features(on: .jib)
    let down = jib.first { $0.name == "Down Rail" }!
    let kinked = jib.first { $0.name == "Kinked Rail" }!
    let p = park.respawnPoint(bailX: kinked.x, z: kinked.zStart - 1, last: down)
    let q = park.respawnPoint(bailX: down.x, z: down.zEnd - 15, last: down)
    check(abs(p.z - (kinked.zStart + Course.respawnRunIn)) < 0.01 && abs(q.z - (down.zStart + Course.respawnRunIn)) < 0.01,
          String(format: "respawn picks the feature you went down on (kinked: z %.0f, down-rail runout: z %.0f)", p.z, q.z))
}

print("--- park: fuzz")
do {
    var rng = SeededRandom(seed: 99)
    var ok = true
    var finished = 0
    for run in 0..<4 {
        let sim = GameSim(course: park)
        var input = SimInput()
        var roll = 0.0
        for _ in 0..<(60 * 400) {
            roll = clamp(roll + rng.range(-3, 3), -40, 40)
            input.gravity = sim.state == .countdown ? hold : tilt(roll, pitch: rng.range(-25, 25))
            input.events = []
            let r = rng.unit()
            if r < 0.01 { input.events.append(.lift) }
            else if r < 0.015 { input.events.append(.tossStart); input.inFreefall = true }
            else if r < 0.02 {
                input.inFreefall = false
                input.events.append(.tossCatch(TossRotation(x: rng.range(-400, 400), y: rng.range(-90, 90), z: rng.range(-800, 800)), airTime: 0.4))
            } else if r < 0.022 { input.events.append(.tossCancel); input.inFreefall = false }
            input.liftStrength = rng.unit()
            input.yawSinceLift += rng.range(-5, 5)
            input.grabZone = rng.unit() < 0.3 ? .nose : nil
            input.tossLive = input.inFreefall ? TossRotation(x: 0, y: 0, z: rng.range(-300, 300)) : nil
            sim.step(realDt: rng.range(0.008, 0.05), input: input)
            let vals = [sim.position.x, sim.position.y, sim.position.z, sim.speed, sim.heading, sim.timeScale,
                        sim.pose.spin, sim.pose.flip, sim.pose.roll, sim.pose.crouch, sim.cameraRoll, sim.surfacePitch,
                        sim.surfaceUp.x, sim.surfaceUp.y, sim.surfaceUp.z]
            if vals.contains(where: { !$0.isFinite }) { ok = false; print("NaN in park run \(run)"); break }
            if abs(sim.position.x) > park.halfWidth { ok = false; print("escaped park run \(run)"); break }
            if sim.state == .riding && sim.position.y < park.groundHeight(x: sim.position.x, z: sim.position.z) - 0.01 {
                ok = false; print("under the snow in park run \(run) at z \(sim.position.z)"); break
            }
            if sim.state == .finished { finished += 1; break }
        }
    }
    check(ok && finished == 4, "park fuzz: 4 random runs finite, in bounds, above the snow, all finished (\(finished))")
}

// Steering sign must not depend on how you hold the phone: dipping the right
// edge reads as positive roll whether the nose is up, level, flat or down.
do {
    var allRight = true
    for pitchDeg in [-60.0, -30.0, -5.0, 0.0, 5.0, 20.0, 45.0, 80.0] {
        // Base hold: screen up, nose pitched by pitchDeg (+ = nose up toward you).
        let p = rad(pitchDeg)
        let g0 = Vec3(0, -sin(p), -cos(p))
        let f = TiltFrame(gravity: g0)
        // Dip the right edge 10°: gravity gains a +x component.
        let r = rad(10)
        let g1 = Vec3(sin(r), g0.y * cos(r), g0.z * cos(r))
        let roll = f.roll(g1)
        if !(roll > 8 && roll < 12) { allRight = false; print("   pitch \(pitchDeg): roll \(roll)") }
        check(abs(f.roll(g0)) < 0.01, "neutral roll is 0 at pitch \(pitchDeg)")
    }
    check(allRight, "right-edge dip = +roll at every hold pitch (nose down included)")
}


// MARK: - Terrain engine: surface physics on the test park

print("--- terrain: test park")
let tp = Course.testPark
let tpIssues = ParkSpec.testPark.validate()
check(tpIssues.isEmpty, "test park validates (\(tpIssues.count) issues) \(tpIssues.prefix(4))")
check(ParkSpec.auroraPeak.validate().isEmpty, "Aurora Peak validates \(ParkSpec.auroraPeak.validate().prefix(4))")
do {
    let kinds = Set(tp.shapes.map(\.kind))
    check(kinds.count == TerrainKind.allCases.count - 1, "test park has every terrain kind but `drop` (\(kinds.count))")
    let styles = Set(tp.rails.map(\.style))
    check(styles.count == RailStyle.allCases.count, "test park has every rail style (\(styles.map(\.rawValue).sorted()))")
    check(tp.featureLines.count >= 40, "test park: \(tp.featureLines.count) features, \(tp.routes.count) routes, \(tp.props.count) props")
    // Height field sanity over the whole park: finite, no unintended cliffs.
    var worst = 0.0, bad = 0
    var z = 0.0
    while z > tp.finishZ {
        var x = -tp.halfWidth
        while x <= tp.halfWidth {
            let s = tp.surface(x: x, z: z)
            if !s.height.isFinite || !s.normal.x.isFinite || !s.normal.y.isFinite { bad += 1 }
            if s.kicker == nil && !s.legacy { worst = max(worst, s.steepness) }
            x += 0.7
        }
        z -= 0.7
    }
    check(bad == 0 && worst < rad(87), String(format: "surface finite everywhere, steepest analytic slope %.1f° (< 87°)", deg(worst)))
    // Spatial hash agrees with brute force.
    var mismatch = 0
    var rng = SeededRandom(seed: 5)
    for _ in 0..<4000 {
        let x = rng.range(-36, 36), z = rng.range(tp.finishZ, 0)
        let brute = tp.shapes.reduce(0.0) { $0 + $1.height(x: x, z: z) } + tp.mounds.reduce(0.0) { $0 + $1.height(x: x, z: z) }
        if abs(brute - tp.terrainRelHeight(x: x, z: z)) > 1e-9 { mismatch += 1 }
    }
    check(mismatch == 0, "spatial hash matches brute-force heights (\(mismatch) mismatches)")
    // Analytic gradients agree with finite differences on shapes.
    var gradErr = 0.0
    for sh in tp.shapes {
        for _ in 0..<300 {
            let x = rng.range(sh.minX, sh.maxX), z = rng.range(sh.minZ, sh.maxZ)
            let e = sh.eval(x: x, z: z)
            guard abs(e.hx) + abs(e.hz) < 6 else { continue }
            let d = 1e-5
            let fx = (sh.height(x: x + d, z: z) - sh.height(x: x - d, z: z)) / (2 * d)
            let fz = (sh.height(x: x, z: z + d) - sh.height(x: x, z: z - d)) / (2 * d)
            gradErr = max(gradErr, abs(fx - e.hx) + abs(fz - e.hz))
        }
    }
    check(gradErr < 2e-3, String(format: "analytic shape gradients match finite differences (max err %.1e)", gradErr))
    // Render sampling helper.
    let ml = tp.meshLines(minX: -36, maxX: 36, minZ: -520, maxZ: -370)
    let g = tp.sampleHeights(xs: ml.xs, zs: ml.zs)
    check(ml.xs.count > 72 && g.heights.count == ml.zs.count && g.heights.allSatisfy { $0.count == ml.xs.count && $0.allSatisfy(\.isFinite) },
          "meshLines/sampleHeights: \(ml.xs.count) x \(ml.zs.count) adaptive grid over the pipe")
}

/// Runs `sim` for up to `seconds`, `control` sets the steer (-1...1) / events
/// each frame and can stop the run by returning false.
struct TraceSample { var p: Vec3; var v: Double; var state: RiderState; var steep: Double; var wall: Double; var big: Bool }
func runTrace(_ sim: GameSim, seconds: Double,
              control: (GameSim, inout SimInput, inout Double) -> Bool) -> (s: [TraceSample], events: [String], finite: Bool) {
    var input = SimInput()
    input.gravity = hold
    var out: [TraceSample] = []
    var evs: [String] = []
    var finite = true
    var roll = 0.0
    var steerCmd = 0.0
    for _ in 0..<Int(seconds * 60) {
        input.events = []
        if !control(sim, &input, &steerCmd) { break }
        if sim.isGrinding { roll -= sim.balance * 0.25; input.gravity = tilt(roll) } else {
            roll = 0
            input.gravity = tilt(GameSim.tiltForSteer(clamp(steerCmd, -1, 1)))
        }
        evs += sim.step(realDt: frame, input: input).map(evName)
        let p = sim.position
        if !(p.x.isFinite && p.y.isFinite && p.z.isFinite && sim.speed.isFinite && sim.velocity.x.isFinite
             && sim.heading.isFinite && sim.surfaceUp.y.isFinite) { finite = false; break }
        out.append(TraceSample(p: p, v: sim.speed, state: sim.state, steep: sim.surfaceSteepness, wall: sim.onTransition,
                               big: sim.isBigAir))
    }
    return (out, evs, finite)
}
func shape(_ id: String) -> TerrainShape { tp.shapes.first { $0.id == id }! }
func rail(_ id: String) -> Rail { tp.rails.first { $0.id == id }! }

print("--- terrain: speed & energy")
do {
    func gain(x: Double, z: Double) -> Double {
        let sim = GameSim(course: tp)
        sim.debugPlace(x: x, z: z, speed: 15)
        let r = runTrace(sim, seconds: 1.0) { _, _, _ in true }
        return (r.s.last?.v ?? 0) - 15
    }
    let steep = gain(x: 0, z: -640), cruisy = gain(x: 8, z: -8), flats = gain(x: 0, z: -1030)
    check(steep > cruisy + 0.8 && cruisy > flats + 0.8,
          String(format: "speed gain over 1 s: 26° %+.2f > 15° %+.2f > 7° %+.2f m/s", steep, cruisy, flats))
    // Plain 15° snow on the test park rides exactly like the classic run.
    let a = GameSim(course: tp), b = GameSim(course: .classic)
    a.debugPlace(x: 8, z: -5, speed: 14)
    b.debugPlace(x: 8, z: -5, speed: 14)
    var same = true
    for i in 0..<40 {
        var inp = SimInput()
        inp.gravity = tilt(i < 20 ? 6 : -4)
        a.step(realDt: frame, input: inp)
        b.step(realDt: frame, input: inp)
        if abs(a.position.x - b.position.x) > 1e-9 || abs(a.speed - b.speed) > 1e-9 || abs(a.heading - b.heading) > 1e-12 { same = false }
    }
    check(same, "plain 15° snow: steering + speed identical to the classic model")

    // Energy: climbing a wall (no tuck, no steering) can never add speed.
    let sim = GameSim(course: tp)
    sim.debugPlace(x: 12, z: -957, speed: 14, heading: 1.15)
    let g = GameSim.gravityAccel, ca = cos(tp.slopeAngle), sa = sin(tp.slopeAngle)
    var worstGain = -1e9
    var climbed = 0.0
    var prev: (e: Double, h: Double)?
    let r = runTrace(sim, seconds: 2.5) { s, _, steer in
        steer = s.onTransition > 0.05 ? 0 : 1
        return s.state == .riding
    }
    for smp in r.s where smp.state == .riding {
        let h = smp.p.y * ca + smp.p.z * sa
        let e = 0.5 * smp.v * smp.v + g * h
        if let p = prev, h > p.h + 1e-4, smp.wall > 0.05 { worstGain = max(worstGain, e - p.e); climbed += h - p.h }
        prev = (e, h)
    }
    check(climbed > 1 && worstGain <= 1e-6, String(format: "energy: climbing %.1f m up the quarterpipe never gains energy (worst step %+.2e J/kg)", climbed, worstGain))
}

print("--- terrain: halfpipe")
do {
    let pipe = shape("b-pipe")
    let floorY = { (z: Double) in tp.groundHeight(x: pipe.x, z: z) }
    let sim = GameSim(course: tp)
    let start = pipe.point(s: 32, t: 0)
    sim.debugPlace(x: start.x, z: start.z, speed: 15)
    var phase = 0, airs = 0, wasAir = false
    var maxRise = 0.0
    var landedIn = 0
    var landX: [Double] = []
    var bigAirs = 0
    let r = runTrace(sim, seconds: 9) { s, _, steer in
        if s.state == .air && !wasAir { airs += 1; if s.isBigAir { bigAirs += 1 } }
        if s.state == .riding && wasAir {
            landX.append(s.position.x)
            if abs(s.position.x - pipe.x) < 6 + 4.8 { landedIn += 1 }
        }
        wasAir = s.state == .air
        maxRise = max(maxRise, s.position.y - floorY(s.position.z))
        // Alternate walls: aim at the next wall until you're up it, then let go.
        if s.state == .riding {
            if s.onTransition > 0.3 { steer = 0 } else {
                let side: Double = phase % 2 == 0 ? -1 : 1
                steer = side
                if (s.position.x - pipe.x) * side > 3 { phase += 0 }
            }
            if s.onTransition > 0.3 && s.surfaceUp.x * (phase % 2 == 0 ? -1 : 1) < 0 { }
        }
        if s.state == .air && s.velocity.y < 0 { phase = airs }   // next wall after each air
        return s.state != .bailed && s.position.z > pipe.minZ + 25
    }
    check(r.finite, "halfpipe: no NaN")
    check(maxRise > 4.0, String(format: "halfpipe: rode up the wall to %.1f m above the floor", maxRise))
    check(bigAirs >= 1 && r.events.contains("kickerLaunch") && r.events.contains("slowMoStart"),
          "halfpipe: aired out of the coping as a big air (\(airs) airs, \(bigAirs) big)")
    check(!r.events.contains("bail") && landedIn >= 1,
          "halfpipe: air came back down into the pipe (landed at x \(landX.map { Int($0) }))")
}

print("--- terrain: quarterpipe, spine, ball, bowl, wallride, cliff")
do {
    let qp = shape("d-qp")
    let sim = GameSim(course: tp)
    sim.debugPlace(x: qp.x - 10, z: qp.z + 14, speed: 14, heading: 1.15)
    var landX: Double?
    var landSteep = 0.0
    var big = false
    var wasAir = false
    var t = 0.0
    let r = runTrace(sim, seconds: 9) { s, _, steer in
        t += frame
        if landX == nil { steer = s.onTransition > 0.05 || s.state == .air ? 0 : 1 } else { steer = 0 }
        if s.isBigAir { big = true }
        if wasAir && s.state == .riding && landX == nil { landX = s.position.x; landSteep = s.surfaceSteepness; t = 0 }
        wasAir = s.state == .air
        return s.state != .bailed && (landX == nil || t < 1.0)
    }
    let run = 3.92
    check(r.finite && big && !r.events.contains("bail"), "quarterpipe: big air off the coping, no bail")
    check(landX.map { $0 > qp.x && $0 < qp.x + run } ?? false && landSteep > rad(15),
          String(format: "quarterpipe: air lands back on the transition (x %.1f on %.0f°, transition %.1f...%.1f)", landX ?? .nan,
                 deg(landSteep), qp.x, qp.x + run))
    check(r.s.last.map { $0.p.x < (landX ?? 0) - 1 && $0.state == .riding } ?? false, "quarterpipe: rides back down off the wall")
}
do {
    let sp = shape("d-spine")
    let sim = GameSim(course: tp)
    sim.debugPlace(x: sp.x, z: sp.z + 16, speed: 15)
    var tookOff: Double?, landed: Double?
    var wasAir = false
    let r = runTrace(sim, seconds: 8) { s, _, _ in
        if s.state == .air && !wasAir && tookOff == nil { tookOff = s.position.z }
        if s.state == .riding && wasAir && landed == nil { landed = s.position.z }
        wasAir = s.state == .air
        return s.state != .bailed && s.position.z > sp.z - 25
    }
    let far = sp.z - sp.localBounds.sHi
    check(r.finite && !r.events.contains("bail") && (tookOff.map { abs($0 - sp.z) < 1.5 } ?? false)
          && (landed.map { $0 < sp.z && $0 > far } ?? false),
          String(format: "spine transfer: takes off at the ridge (z %.1f vs %.1f) and lands on the far side (z %.1f)", tookOff ?? .nan, sp.z, landed ?? .nan))
}
do {
    let b = shape("d-ball")
    let sim = GameSim(course: tp)
    sim.debugPlace(x: b.x, z: b.z + 14, speed: 10)
    var top = -1e9
    let r = runTrace(sim, seconds: 4) { s, _, _ in
        top = max(top, s.position.y - tp.baseHeight(atZ: s.position.z))
        return s.state != .bailed && s.position.z > b.z - 16
    }
    check(r.finite && !r.events.contains("bail") && top > 3.0 && (r.s.last?.p.z ?? 0) <= b.z - 15,
          String(format: "ball: ride up and over it (peak %.1f m) and away clean", top))
}
do {
    let bowl = shape("d-bowl")
    let sim = GameSim(course: tp)
    let entry = bowl.point(s: -12, t: 0)
    sim.debugPlace(x: entry.x, z: entry.z, speed: 11)
    var wallTime = 0.0
    var t = 0.0
    let r = runTrace(sim, seconds: 10) { s, _, steer in
        t += frame
        steer = s.state == .riding ? (Int(t / 1.6) % 2 == 0 ? 0.9 : -0.9) : 0
        if s.onTransition > 0.5 { wallTime += frame }
        return s.state != .bailed && s.position.z > bowl.minZ
    }
    check(r.finite && !r.events.contains("bail"), "bowl: carving the bowl for \(Int(t)) s, no NaN, no bail")
    check(wallTime > 0.4, String(format: "bowl: carved its walls (%.1f s on the wall)", wallTime))
}
do {
    let w = shape("d-wallride")
    let sim = GameSim(course: tp)
    sim.debugPlace(x: w.x + 4, z: w.z + 24, speed: 15, heading: -0.3)
    var onWallFrom: Double?, onWallTo = 0.0
    var maxH = 0.0
    let r = runTrace(sim, seconds: 4) { s, _, steer in
        let h = s.position.y - tp.baseHeight(atZ: s.position.z)
        maxH = max(maxH, h)
        if s.onTransition > 0.5 && s.state == .riding {
            if onWallFrom == nil { onWallFrom = s.position.z }
            onWallTo = s.position.z
        }
        // Ride at it at a shallow angle, then let it carry you along.
        steer = s.onTransition > 0.15 ? 0 : -0.3
        return s.state != .bailed && s.position.z > w.minZ - 10
    }
    let traverse = (onWallFrom ?? 0) - onWallTo
    check(r.finite && !r.events.contains("bail") && maxH > 1.5 && traverse > 6,
          String(format: "wallride: traversed %.1f m along the wall, up to %.1f m high, no bail", traverse, maxH))
}
do {
    let c = shape("c-cliff")
    func drop(speed: Double) -> (vn: Double, quality: String, big: Bool, finite: Bool) {
        let sim = GameSim(course: tp)
        sim.debugPlace(x: c.x, z: c.z + 6, speed: speed)
        var big = false
        var q = ""
        let r = runTrace(sim, seconds: 5) { s, _, _ in
            if s.isBigAir { big = true }
            return s.state == .riding || s.state == .air
        }
        for (i, e) in r.events.enumerated() where e == "land" { q = i < r.events.count ? e : "" }
        if r.events.contains("bail") { q = "bail" }
        return (sim.lastLandingNormalSpeed, q, big, r.finite)
    }
    let slow = drop(speed: 9), fast = drop(speed: 26)
    check(slow.finite && fast.finite && slow.quality == "land" && slow.vn < GameSim.hardNormalSpeed,
          String(format: "cliff drop at 9 m/s: lands on the steep landing (vn %.1f)", slow.vn))
    check(fast.vn > slow.vn, String(format: "cliff drop: overshooting the landing at 26 m/s hits harder (vn %.1f vs %.1f)", fast.vn, slow.vn))
    check(slow.big || fast.big, "cliff drop: a big drop opens the toss window")
}

print("--- terrain: rails in 3D")
func grindTrace(_ rl: Rail, speed: Double = 14, pop: Bool = true) -> (s: [TraceSample], events: [String], finite: Bool, sim: GameSim) {
    let sim = GameSim(course: tp)
    let t0 = rl.tangent(at: 0)
    let h0 = atan2(t0.x, -t0.z)
    let back = 7.0
    sim.debugPlace(x: rl.start.x - sin(h0) * back, z: rl.start.z + cos(h0) * back, speed: speed, heading: h0)
    var lifted = !pop
    let r = runTrace(sim, seconds: 5) { s, inp, steer in
        steer = 0
        let d = hypot(s.position.x - rl.start.x, s.position.z - rl.start.z)
        if !lifted && s.state == .riding && d < s.speed * 0.32 { inp.events = [.lift]; inp.liftStrength = 1; lifted = true }
        return s.state != .bailed && !(s.state == .riding && lifted && s.position.z < rl.end.z - 6)
    }
    return (r.s, r.events, r.finite, sim)
}
do {
    let cr = rail("r-c")
    let g = grindTrace(cr)
    let grinding = g.s.filter { $0.state == .grind }
    var worst = 0.0
    for smp in grinding.dropFirst(12) { worst = max(worst, cr.closestPlan(x: smp.p.x, z: smp.p.z).dist) }
    let turned = grinding.count > 2 ? abs(atan2(grinding.last!.p.x - grinding[grinding.count - 3].p.x,
                                                -(grinding.last!.p.z - grinding[grinding.count - 3].p.z))) : 0
    check(g.finite && g.events.contains("railLock") && !g.events.contains("bail") && worst < 0.03 && turned > 0.6,
          String(format: "C-rail: slide follows the curve (max %.3f m off, turned %.0f°)", worst, deg(turned)))
}
do {
    let rb = rail("r-rainbow")
    let g = grindTrace(rb)
    let ys = g.s.filter { $0.state == .grind }.map(\.p.y)
    let peak = ys.max() ?? 0
    check(g.events.contains("railLock") && !g.events.contains("bail") && peak > rb.maxY - 0.05 && peak > (ys.last ?? 0) + 0.5,
          String(format: "rainbow: up and over the arc (%.2f -> %.2f -> %.2f)", ys.first ?? .nan, peak, ys.last ?? .nan))
}
do {
    let pj = rail("r-pole")
    let g = grindTrace(pj, speed: 12, pop: false)
    let ys = g.s.filter { $0.state == .grind }.map { $0.p.y - tp.baseHeight(atZ: $0.p.z) }
    check(g.events.contains("railLock") && !g.events.contains("bail") && (ys.max() ?? 0) > 0.8,
          String(format: "pole jam: ride onto the low end and up it (top %.2f m)", ys.max() ?? .nan))
}
do {
    var ok = 0
    var names: [String] = []
    for id in ["r-box", "r-flat", "r-down", "r-kink", "r-dfd", "r-s", "r-ledge", "r-tube", "r-log", "r-gap"] {
        let rl = rail(id)
        let g = grindTrace(rl, pop: rl.style != .box)
        if g.finite && g.events.contains("railLock") && g.events.contains("railExit") && !g.events.contains("bail") { ok += 1 } else { names.append(id) }
    }
    check(ok == 10, "every other rail style locks on and slides off clean (\(ok)/10) \(names)")
    // Gap rail: the ditch under it doesn't swallow you while sliding.
    let gr = rail("r-gap")
    let g = grindTrace(gr)
    let low = g.s.filter { $0.state == .grind }.map { $0.p.y - tp.groundHeight(x: $0.p.x, z: $0.p.z) }.max() ?? 0
    check(low > 1.5, String(format: "gap rail: slides over the ditch (%.1f m above its floor)", low))
}

print("--- terrain: respawn & bots")
do {
    // Bail anywhere: you come back on clear snow uphill, never inside a feature.
    var bad: [String] = []
    for f in tp.featureLines {
        let p = tp.respawnPoint(bailX: f.x, z: f.zEnd - 2, last: f)
        if !tp.isClearSpot(x: p.x, z: p.z) && p.z < tp.startZ { bad.append(f.id) }
        if p.z < f.zStart - 1 { bad.append(f.id + "<") }
    }
    check(bad.isEmpty, "respawn before every test-park feature lands on clear snow uphill of it \(bad.prefix(5))")
}
do {
    func routePlan(_ c: Course, _ id: String) -> [FeatureLine] {
        var out: [FeatureLine] = []
        for f in c.features(onRoute: id) where f.kind != .terrain && !out.contains(where: { abs($0.zStart - f.zStart) < 1 }) { out.append(f) }
        return out.sorted { $0.zStart > $1.zStart }
    }
    let jumps = parkBot(plan: routePlan(tp, "jumps"), course: tp, route: "jumps", verbose: CommandLine.arguments.contains("-v"))
    check(jumps.finished && jumps.bails == 0, "test park jump route bot: finished clean (\(jumps.launches.count) launches, bails \(jumps.bailReasons))")
    let jibs = parkBot(plan: routePlan(tp, "jibs"), course: tp, route: "jibs", verbose: CommandLine.arguments.contains("-v"))
    check(jibs.finished && jibs.grinds.count >= 8, "test park jib route bot: finished, \(jibs.grinds.count) grinds (\(jibs.grinds)) bails \(jibs.bailReasons)")
}
do {
    // Fuzz the whole test park: random steering / pops / tucks for a full run.
    var rng = SeededRandom(seed: 2024)
    var allOK = true
    var finished = 0
    for run in 0..<6 {
        let sim = GameSim(course: tp)
        sim.debugPlace(x: rng.range(-20, 20), z: -2, speed: 13)
        var input = SimInput()
        var steerT = 0.0
        var steerV = 0.0
        for _ in 0..<(60 * 150) {
            steerT -= frame
            if steerT <= 0 { steerT = rng.range(0.3, 2.0); steerV = rng.range(-1, 1) }
            input.events = rng.unit() < 0.01 ? [.lift] : []
            input.liftStrength = rng.unit()
            input.gravity = tilt(GameSim.tiltForSteer(steerV), pitch: rng.unit() < 0.5 ? 0 : rng.range(-15, 20))
            sim.step(realDt: frame, input: input)
            let p = sim.position
            if !(p.x.isFinite && p.y.isFinite && p.z.isFinite && sim.speed.isFinite) || abs(p.x) > tp.halfWidth + 1 {
                allOK = false
                print("   fuzz run \(run) broke at", p, sim.state)
                break
            }
            if sim.state == .finished { finished += 1; break }
        }
    }
    check(allOK, "test park fuzz: 6 random full runs stay finite and in bounds (\(finished) reached the finish)")
}

runStarfallTests()

print(failures == 0 ? "\nALL PASS" : "\n\(failures) FAILURE(S)")
exit(failures == 0 ? 0 : 1)
