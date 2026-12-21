import Foundation

// All park coordinates are in the "slope frame": the run is a plane (y = 0) and
// downhill is -z. The renderer tilts the whole park by `slopeAngle`. Terrain
// shapes (tables, landings, rollers, berms) sit on top of that plane (or are dug
// into it), kickers and rails sit on top of the terrain.

/// Which riding line a feature belongs to.
enum ParkLine: Equatable, CaseIterable {
    case jump, jib, freeride, finale

    var title: String {
        switch self {
        case .jump: return "JUMP LINE"
        case .jib: return "JIB LINE"
        case .freeride: return "FREERIDE"
        case .finale: return "FINALE"
        }
    }
}

// MARK: - Kickers

/// A ramp. `yaw` rotates the ramp's riding direction (0 = straight downhill,
/// + = launches toward +x), which makes hips / side hits. `baseY` is the height
/// of the ground it's built on (e.g. a step-down kicker on top of a deck).
struct Kicker {
    var x: Double
    var zStart: Double      // uphill end (where the ramp begins), centre of the ramp foot
    var length: Double
    var width: Double
    var height: Double      // lip height above its base
    var yaw: Double = 0
    var baseY: Double = 0
    var name: String = "Kicker"
    var line: ParkLine? = nil
    /// Design speed at the lip (m/s). Used to respawn you with enough pace to clear it.
    var entrySpeed: Double = 0
    /// True when the ramp is part of a terrain shape (the terrain mesh draws it).
    var sculpted = false

    var rampSlope: Double { height / length }
    var lipHeight: Double { baseY + height }
    var isHip: Bool { abs(yaw) > 0.05 }
    /// Centre of the lip.
    var lipX: Double { x + sin(yaw) * length }
    var zLip: Double { zStart - cos(yaw) * length }

    /// Ramp-local coordinates: s along the ramp (0 at the foot, `length` at the lip),
    /// t across it (+ = right of the riding direction).
    func local(x px: Double, z pz: Double) -> (s: Double, t: Double) {
        let dx = px - x, dz = pz - zStart
        return (dx * sin(yaw) - dz * cos(yaw), dx * cos(yaw) + dz * sin(yaw))
    }

    func height(atX px: Double, z pz: Double) -> Double? {
        let l = local(x: px, z: pz)
        guard abs(l.t) <= width / 2, l.s >= 0, l.s <= length else { return nil }
        return baseY + height * l.s / length
    }

    func isPastLip(x px: Double, z pz: Double) -> Bool { local(x: px, z: pz).s > length }
}

// MARK: - Rails and boxes

/// A point on a rail's height profile (z descending along the rail).
struct RailKnot: Equatable {
    var z: Double
    var h: Double
}

/// Rails / boxes run straight down the hill at a fixed x. Their top can follow a
/// piecewise profile: flat, down, kinked (flat -> down), down-flat-down...
struct Rail {
    var x: Double
    var zStart: Double      // uphill end
    var zEnd: Double        // downhill end (zEnd < zStart)
    var width: Double       // 0.08 for a rail, ~0.7 for a box
    var isBox: Bool
    var knots: [RailKnot]
    var name: String
    var line: ParkLine?
    var entrySpeed: Double

    /// Flat rail / box.
    init(x: Double, zStart: Double, zEnd: Double, height: Double, width: Double, isBox: Bool,
         name: String? = nil, line: ParkLine? = nil, entrySpeed: Double = 0) {
        self.init(x: x, knots: [RailKnot(z: zStart, h: height), RailKnot(z: zEnd, h: height)],
                  width: width, isBox: isBox, name: name, line: line, entrySpeed: entrySpeed)
    }

    /// Profiled rail / box; knots from the uphill end down.
    init(x: Double, knots: [RailKnot], width: Double, isBox: Bool, name: String? = nil,
         line: ParkLine? = nil, entrySpeed: Double = 0) {
        let k = knots.sorted { $0.z > $1.z }
        self.x = x
        self.knots = k
        self.zStart = k.first?.z ?? 0
        self.zEnd = k.last?.z ?? 0
        self.width = width
        self.isBox = isBox
        self.line = line
        self.entrySpeed = entrySpeed
        self.name = name ?? (isBox ? "Box" : "Rail")
    }

    var length: Double { zStart - zEnd }
    var startHeight: Double { knots.first?.h ?? 0 }
    var endHeight: Double { knots.last?.h ?? 0 }
    var maxHeight: Double { knots.map(\.h).max() ?? 0 }
    var isFlat: Bool { knots.allSatisfy { abs($0.h - startHeight) < 1e-6 } }
    /// Legacy accessor: height at the uphill end.
    var height: Double { startHeight }

