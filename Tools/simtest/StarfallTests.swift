import Foundation

// Starfall Basin (the shipping park): layout checks and route bots.
// Uses the helpers in main.swift (check, frame, hold, tilt, evName).
//
//   STARFALL_ROUTES=jib,pipe   only ride these routes
//   STARFALL_VERBOSE=1          log every bail / launch / grind

/// One bot run down a route.
struct RouteRun {
    var finished = false
    var bails = 0
    var bailLog: [String] = []
    var hits = Set<String>()          // base feature ids touched (entered / launched / locked)
    var launches: [String] = []
    var grinds: [String] = []
    var events: [String] = []
    var time = 0.0
    var maxCombo = 1
    var score = 0
    var topSpeed = 0.0
}

func baseID(_ id: String) -> String { id.split(separator: ".").first.map(String.init) ?? id }

/// The features a route bot aims for, uphill first.
func starfallPlan(_ c: Course, route: String) -> [FeatureLine] {
    var out: [FeatureLine] = []
    for f in c.features(onRoute: route) where !out.contains(where: { $0.id == f.id && $0.source == f.source }) { out.append(f) }
    return out.sorted { $0.zStart > $1.zStart }
}

/// Rides `plan` down `course` following `route`'s guide between features:
/// aims at each feature's approach line, controls speed toward its entry speed
/// (braking ahead of time on steeps), pops onto rails, balances grinds, pops off
/// the end, rides boxes on, tosses tricks in every slow-mo window and steers
/// around features that aren't in the plan.
func routeBot(_ course: Course, route: String?, plan: [FeatureLine], verbose: Bool = false, tossAll: Bool = true,
              maxSeconds: Double = 420) -> RouteRun {
    let sim = GameSim(course: course)
    var input = SimInput()
    input.gravity = hold
    var res = RouteRun()
    var simT = 0.0
    var tossPlan: (start: Double, rot: TossRotation)?
    var tossIdx = 0
    let tosses = [TossRotation(x: 0, y: 0, z: 362), TossRotation(x: 358, y: 0, z: 0), TossRotation(x: 0, y: 0, z: -540),
                  TossRotation(x: 0, y: 0, z: 718), TossRotation(x: 0, y: 0, z: -365)]
    var lifted = Set<String>()
    var popped = Set<String>()
    var lastState = sim.state
    var lastPopup = 0
    var roll = 0.0
    var planIdx = 0
    let planIDs = Set(plan.map(\.id))
    let guide = route.flatMap { course.guide(route: $0) }
    let others = course.featureLines.filter { !planIDs.contains($0.id) }
    func key(_ f: FeatureLine) -> String { "\(f.source)\(f.index)" }
    let traceWindow: (Double, Double)? = ProcessInfo.processInfo.environment["STARFALL_TRACE_Z"].flatMap { v in
        let p = v.split(separator: ",").compactMap { Double($0) }
        return p.count == 2 ? (p[0], p[1]) : nil
    }
    for _ in 0..<Int(60 * maxSeconds) {
        simT += frame
        input.events = []
        input.tossLive = nil
        let z = sim.position.z, x = sim.position.x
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
        var targetX = guide?.x(atZ: z - 20) ?? x
        if let f = next, z - f.zStart < 75 {
            targetX = f.x
            if f.kind == .terrain, z < f.zStart, let g = guide, f.terrain == .halfpipe || f.terrain == .gully {
                // Long channels: ride the route's line down them.
                targetX = g.x(atZ: z - 10)
            }
        }
        // Steer around features that aren't in the plan and come before the next one.
        if !sim.isGrinding && sim.state == .riding {
            for fl in others {
                if let f = next, fl.zStart <= f.zStart - 1 { continue }
                guard z > fl.minZ - 2, z < fl.maxZ + 30 else { continue }
                let lo = fl.minX - 2.5, hi = fl.maxX + 2.5
                if targetX > lo && targetX < hi { targetX = (x - lo < hi - x) ? lo : hi }
            }
        }
        let desired = clamp((targetX - x) * 0.22, -0.8, 0.8)
        if sim.isGrinding {
            roll -= sim.balance * 0.25
        } else {
            roll = GameSim.tiltForSteer(clamp(desired / GameSim.maxCarve, -1, 1))
        }
        // Speed: brake ahead of time for anything slower ahead, tuck up to the next entry speed.
        var pitch = 0.0
        if sim.state == .riding {
            var allowed = 40.0
            for f in plan[planIdx...].prefix(6) {
                let d = max(0, z - f.zStart)
                guard d < 260 else { break }
                allowed = min(allowed, sqrt(f.entrySpeed * f.entrySpeed + 2 * 2.2 * d) + 0.6)
            }
            if sim.speed > allowed { pitch = -12 }
            else if let f = next, z - f.zStart < 140, sim.speed < f.entrySpeed - 1.0 { pitch = 22 }
        }
        input.gravity = sim.state == .countdown ? hold : tilt(roll, pitch: pitch)

        if let f = next, f.kind == .rail, course.rails[f.index].style != .poleJam, sim.state == .riding, !lifted.contains(key(f)),
           abs(x - f.x) < 0.8, z - f.zStart > 0, z - f.zStart < sim.speed * 0.32 {
            lifted.insert(key(f))
            input.events.append(.lift)
            input.liftStrength = 1
            input.yawSinceLift = 0
        }
        if sim.isGrinding, let f = next, f.kind == .rail || f.kind == .box, !popped.contains(key(f)), z < f.zEnd + 3 {
            popped.insert(key(f))
            input.events.append(.lift)
            input.liftStrength = 0.6
        }
        if sim.state == .riding { input.yawSinceLift = 0 }

        if case .window = sim.trickPhase, tossPlan == nil, tossAll {
            tossPlan = (simT, tosses[tossIdx % tosses.count])
            tossIdx += 1
            input.events.append(.tossStart)
        }
        if let tp = tossPlan {
            if simT - tp.start < 0.6 {
                input.inFreefall = true
                let k = (simT - tp.start) / 0.6
                input.tossLive = TossRotation(x: tp.rot.x * k, y: tp.rot.y * k, z: tp.rot.z * k)
            } else {
                input.inFreefall = false
                input.events.append(.tossCatch(tp.rot, airTime: 0.6))
                tossPlan = nil
            }
        }
        if let w = traceWindow, z < w.0, z > w.1, Int(simT * 60) % 10 == 0 {
            print(String(format: "     . z=%.1f x=%.1f tx=%.1f v=%.1f %@ next=%@ steer=%.2f pitch=%.0f", z, x, targetX, sim.speed,
                         "\(sim.state)", next?.id ?? "-", desired, pitch))
        }
        let evs = sim.step(realDt: frame, input: input)
        res.topSpeed = max(res.topSpeed, sim.speed)
        for e in evs {
            res.events.append(evName(e))
            switch e {
            case .featureEntered(let id, _): res.hits.insert(baseID(id))
            case .kickerLaunch:
                res.launches.append(sim.lastFeature?.name ?? "?")
                if let f = sim.lastFeature { res.hits.insert(baseID(f.id)) }
            case .railLock:
                res.grinds.append(sim.lastFeature?.name ?? "?")
                if let f = sim.lastFeature { res.hits.insert(baseID(f.id)) }
            case .comboUp(let n): res.maxCombo = max(res.maxCombo, n)
            default: break
            }
        }
        for p in sim.popups where p.id > lastPopup {
            lastPopup = p.id
            if p.style == .bail {
                res.bailLog.append(String(format: "%@ at z %.0f x %.1f v %.1f (%@)", p.subtitle, sim.position.z, sim.position.x,
                                          sim.speed, sim.lastFeature?.id ?? "-"))
            }
            if verbose { print(String(format: "     z=%.0f x=%.1f v=%.1f %@ %@", sim.position.z, sim.position.x, sim.speed, p.title, p.subtitle)) }
        }
        if sim.state != lastState {
            if sim.state == .bailed { res.bails += 1 }
            lastState = sim.state
        }
        if sim.state == .finished { res.finished = true; break }
    }
    res.score = sim.score
    res.time = simT
    return res
}

