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
    return Vec3(-sin(r), base.y * cos(r), base.z * cos(r))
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
    let sim = GameSim()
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
    let sim = GameSim()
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
    let sim = GameSim()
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
    check(small > 0.02 && small < 0.12 && full > 1.0, String(format: "small tilt = small correction: 4° -> %.3f rad, 25° -> %.2f rad", small, full))
    check(GameSim.steerCurve(roll: 1.0) == 0, "deadzone eats 1° of tremor")
    let inv = GameSim.steerCurve(roll: GameSim.tiltForSteer(0.37))
    check(abs(inv - 0.37) < 1e-4, "tiltForSteer inverts steerCurve")
    // Soft wall: holding full tilt into the edge never hits the hard limit hard.
    let sim = GameSim()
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
    let sim = GameSim()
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
    let sim = GameSim()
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
    let sim = GameSim()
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
    let sim2 = GameSim()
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
        if sim2.isGrinding { input.gravity = tilt(-sim2.balance * 0.6) } else { input.gravity = hold }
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
        let sim = GameSim()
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
let sim = GameSim()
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
    if sim.isGrinding { botRoll += sim.balance * 0.25 } else { botRoll = rollDeg }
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

print(failures == 0 ? "\nALL PASS" : "\n\(failures) FAILURE(S)")
exit(failures == 0 ? 0 : 1)