    /// Top height at z (clamped to the ends).
    func height(atZ z: Double) -> Double {
        guard let first = knots.first, let last = knots.last else { return 0 }
        if z >= first.z { return first.h }
        if z <= last.z { return last.h }
        for i in 0..<(knots.count - 1) {
            let a = knots[i], b = knots[i + 1]
            if z <= a.z && z >= b.z {
                let span = a.z - b.z
                return span > 1e-9 ? lerp(a.h, b.h, (a.z - z) / span) : b.h
            }
        }
        return last.h
    }

    /// Drop per metre travelled downhill at z (+ = the rail goes down).
    func drop(atZ z: Double) -> Double {
        guard knots.count >= 2 else { return 0 }
        let zc = clamp(z, zEnd + 1e-6, zStart - 1e-6)
        for i in 0..<(knots.count - 1) {
            let a = knots[i], b = knots[i + 1]
            if zc <= a.z && zc >= b.z {
                let span = a.z - b.z
                return span > 1e-9 ? (a.h - b.h) / span : 0
            }
        }
        return 0
    }
}

// MARK: - Terrain shapes

struct ProfilePoint: Equatable {
    var s: Double
    var h: Double
}

/// A sculpted terrain shape. The height profile runs along `s` (the shape's
/// forward axis: downhill for yaw 0, toward +x for yaw = pi/2) and is full height
/// within `halfWidth` across, fading linearly to nothing over `skirt`.
struct Mound {
    enum Kind: Equatable { case table, gap, stepUp, rollers, berm }

    var kind: Kind
    var name: String
    var line: ParkLine?
    var x: Double
    var z: Double
    var yaw: Double
    var halfWidth: Double
    var skirt: Double
    var profile: [ProfilePoint]
    /// Rollers: count of sine waves (profile ignored when > 0).
    var waveCount: Int
    var waveAmplitude: Double
    var waveLength: Double
    /// Landing grading: deck (casing) from deckStartS to the knuckle, sweet spot
    /// from the knuckle to landingEndS. nil = no graded landing.
    var deckStartS: Double?
    var knuckleS: Double?
    var landingEndS: Double?
    /// Design speed for anyone riding into it (respawn).
    var entrySpeed: Double

    private(set) var minX = 0.0, maxX = 0.0, minZ = 0.0, maxZ = 0.0

    init(kind: Kind, name: String, line: ParkLine?, x: Double, z: Double, yaw: Double = 0,
         halfWidth: Double, skirt: Double, profile: [ProfilePoint] = [],
         waves: (count: Int, amplitude: Double, length: Double)? = nil,
         deckStartS: Double? = nil, knuckleS: Double? = nil, landingEndS: Double? = nil,
         entrySpeed: Double = 0) {
        self.kind = kind
        self.name = name
        self.line = line
        self.x = x
        self.z = z
        self.yaw = yaw
        self.halfWidth = halfWidth
        self.skirt = skirt
        self.profile = profile.sorted { $0.s < $1.s }
        self.waveCount = waves?.count ?? 0
        self.waveAmplitude = waves?.amplitude ?? 0
        self.waveLength = waves?.length ?? 0
        self.deckStartS = deckStartS
        self.knuckleS = knuckleS
        self.landingEndS = landingEndS
        self.entrySpeed = entrySpeed
        computeBounds()
    }

    var sRange: (lo: Double, hi: Double) {
        if waveCount > 0 { return (0, Double(waveCount) * waveLength) }
        return (profile.first?.s ?? 0, profile.last?.s ?? 0)
    }

    private mutating func computeBounds() {
        let r = sRange
        let w = halfWidth + skirt
        var xs: [Double] = []
        var zs: [Double] = []
        for s in [r.lo, r.hi] {
            for t in [-w, w] {
                let p = point(s: s, t: t)
                xs.append(p.x)
                zs.append(p.z)
            }
        }
        minX = xs.min() ?? x
        maxX = xs.max() ?? x
        minZ = zs.min() ?? z
        maxZ = zs.max() ?? z
    }

    func local(x px: Double, z pz: Double) -> (s: Double, t: Double) {
        let dx = px - x, dz = pz - z
        return (dx * sin(yaw) - dz * cos(yaw), dx * cos(yaw) + dz * sin(yaw))
    }

    /// World (slope-frame) x/z of a local point.
    func point(s: Double, t: Double) -> (x: Double, z: Double) {
        (x + s * sin(yaw) + t * cos(yaw), z - s * cos(yaw) + t * sin(yaw))
    }