func runStarfallTests() {
    let env = ProcessInfo.processInfo.environment
    let verbose = env["STARFALL_VERBOSE"] != nil || CommandLine.arguments.contains("-v")
    let only = env["STARFALL_ROUTES"].map { Set($0.split(separator: ",").map(String.init)) }
    let spec = ParkSpec.starfallBasin
    let c = Course.standard

    print("--- Starfall Basin: layout")
    let issues = spec.validate()
    check(issues.isEmpty, "Starfall Basin validates (\(issues.count) issues) \(issues.prefix(4))")
    check(c.name == "Starfall Basin" && c.halfWidth >= 80 && c.finishZ <= -2400,
          "Course.standard is '\(c.name)': \(Int(-c.finishZ)) m long, \(Int(c.halfWidth * 2)) m wide")
    let baseIDs = Set(c.featureLines.map { baseID($0.id) })
    var byKind: [String: Int] = [:]
    for f in spec.features {
        let k: String
        switch f.shape {
        case .rail(let p): k = "rail/" + p.style.rawValue
        case .table, .tableCustom: k = "table"
        case .gap: k = "gap"
        case .stepUp, .stepDown: k = "step"
        case .kicker: k = "kicker"
        case .hip: k = "hip"
        case .halfpipe: k = "halfpipe"
        case .quarterpipe: k = "quarterpipe"
        case .bank: k = "bank"
        case .sideHit: k = "sideHit"
        case .berm, .legacyBerm: k = "berm"
        case .wallride: k = "wallride"
        case .spine: k = "spine"
        case .bowl: k = "bowl"
        case .ball: k = "ball"
        case .cliff: k = "cliff"
        case .pillows: k = "pillows"
        case .gully: k = "gully"
        case .rollers: k = "rollers"
        case .moguls: k = "moguls"
        }
        byKind[k, default: 0] += 1
    }
    print("  by type:", byKind.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
    check(baseIDs.count >= 200, "Starfall Basin has \(baseIDs.count) features (>= 200)")
    let kinds = Set(c.shapes.map(\.kind))
    check(kinds.isSuperset(of: [.halfpipe, .quarterpipe, .bowl, .ball, .spine, .cliff, .pillows, .gully, .moguls, .berm,
                                .wallride, .bank, .sideHit]),
          "every terrain set piece is in the park (\(kinds.map(\.rawValue).sorted()))")
    check(Set(c.rails.map(\.style)).count == RailStyle.allCases.count, "every rail style is in the park")
    check(c.shapes.filter { $0.kind == .halfpipe }.count >= 2 && c.shapes.filter { $0.kind == .ball }.count >= 12,
          "superpipe + mini pipe, and a ball pit of \(c.shapes.filter { $0.kind == .ball }.count) balls")
    let named = c.routes.filter { !$0.name.isEmpty && !$0.features.isEmpty }
    check(named.count >= 8, "\(named.count) named routes: \(named.map(\.name).joined(separator: ", "))")
    var perRoute: [String] = []
    for r in c.routes { perRoute.append("\(r.id) \(Set(r.features).count)") }
    print("  by route:", perRoute.joined(separator: ", "))
    let orphan = spec.features.filter { $0.routes.isEmpty && $0.id != "c-chasm" }.map(\.id)
    check(orphan.isEmpty, "every feature is on a route \(orphan.prefix(5))")
    // Props.
    var propKinds: [PropKind: Int] = [:]
    for p in c.props { propKinds[p.kind, default: 0] += 1 }
    print("  props:", c.props.count, propKinds.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue) \($0.value)" }.joined(separator: ", "))
    check(c.props.count >= 400 && propKinds.count >= 15, "decorated: \(c.props.count) props of \(propKinds.count) kinds")
    let banners = Set(c.props.filter { $0.kind == .bannerArch }.compactMap(\.text))
    check(c.routes.allSatisfy { r in banners.contains(r.name.uppercased()) }, "a banner arch for every route")
    // Props never stand on a riding line or inside a feature.
    var blocked: [String] = []
    for p in c.props where abs(p.x) < c.halfWidth - 1 && p.kind != .bannerArch && p.kind != .flag && p.kind != .sign
        && p.kind != .cone && p.kind != .fence && p.kind != .lantern {
        for g in c.guides where abs(g.x(atZ: p.z) - p.x) < 4 { blocked.append("\(p.kind.rawValue)@\(Int(p.x)),\(Int(p.z)) on \(g.routeID)") }
        if c.featureLines.contains(where: { $0.kind != .terrain && $0.contains(x: p.x, z: p.z, margin: 1) })
            || abs(c.terrainRelHeight(x: p.x, z: p.z)) > 0.05 {
            blocked.append("\(p.kind.rawValue)@\(Int(p.x)),\(Int(p.z)) in a feature")
        }
    }
    check(blocked.isEmpty, "solid props stay off the lines and out of features (\(blocked.count)) \(blocked.prefix(4))")
    // Pitch profile: varied, and nothing straddles a pitch change.
    let pitches = stride(from: 0.0, through: c.finishZ, by: -10).map { c.pitchDegrees(atZ: $0) }
    check((pitches.min() ?? 0) <= 8 && (pitches.max() ?? 0) >= 20,
          String(format: "pitch varies %.0f° ... %.0f° down the run", pitches.min() ?? 0, pitches.max() ?? 0))
    var straddle: [String] = []
    for fl in c.featureLines {
        let lo = c.pitchDegrees(atZ: fl.maxZ), hi = c.pitchDegrees(atZ: fl.minZ)
        let mid = c.pitchDegrees(atZ: (fl.maxZ + fl.minZ) / 2)
        if abs(lo - hi) > 0.2 || abs(lo - mid) > 0.2 { straddle.append(fl.id) }
    }
    check(straddle.isEmpty, "no feature straddles a pitch change \(straddle.prefix(6))")
    // Respawn before every feature lands on clear snow uphill of it.
    var badRespawn: [String] = []
    for fl in c.featureLines {
        let p = c.respawnPoint(bailX: fl.x, z: fl.zEnd - 2, last: fl)
        if !c.isClearSpot(x: p.x, z: p.z) && p.z < c.startZ { badRespawn.append(fl.id) }
        if p.z < fl.zEnd - 1 { badRespawn.append(fl.id + "<") }
    }
    check(badRespawn.isEmpty, "respawn before every feature lands on clear snow uphill of it \(badRespawn.prefix(6))")

    print("--- Starfall Basin: route bots")
    var routeHits: [String: Set<String>] = [:]
    for r in c.routes where only == nil || only!.contains(r.id) {
        let plan = starfallPlan(c, route: r.id)
        let run = routeBot(c, route: r.id, plan: plan, verbose: verbose)
        let want = Set(r.features)
        let hit = want.intersection(run.hits)
        routeHits[r.id] = run.hits
        let missed = want.subtracting(run.hits).sorted()
        let cov = Double(hit.count) / Double(max(1, want.count))
        print(String(format: "  %@ (%@): %.0fs, %d launches, %d grinds, score %d, max combo x%d, top %.1f m/s",
                     r.name, r.id, run.time, run.launches.count, run.grinds.count, run.score, run.maxCombo, run.topSpeed))
        if !missed.isEmpty { print("     missed:", missed.joined(separator: " ")) }
        for b in run.bailLog { print("     bail:", b) }
        check(run.finished && run.bails == 0, "\(r.name): rode start -> finish clean (bails \(run.bails))")
        check(cov >= 0.9, String(format: "%@: hit %d/%d features (%.0f%%)", r.name, hit.count, want.count, cov * 100))
    }

    if only == nil {
        print("--- Starfall Basin: line hopper")
        // Jump line -> jib line -> superpipe -> steeps cliffs -> transition yard -> ball pit -> slalom -> finale.
        let pickIDs = ["a-p1", "a-p2", "a-j9", "a-j10", "b-pipe", "c-m1", "c-m2", "d-pipe1", "d-pipe2", "d-pipe3",
                       "d2-p1", "d-bp7", "d-bp8", "e-b8", "e-b9", "e-b10", "e-j11", "e-j12", "e-j13", "e-j14",
                       "f-p1", "f-p2", "g-xxl"]
        let plan = c.featureLines.filter { pickIDs.contains(baseID($0.id)) }.sorted { $0.zStart > $1.zStart }
        let run = routeBot(c, route: nil, plan: plan, verbose: verbose)
        let routesCrossed = Set(pickIDs.compactMap { id in spec.features.first { $0.id == id }?.routes.first })
        let missed = Set(pickIDs).subtracting(run.hits).sorted()
        for b in run.bailLog { print("     bail:", b) }
        print("  hopper: \(run.launches.count) launches, \(run.grinds.count) grinds, routes \(routesCrossed.sorted()), missed \(missed)")
        check(run.finished && run.bails == 0 && missed.isEmpty && routesCrossed.count >= 4,
              "line hopper crossed \(routesCrossed.count) routes and hit all \(pickIDs.count) picks clean (bails \(run.bails))")

        print("--- Starfall Basin: fuzz")
        var rng = SeededRandom(seed: 77)
        var ok = true
        var finished = 0
        for i in 0..<4 {
            let sim = GameSim(course: c)
            sim.debugPlace(x: rng.range(-60, 60), z: -2, speed: 13)
            var inp = SimInput()
            var steerT = 0.0, steerV = 0.0
            for _ in 0..<(60 * 260) {
                steerT -= frame
                if steerT <= 0 { steerT = rng.range(0.3, 2.0); steerV = rng.range(-1, 1) }
                inp.events = rng.unit() < 0.01 ? [.lift] : []
                inp.liftStrength = rng.unit()
                inp.gravity = tilt(GameSim.tiltForSteer(steerV), pitch: rng.unit() < 0.6 ? 10 : rng.range(-15, 22))
                sim.step(realDt: frame, input: inp)
                let p = sim.position
                if !(p.x.isFinite && p.y.isFinite && p.z.isFinite && sim.speed.isFinite) || abs(p.x) > c.halfWidth + 1
                    || p.y < c.groundHeight(x: p.x, z: p.z) - 0.5 {
                    ok = false
                    print("   fuzz run \(i) broke at", p, sim.state)
                    break
                }
                if sim.state == .finished { finished += 1; break }
            }
        }
        check(ok && finished == 4, "Starfall fuzz: 4 random runs finite, in bounds, above the snow, all finished (\(finished))")

        print("--- Starfall Basin: superpipe vert air")
        superpipeTest(c)
        railTransferTest()
    }
}

/// Carves wall to wall down the superpipe: airs out of every wall, the vert-air
/// cap keeps them readable (a few metres above the coping), no bails.
func superpipeTest(_ c: Course) {
    guard let pipe = c.shapes.first(where: { $0.id == "b-pipe" }), case .halfpipe(let g) = pipe.geometry else {
        check(false, "superpipe exists"); return
    }
    let sim = GameSim(course: c)
    let start = pipe.point(s: 30, t: 0)
    sim.debugPlace(x: start.x, z: start.z, speed: 16)
    var input = SimInput()
    var side: Double = 1
    var wasAir = false
    var airs = 0, bigAirs = 0
    var takeoffY = 0.0
    var heights: [Double] = []
    var peak = -1e9
    var names: [String] = []
    for _ in 0..<(60 * 20) {
        input.events = []
        if sim.state == .riding {
            let steer = sim.onTransition > 0.3 ? 0.0 : side
            input.gravity = tilt(GameSim.tiltForSteer(steer))
        }
        names += sim.step(realDt: frame, input: input).map(evName)
        if sim.state == .air && !wasAir {
            airs += 1
            if sim.isBigAir { bigAirs += 1 }
            takeoffY = sim.position.y
            peak = sim.position.y
        }
        if sim.state == .air { peak = max(peak, sim.position.y) }
        if sim.state == .riding && wasAir {
            // Height above the coping (takeoff point) of an air off the wall.
            if peak - takeoffY > 0.3 { heights.append(peak - takeoffY) }
            side = -side
        }
        wasAir = sim.state == .air
        if sim.state == .bailed || sim.position.z < pipe.minZ + g.exit { break }
    }
    let top = heights.max() ?? 0
    print(String(format: "  superpipe: %d airs (%d big), heights above the coping %@", airs, bigAirs,
                 heights.map { String(format: "%.1f", $0) }.joined(separator: " ")))
    check(!names.contains("bail") && airs >= 3 && bigAirs >= 2, "superpipe: \(airs) wall airs, \(bigAirs) open the toss window, no bail")
    check(top <= GameSim.vertAirMax + 0.3 && top >= 1.5,
          String(format: "superpipe: vert airs capped to a readable height (highest %.1f m above the coping, cap %.1f)", top, GameSim.vertAirMax))
}

/// Rail-to-rail: pop off one rail (or slide off its end) and catch the next one,
/// in line or a couple of metres across; the slides chain into one combo.
func railTransferTest() {
    func run(gap: Double, lateral: Double, pop: Bool) -> [String] {
        let spec = ParkSpec(name: "transfer", halfWidth: 20, startZ: 0, finishZ: -300, features: [
            FeatureSpec(id: "a", name: "A", x: 0, z: -60, shape: .rail(RailParams(shape: .straight(length: 14), height: 0.6))),
            FeatureSpec(id: "b", name: "B", x: lateral, z: -74 - gap, shape: .rail(RailParams(shape: .straight(length: 14), height: 0.6))),
        ])
        let c = Course(spec: spec)
        let sim = GameSim(course: c)
        sim.debugPlace(x: 0, z: -40, speed: 14)
        var input = SimInput()
        input.gravity = hold
        var names: [String] = []
        var lifted = false, popped = false
        var roll = 0.0
        for _ in 0..<600 {
            input.events = []
            let z = sim.position.z
            if !lifted && z < -60 + 14 * 0.32 && z > -60 { lifted = true; input.events.append(.lift); input.liftStrength = 1 }
            if pop && sim.isGrinding && !popped && z < -71 { popped = true; input.events.append(.lift); input.liftStrength = 0.6 }
            if sim.isGrinding { roll -= sim.balance * 0.25; input.gravity = tilt(roll) } else {
                let d = clamp((lateral - sim.position.x) * 0.3, -0.6, 0.6)
                input.gravity = tilt(GameSim.tiltForSteer(clamp(d / GameSim.maxCarve, -1, 1)))
            }
            names += sim.step(realDt: frame, input: input).map(evName)
            if sim.position.z < -130 { break }
        }
        return names
    }
    for (gap, lat, pop) in [(2.0, 0.0, false), (6.0, 0.0, true), (3.0, 2.5, true)] {
        let n = run(gap: gap, lateral: lat, pop: pop)
        let locks = n.filter { $0 == "railLock" }.count
        check(locks == 2 && n.contains("namedCombo") && !n.contains("bail"),
              "rail-to-rail transfer (gap \(gap) m, \(lat) m across, \(pop ? "popped" : "slid off")): caught the second rail, combo chained")
    }
}
