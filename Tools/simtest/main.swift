import Foundation

func check(_ c: Bool, _ msg: String) { print(c ? "PASS" : "FAIL", msg) }

// --- Trick classification
let t1 = TrickBook.classify(TossRotation(x: 5, y: -10, z: 350), goofy: false, ridingSwitch: false)
check(t1.name == "Frontside 360" && t1.quality == .clean, "fs360 -> \(t1.name) \(t1.quality) \(t1.points)")
let t2 = TrickBook.classify(TossRotation(x: 0, y: 0, z: -560), goofy: false, ridingSwitch: false)
check(t2.name == "Backside 540" && t2.switchesStance, "bs540 -> \(t2.name)")
let t3 = TrickBook.classify(TossRotation(x: 340, y: 0, z: 10), goofy: false, ridingSwitch: false)
check(t3.name == "Backflip", "backflip -> \(t3.name)")
let t4 = TrickBook.classify(TossRotation(x: 0, y: 700, z: 720), goofy: false, ridingSwitch: true)
check(t4.name == "Switch Frontside Double Cork 720", "dbl cork -> \(t4.name) \(t4.points)")
let t5 = TrickBook.classify(TossRotation(x: 0, y: 0, z: 100), goofy: false, ridingSwitch: false)
check(t5.quality == .bail, "100 deg -> \(t5.quality)")
let t6 = TrickBook.classify(TossRotation(x: 0, y: 0, z: 300), goofy: true, ridingSwitch: false)
check(t6.name == "Backside 360" && t6.quality == .sketchy, "goofy ccw 300 -> \(t6.name) \(t6.quality)")

// --- Gesture detector
let gd = GestureDetector()
var t = 0.0
let hold = Vec3(0, -0.7071, -0.7071)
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
    check(ev[0] == .tossStart && abs(r.z - 216) < 30, "toss rot z=\(Int(r.z)) air=\(air)")
} else { check(false, "toss events \(ev)") }

// Spinning toss that never reads weightless (centripetal 0.7 g), 2 turns in 0.7 s
feed(30)
_ = gd.drainEvents()
let w = 2 * 2 * Double.pi / 0.7
for _ in 0..<70 { t += 0.01; gd.feed(MotionSample(timestamp: t, gravity: hold, userAcceleration: -hold * 0.3, rotationRate: Vec3(0, 0, w))) }
feed(15)
ev = gd.drainEvents()
if ev.count == 2, case .tossCatch(let r, _) = ev[1] { check(abs(r.z - 720) < 60, "spin toss z=\(Int(r.z))") } else { check(false, "spin toss events \(ev)") }
// Fast backflip
for _ in 0..<40 { t += 0.01; gd.feed(MotionSample(timestamp: t, gravity: hold, userAcceleration: -hold * 0.5, rotationRate: Vec3(2 * .pi / 0.4, 0, 0))) }
feed(15)
ev = gd.drainEvents()
if ev.count == 2, case .tossCatch(let r, _) = ev[1] { check(abs(r.x - 360) < 50, "flip toss x=\(Int(r.x))") } else { check(false, "flip events \(ev)") }
// Carving wobble must not trigger
for i in 0..<200 { t += 0.01; gd.feed(MotionSample(timestamp: t, gravity: hold, userAcceleration: .zero, rotationRate: Vec3(0, 1.5 * sin(Double(i) * 0.1), 0.5))) }
ev = gd.drainEvents()
check(ev.isEmpty, "carving no events \(ev)")

// --- Full sim run with a bot rider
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
for frame in 0..<(60 * 120) {
    simT += 1.0 / 60
    input.events = []
    input.recenter = false
    // steer toward target x
    let c = sim.course
    var targetX = 0.0
    let z = sim.position.z
    if let r = c.rails.first(where: { z > $0.zEnd && z < $0.zStart + 45 }) { targetX = r.x }
    else if let k = c.kickers.first(where: { z > $0.zLip && z < $0.zStart + 25 }) { targetX = k.x }
    let desiredHeading = clamp((targetX - sim.position.x) * 0.3, -0.6, 0.6)
    let rollDeg = clamp(desiredHeading / 1.05, -1, 1) * 20
    if sim.isGrinding { botRoll += sim.balance * 0.25 } else { botRoll = rollDeg }
    let r = rad(botRoll)
    input.gravity = Vec3(-sin(r), -cos(r) * 0.7071, -cos(r) * 0.7071)

    // ollie before rails, with yaw for some
    for (i, rl) in c.rails.enumerated() where !ollieDone.contains(i) && !rl.isBox && sim.state == .riding && z < rl.zStart + 5 && z > rl.zStart {
        ollieDone.insert(i)
        input.events.append(.lift)
        input.yawSinceLift = i == 0 ? 0 : 0
        pendingSlideYaw = i == 2 ? 85 : 0
    }
    if sim.state == .air && sim.airKind == .ollie { input.yawSinceLift = approach(input.yawSinceLift, pendingSlideYaw, rate: 8, dt: 1.0/60) }
    if sim.state == .riding { if !(sim.isGrinding) && pendingSlideYaw == 0 { input.yawSinceLift = 0 } }

    // toss at kickers
    if case .window = sim.trickPhase, tossPlan == nil, tossIndex < tosses.count {
        tossPlan = (simT, tosses[tossIndex]); tossIndex += 1
        input.events.append(.tossStart)
    }
    if let tp = tossPlan {
        if simT - tp.start < 0.6 { input.inFreefall = true }
        else { input.inFreefall = false; input.events.append(.tossCatch(tp.rot, airTime: 0.6)); tossPlan = nil }
    }
    sim.step(realDt: 1.0 / 60, input: input)
    if sim.state != lastState {
        print(String(format: "t=%.1f z=%.1f x=%.1f v=%.1f  %@ -> %@", simT, sim.position.z, sim.position.x, sim.speed, "\(lastState)", "\(sim.state)"))
        lastState = sim.state
        if sim.state == .bailed { ollieDone.removeAll() }
    }
    for p in sim.popups where p.id > lastPopupID {
        lastPopupID = p.id
        print("   POPUP:", p.title, p.subtitle)
    }
    if sim.state == .finished && frame % 60 == 0 { break }
}
print("score", sim.score, "landed", sim.tricksLanded, "best", sim.bestTrick ?? ("-", 0))