    func profileHeight(_ s: Double) -> Double {
        if waveCount > 0 {
            guard s >= 0, s <= Double(waveCount) * waveLength, waveLength > 0 else { return 0 }
            return waveAmplitude * (1 - cos(2 * .pi * s / waveLength)) / 2
        }
        guard let first = profile.first, let last = profile.last, s >= first.s, s <= last.s else { return 0 }
        for i in 0..<(profile.count - 1) {
            let a = profile[i], b = profile[i + 1]
            if s >= a.s && s <= b.s {
                let span = b.s - a.s
                return span > 1e-9 ? lerp(a.h, b.h, (s - a.s) / span) : b.h
            }
        }
        return last.h
    }

    func lateralFactor(_ t: Double) -> Double {
        let a = abs(t)
        if a <= halfWidth { return 1 }
        guard skirt > 0 else { return 0 }
        return clamp(1 - (a - halfWidth) / skirt, 0, 1)
    }

    func height(x px: Double, z pz: Double) -> Double {
        guard px >= minX, px <= maxX, pz >= minZ, pz <= maxZ else { return 0 }
        let l = local(x: px, z: pz)
        let f = lateralFactor(l.t)
        guard f > 0 else { return 0 }
        return profileHeight(l.s) * f
    }

    /// Profile breakpoints (for building a matching render mesh).
    var breakpoints: [Double] {
        if waveCount > 0 {
            let steps = waveCount * 10
            return (0...steps).map { Double($0) * waveLength / 10 }
        }
        return profile.map(\.s)
    }
}

/// Where you touched down relative to a graded landing.
enum LandingSpot: Equatable {
    case none       // not on a graded landing (open snow)
    case deck       // cased it: came up short onto the table / deck
    case knuckle    // right on the knuckle
    case sweet      // on the landing slope
    case bottom     // overshot past the landing into the flat runout
}

// MARK: - Lines

struct LinePoint: Equatable {
    var x: Double
    var z: Double
}

/// The path a line takes down the hill (used for banners, respawns and bots).
struct LineGuide {
    var line: ParkLine
    var points: [LinePoint]    // z descending

    func x(atZ z: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if z >= first.z { return first.x }
        if z <= last.z { return last.x }
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            if z <= a.z && z >= b.z {
                let span = a.z - b.z
                return span > 1e-9 ? lerp(a.x, b.x, (a.z - z) / span) : b.x
            }
        }
        return last.x
    }
}

/// A feature's riding line (centre x, extent along the run).
struct FeatureLine: Equatable {
    enum Kind: Equatable { case kicker, rail, box, hip, terrain }
    var kind: Kind
    var index: Int          // into course.kickers / course.rails / course.mounds
    var x: Double           // where to be when you ride into it
    var zStart: Double      // uphill end
    var zEnd: Double        // downhill end (lip for kickers)
    var halfWidth: Double
    var line: ParkLine? = nil
    var name: String = ""
    var entrySpeed: Double = 0
}

// MARK: - Course

struct Course {
    var name: String = "Classic"
    var slopeAngle: Double = rad(15)
    var halfWidth: Double = 16
    var startZ: Double = 0
    var finishZ: Double = -380
    var kickers: [Kicker]
    var rails: [Rail]
    var mounds: [Mound] = []
    var guides: [LineGuide] = []

    /// v1 park: one kicker, one rail, one box (kept for tests and as a warm-up).
    static let classic = Course(
        name: "Classic",
        finishZ: -380,
        kickers: [
            Kicker(x: 0, zStart: -90, length: 7, width: 7, height: 2.0),
        ],
        rails: [
            Rail(x: -5, zStart: -185, zEnd: -207, height: 0.6, width: 0.08, isBox: false),
            Rail(x: 5, zStart: -275, zEnd: -295, height: 0.45, width: 0.7, isBox: true),
        ]
    )

    /// The game's park.
    static let standard = Course.auroraPark()

    // MARK: Heights

    /// Height of the sculpted terrain (no kickers).
    func terrainHeight(x: Double, z: Double) -> Double {
        var h = 0.0
        for m in mounds {
            h += m.height(x: x, z: z)
        }
        return h
    }

    /// Height of the riding surface: terrain plus kicker ramps.
    func groundHeight(x: Double, z: Double) -> Double {
        var h = terrainHeight(x: x, z: z)
        for k in kickers {
            if let kh = k.height(atX: x, z: z) { h = max(h, kh) }
        }
        return h
    }

    /// d(height)/dx and d(height)/dz of the terrain (central differences).
    func terrainGradient(x: Double, z: Double, eps: Double = 0.12) -> (hx: Double, hz: Double) {
        let hx = (terrainHeight(x: x + eps, z: z) - terrainHeight(x: x - eps, z: z)) / (2 * eps)
        let hz = (terrainHeight(x: x, z: z + eps) - terrainHeight(x: x, z: z - eps)) / (2 * eps)
        return (hx, hz)
    }

    /// Unit normal of the riding surface at (x, z).
    func surfaceNormal(x: Double, z: Double, eps: Double = 0.12) -> Vec3 {
        let hx = (groundHeight(x: x + eps, z: z) - groundHeight(x: x - eps, z: z)) / (2 * eps)
        let hz = (groundHeight(x: x, z: z + eps) - groundHeight(x: x, z: z - eps)) / (2 * eps)
        return Vec3(-hx, 1, -hz).normalized
    }

    func kicker(atX x: Double, z: Double) -> Kicker? {
        kickers.first { $0.height(atX: x, z: z) != nil }
    }

    func kickerIndex(atX x: Double, z: Double) -> Int? {
        kickers.firstIndex { $0.height(atX: x, z: z) != nil }
    }

    /// Visual height of the snow banks outside the run (physics never goes there).
    func bankHeight(x: Double) -> Double {
        let over = abs(x) - halfWidth
        guard over > 0 else { return 0 }
        return pow(over, 1.4) * 0.45
    }

    /// Grades a touchdown point against the graded landings.
    func landingSpot(x: Double, z: Double) -> (spot: LandingSpot, mound: Int?) {
        for (i, m) in mounds.enumerated() {
            guard let knuckle = m.knuckleS, let end = m.landingEndS else { continue }
            guard x >= m.minX, x <= m.maxX, z >= m.minZ - 30, z <= m.maxZ else { continue }
            let l = m.local(x: x, z: z)
            guard abs(l.t) <= m.halfWidth + m.skirt * 0.5 else { continue }
            let deckStart = m.deckStartS ?? knuckle
            if l.s >= deckStart && l.s < knuckle - 1.2 { return (.deck, i) }
            if l.s >= knuckle - 1.2 && l.s <= knuckle + 1.0 { return (.knuckle, i) }
            if l.s > knuckle + 1.0 && l.s <= end { return (.sweet, i) }
            if l.s > end && l.s <= end + 30 { return (.bottom, i) }
        }
        return (.none, nil)
    }

    // MARK: Features

    /// Everything worth lining up for (and respawning before).
    var featureLines: [FeatureLine] {
        var out: [FeatureLine] = []
        for (i, k) in kickers.enumerated() {
            out.append(FeatureLine(kind: k.isHip ? .hip : .kicker, index: i, x: k.x, zStart: k.zStart, zEnd: k.zLip,
                                   halfWidth: k.width / 2, line: k.line, name: k.name, entrySpeed: k.entrySpeed))
        }
        for (i, r) in rails.enumerated() {
            out.append(FeatureLine(kind: r.isBox ? .box : .rail, index: i, x: r.x, zStart: r.zStart, zEnd: r.zEnd,
                                   halfWidth: max(r.width / 2, 0.04), line: r.line, name: r.name,
                                   entrySpeed: r.entrySpeed))
        }
        for (i, m) in mounds.enumerated() where m.kind == .rollers || m.kind == .berm {
            let x = m.kind == .berm ? (guides.first { $0.line == m.line }?.x(atZ: m.maxZ) ?? m.x) : m.x
            out.append(FeatureLine(kind: .terrain, index: i, x: x, zStart: m.maxZ, zEnd: m.minZ,
                                   halfWidth: m.halfWidth, line: m.line, name: m.name, entrySpeed: m.entrySpeed))
        }
        return out
    }

    /// Nearest feature whose start is between `minAhead` and `maxAhead` metres
    /// downhill of `z`.
    func nextFeature(fromZ z: Double, minAhead: Double = 0, maxAhead: Double) -> FeatureLine? {
        featureLines
            .filter { $0.kind != .terrain && z - $0.zStart >= minAhead && z - $0.zStart <= maxAhead }
            .min { z - $0.zStart < z - $1.zStart }
    }

    /// The feature the steering assist should line you up with: the nearest one
    /// ahead that you're already roughly lined up with (lines run side by side, so
    /// the nearest-in-z feature is often on another line).
    func assistFeature(x: Double, z: Double, minAhead: Double, maxAhead: Double,
                       capture: (FeatureLine) -> Double) -> FeatureLine? {
        featureLines
            .filter { f in
                f.kind != .terrain && z - f.zStart >= minAhead && z - f.zStart <= maxAhead
                    && abs(x - f.x) < capture(f)
            }
            .min { z - $0.zStart < z - $1.zStart }
    }

    /// Uphill z of every feature, used for respawning before the thing you stacked on.
    var featureStarts: [Double] {
        featureLines.map(\.zStart).sorted(by: >)
    }

    /// Run-in distance left uphill of a feature when you respawn before it.
    static let respawnRunIn = 24.0

    /// Where to put you after a bail at (x, z). `last` is the feature you were on
    /// (launched off / grinding / riding) when it went wrong, if any.
    func respawnPoint(bailX x: Double, z: Double, last: FeatureLine?) -> (x: Double, z: Double, speed: Double) {
        var target: FeatureLine?
        // The feature you were on, as long as the bail happened on it or in its
        // landing / runout (not 300 m later in open snow).
        if let f = last, z <= f.zStart + 2, z >= f.zEnd - 90 {
            target = f
            // ...unless you'd already moved on to a later feature right where you
            // went down (rode into the next rail without popping, etc.).
            let later = featureLines.filter { g in
                g.zStart < f.zStart - 1 && g.zStart >= z - 2 && z >= g.zEnd - 3 && abs(g.x - x) < g.halfWidth + 2
            }
            if let g = later.min(by: { $0.zStart < $1.zStart }) { target = g }
        } else {
            target = featureLines
                .filter { $0.zStart >= z - 2 && $0.zStart - z < 120 }
                .min { a, b in
                    (a.zStart - z) + 2 * abs(x - a.x) < (b.zStart - z) + 2 * abs(x - b.x)
                }
        }
        guard let f = target else {
            let rz = min(startZ, z + 30)
            let gx = guides.min { abs($0.x(atZ: rz) - x) < abs($1.x(atZ: rz) - x) }?.x(atZ: rz) ?? 0
            return (clamp(gx, -halfWidth + 2, halfWidth - 2), rz, 13)
        }
        let rz = min(startZ, f.zStart + Course.respawnRunIn)
        return (f.x, rz, max(13, f.entrySpeed - 0.5))
    }

    func guide(_ line: ParkLine) -> LineGuide? { guides.first { $0.line == line } }

    /// Features belonging to a line, uphill first.
    func features(on line: ParkLine) -> [FeatureLine] {
        featureLines.filter { $0.line == line }.sorted { $0.zStart > $1.zStart }
    }
}

// MARK: - Park builder

/// Helpers that build matched kicker + terrain pairs so the physics ramp and the
/// sculpted snow always agree. Distances are along the riding direction.
///
/// Landing sizing (measured with the sim's own air physics): at the 24-28.5 m/s
/// these lines are ridden at, straight airs (no pop up to a half pop) touch down
/// 30-60 m past the lip, so tables get long decks and long, mellow landings
/// (~7°, 0.13 rise/run) that end a little below the run and run back out at 1:20.
struct ParkBuilder {
    var kickers: [Kicker] = []
    var rails: [Rail] = []
    var mounds: [Mound] = []

    static let landingSlope = 0.13
    static let runoutSlope = 0.05

    /// Side slope of a shape: dug-in landings get wider, gentler sides so riding
    /// across one never means climbing a wall.
    static func skirt(forDig dig: Double) -> Double { 3 + max(0, dig) * 1.6 }

    /// Appends the landing slope from (knuckle, knuckleH) dropping `drop`, plus the
    /// runout back to the run. Returns the s of the landing's bottom.
    private static func addLanding(_ p: inout [ProfilePoint], knuckle: Double, knuckleH: Double,
                                   drop: Double) -> Double {
        let bottomH = knuckleH - drop
        let bottom = knuckle + drop / landingSlope
        p.append(ProfilePoint(s: bottom, h: bottomH))
        if bottomH < 0 {
            p.append(ProfilePoint(s: bottom + max(8, -bottomH / runoutSlope), h: 0))
        } else if bottomH > 0 {
            p.append(ProfilePoint(s: bottom + max(3, bottomH / 0.2), h: 0))
        }
        return bottom
    }

    /// Tabletop: sculpted ramp, a long deck a touch below the lip, the knuckle, a
    /// landing and a runout.
    mutating func table(_ name: String, line: ParkLine?, x: Double, zStart: Double, ramp: Double, lip: Double,
                        width: Double, deck: Double, drop: Double, speed: Double) {
        let deckH = lip - 0.35
        let knuckle = ramp + deck
        var profile = [
            ProfilePoint(s: 0, h: 0), ProfilePoint(s: ramp, h: lip), ProfilePoint(s: ramp + 0.05, h: deckH),
            ProfilePoint(s: knuckle, h: deckH),
        ]
        let bottom = ParkBuilder.addLanding(&profile, knuckle: knuckle, knuckleH: deckH, drop: drop)
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp, width: width, height: lip, name: name, line: line,
                              entrySpeed: speed, sculpted: true))
        mounds.append(Mound(kind: .table, name: name, line: line, x: x, z: zStart, halfWidth: width / 2,
                            skirt: ParkBuilder.skirt(forDig: drop - deckH),
                            profile: profile, deckStartS: ramp + 0.05, knuckleS: knuckle, landingEndS: bottom,
                            entrySpeed: speed))
    }

    /// Gap jump: ramp, an open ditch, the landing's steep front face, a short deck
    /// to the knuckle, landing, runout. Coming up short means hitting the face.
    mutating func gap(_ name: String, line: ParkLine?, x: Double, zStart: Double, ramp: Double, lip: Double,
                      width: Double, knuckleDist: Double, knuckleH: Double, drop: Double, speed: Double) {
        let ditch = -1.2
        let knuckle = ramp + knuckleDist
        let faceTop = knuckle - 2.5
        let faceLen = (knuckleH - ditch) / 1.4
        var profile = [
            ProfilePoint(s: 0, h: 0), ProfilePoint(s: ramp, h: lip), ProfilePoint(s: ramp + 0.05, h: ditch * 0.5),
            ProfilePoint(s: ramp + 2.5, h: ditch), ProfilePoint(s: faceTop - faceLen, h: ditch),
            ProfilePoint(s: faceTop, h: knuckleH), ProfilePoint(s: knuckle, h: knuckleH),
        ]
        let bottom = ParkBuilder.addLanding(&profile, knuckle: knuckle, knuckleH: knuckleH, drop: drop)
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp, width: width, height: lip, name: name, line: line,
                              entrySpeed: speed, sculpted: true))
        mounds.append(Mound(kind: .gap, name: name, line: line, x: x, z: zStart, halfWidth: width / 2,
                            skirt: ParkBuilder.skirt(forDig: drop - knuckleH),
                            profile: profile, deckStartS: faceTop, knuckleS: knuckle, landingEndS: bottom,
                            entrySpeed: speed))
    }

    /// Step-up onto a long raised deck, then a step-down kicker off the end of it
    /// onto a landing back down to the run.
    mutating func stepUpDown(x: Double, zStart: Double, line: ParkLine?, width: Double,
                             ramp1: Double, lip1: Double, faceDist: Double, deckH: Double, deckLen: Double,
                             ramp2: Double, lip2: Double, knuckleDist: Double, drop: Double,
                             speed1: Double, speed2: Double) {
        let faceTop = ramp1 + faceDist
        let faceLen = deckH / 1.4
        let deckEnd = faceTop + deckLen
        let lip2S = deckEnd + ramp2
        let knuckleH = deckH + lip2 - 0.35
        let knuckle = lip2S + knuckleDist
        var profile = [
            ProfilePoint(s: 0, h: 0), ProfilePoint(s: ramp1, h: lip1), ProfilePoint(s: ramp1 + 0.05, h: 0),
            ProfilePoint(s: faceTop - faceLen, h: 0), ProfilePoint(s: faceTop, h: deckH),
            ProfilePoint(s: deckEnd, h: deckH), ProfilePoint(s: lip2S, h: deckH + lip2),
            ProfilePoint(s: lip2S + 0.05, h: knuckleH), ProfilePoint(s: knuckle, h: knuckleH),
        ]
        let bottom = ParkBuilder.addLanding(&profile, knuckle: knuckle, knuckleH: knuckleH, drop: drop)
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp1, width: width, height: lip1, name: "Step-Up",
                              line: line, entrySpeed: speed1, sculpted: true))
        kickers.append(Kicker(x: x, zStart: zStart - deckEnd, length: ramp2, width: width, height: lip2,
                              baseY: deckH, name: "Step-Down", line: line, entrySpeed: speed2, sculpted: true))
        mounds.append(Mound(kind: .stepUp, name: "Step-Up", line: line, x: x, z: zStart, halfWidth: width / 2,
                            skirt: ParkBuilder.skirt(forDig: drop - knuckleH), profile: profile, deckStartS: lip2S + 0.05, knuckleS: knuckle,
                            landingEndS: bottom, entrySpeed: speed1))
    }

    /// Hip / side hit: a short angled kicker that throws you sideways.
    mutating func hip(_ name: String, line: ParkLine?, x: Double, zStart: Double, yaw: Double, ramp: Double,
                      lip: Double, width: Double, speed: Double) {
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp, width: width, height: lip, yaw: yaw, name: name,
                              line: line, entrySpeed: speed))
    }

    mutating func rollers(_ name: String, line: ParkLine?, x: Double, zStart: Double, count: Int, amplitude: Double,
                          wavelength: Double, halfWidth: Double, speed: Double) {
        mounds.append(Mound(kind: .rollers, name: name, line: line, x: x, z: zStart, halfWidth: halfWidth, skirt: 4,
                            waves: (count, amplitude, wavelength), entrySpeed: speed))
    }

    /// Banked turn against the edge of the run. `side` -1 = left edge, +1 = right.
    mutating func berm(_ name: String, line: ParkLine?, side: Double, innerX: Double, zTop: Double, length: Double,
                       height: Double, speed: Double) {
        // Profile runs outward from innerX; a quarter-pipe-ish curve.
        let p = [
            ProfilePoint(s: 0, h: 0), ProfilePoint(s: 3, h: 0.25 * height), ProfilePoint(s: 6, h: 0.55 * height),
            ProfilePoint(s: 9, h: 0.85 * height), ProfilePoint(s: 12, h: height), ProfilePoint(s: 40, h: height),
        ]
        mounds.append(Mound(kind: .berm, name: name, line: line, x: innerX, z: zTop - length / 2,
                            yaw: side * .pi / 2, halfWidth: length / 2 - 10, skirt: 10, profile: p,
                            entrySpeed: speed))
    }

    static let railLengthScale = 1.4

    mutating func rail(_ name: String, line: ParkLine?, x: Double, knots: [(z: Double, h: Double)],
                       box: Bool = false, width: Double? = nil) {
        // Rails are stretched along their length from the first knot (easier to
        // land on, longer to style out) and drawn chunky.
        let z0 = knots.first?.z ?? 0
        let stretched = knots.map { RailKnot(z: z0 + ($0.z - z0) * Self.railLengthScale, h: $0.h) }
        rails.append(Rail(x: x, knots: stretched, width: width.map { $0 * 1.3 } ?? (box ? 1.1 : 0.18),
                          isBox: box, name: name, line: line, entrySpeed: 20))
    }
}

extension Course {
    /// The big park: three lines that weave and cross down a ~1.35 km run.
    ///
    ///   JUMP:     small -> medium table, step-up / step-down, big table, gap jump, medium table
    ///   JIB:      box, flat / down / kinked rails, down box, rail garden, long box
    ///   FREERIDE: rollers, hips, banked turns, a side hit
    ///   FINALE:   every line converges on the mega table, then the finish corral
    static func auroraPark() -> Course {
        var b = ParkBuilder()
        let L = -22.0, C = 0.0, R = 22.0

        // ---------------- Section 1 (z 0 ... -320): JIB left, JUMP centre, FREERIDE right
        b.table("Small Table", line: .jump, x: C, zStart: -110, ramp: 6, lip: 1.4, width: 8,
                deck: 24, drop: 3.5, speed: 25)
        b.table("Medium Table", line: .jump, x: C, zStart: -235, ramp: 7.5, lip: 2.0, width: 9,
                deck: 32, drop: 5.0, speed: 26)

        b.rail("Flat Box", line: .jib, x: L, knots: [(-60, 0.45), (-78, 0.45)], box: true)
        b.rail("Flat Rail", line: .jib, x: L, knots: [(-115, 0.6), (-137, 0.6)])
        b.rail("Down Box", line: .jib, x: L, knots: [(-170, 0.55), (-190, 0.3)], box: true)
        b.rail("Down Rail", line: .jib, x: L, knots: [(-225, 1.1), (-245, 0.35)])
        b.rail("Kinked Rail", line: .jib, x: L, knots: [(-280, 0.7), (-291, 0.7), (-310, 0.25)])

        b.rollers("Rollers", line: .freeride, x: R, zStart: -55, count: 5, amplitude: 1.1, wavelength: 16,
                  halfWidth: 6, speed: 22)
        b.hip("Hip", line: .freeride, x: R - 5, zStart: -180, yaw: 0.4, ramp: 5, lip: 1.3, width: 8, speed: 25)
        b.hip("Hip", line: .freeride, x: R + 6, zStart: -255, yaw: -0.4, ramp: 5, lip: 1.3, width: 8, speed: 25)

        // ---------------- Crossover 1 (-320 ... -390)
        // ---------------- Section 2 (-390 ... -675): FREERIDE left, JIB centre, JUMP right
        b.stepUpDown(x: R, zStart: -405, line: .jump, width: 9, ramp1: 6, lip1: 1.5, faceDist: 10, deckH: 2.6,
                     deckLen: 40, ramp2: 5, lip2: 1.0, knuckleDist: 25, drop: 3.5, speed1: 26, speed2: 25)
        b.table("Big Table", line: .jump, x: R, zStart: -560, ramp: 8, lip: 2.4, width: 9,
                deck: 33, drop: 5.5, speed: 27)

        b.rail("Garden Rail", line: .jib, x: C - 3, knots: [(-405, 0.55), (-423, 0.55)])
        b.rail("Garden Box", line: .jib, x: C + 3, knots: [(-405, 0.45), (-423, 0.45)], box: true)
        b.rail("Long Box", line: .jib, x: C, knots: [(-460, 0.5), (-495, 0.5)], box: true, width: 0.9)
        b.rail("Down Rail", line: .jib, x: C, knots: [(-540, 1.1), (-560, 0.35)])
        b.rail("Kinked Rail", line: .jib, x: C, knots: [(-600, 0.65), (-612, 0.65), (-634, 0.2)])

        b.berm("Banked Turn", line: .freeride, side: -1, innerX: -27, zTop: -395, length: 70, height: 3.2, speed: 24)
        b.hip("Side Hit", line: .freeride, x: L - 4, zStart: -500, yaw: 0.4, ramp: 4.5, lip: 1.1, width: 7,
              speed: 25)
        b.rollers("Rollers", line: .freeride, x: L, zStart: -545, count: 5, amplitude: 1.2, wavelength: 16,
                  halfWidth: 6, speed: 25)
        b.hip("Hip", line: .freeride, x: L + 5, zStart: -645, yaw: -0.4, ramp: 5, lip: 1.3, width: 8, speed: 25)

        // ---------------- Crossover 2 (-680 ... -750)
        // ---------------- Section 3 (-750 ... -1050): JIB left, JUMP centre, FREERIDE right
        b.gap("Gap Jump", line: .jump, x: C, zStart: -790, ramp: 8, lip: 2.4, width: 9, knuckleDist: 33,
              knuckleH: 2.05, drop: 5.5, speed: 27)
        b.table("Medium Table", line: .jump, x: C, zStart: -975, ramp: 7.5, lip: 2.0, width: 9,
                deck: 32, drop: 5.0, speed: 26)

        b.rail("Kinked Rail", line: .jib, x: L, knots: [(-790, 1.0), (-805, 0.45), (-820, 0.45)])
        b.rail("Down-Flat-Down", line: .jib, x: L, knots: [(-860, 1.0), (-870, 0.65), (-880, 0.65), (-890, 0.3)])
        b.rail("Long Rail", line: .jib, x: L, knots: [(-925, 0.6), (-953, 0.6)])
        b.rail("Down Rail", line: .jib, x: L, knots: [(-990, 1.1), (-1010, 0.35)])

        b.rollers("Big Rollers", line: .freeride, x: R, zStart: -785, count: 6, amplitude: 1.5, wavelength: 18,
                  halfWidth: 6, speed: 25)
        b.berm("Banked Turn", line: .freeride, side: 1, innerX: 27, zTop: -915, length: 70, height: 3.2, speed: 25)
        b.hip("Hip", line: .freeride, x: R - 5, zStart: -1020, yaw: 0.4, ramp: 5, lip: 1.4, width: 8, speed: 26)

        // ---------------- Finale (-1050 ...): every line converges on the mega table
        b.table("Mega Table", line: .finale, x: C, zStart: -1150, ramp: 9.5, lip: 3.2, width: 12,
                deck: 33, drop: 7.0, speed: 28)

        let guides = [
            LineGuide(line: .jump, points: [
                LinePoint(x: C, z: 0), LinePoint(x: C, z: -320), LinePoint(x: R, z: -390),
                LinePoint(x: R, z: -715), LinePoint(x: C, z: -762), LinePoint(x: C, z: -1500),
            ]),
            LineGuide(line: .jib, points: [
                LinePoint(x: C, z: 0), LinePoint(x: L, z: -40), LinePoint(x: L, z: -320), LinePoint(x: C, z: -390),
                LinePoint(x: C, z: -680), LinePoint(x: L, z: -750), LinePoint(x: L, z: -1030),
                LinePoint(x: C, z: -1105), LinePoint(x: C, z: -1500),
            ]),
            LineGuide(line: .freeride, points: [
                LinePoint(x: C, z: 0), LinePoint(x: R, z: -40), LinePoint(x: R, z: -320), LinePoint(x: L, z: -390),
                LinePoint(x: L, z: -680), LinePoint(x: R, z: -750), LinePoint(x: R, z: -1060),
                LinePoint(x: C, z: -1115), LinePoint(x: C, z: -1500),
            ]),
        ]

        return Course(name: "Aurora Peak Park", slopeAngle: rad(15), halfWidth: 36, startZ: 0, finishZ: -1350,
                      kickers: b.kickers, rails: b.rails, mounds: b.mounds, guides: guides)
    }
}
