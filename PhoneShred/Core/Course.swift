import Foundation

// All park coordinates are in the "slope frame": the run is (roughly) the plane
// y = 0 and downhill is -z, x across. The renderer tilts the whole park by
// `slopeAngle` (15°). On top of that plane:
//   * the base surface `baseHeight(atZ:)` bends the run steeper / flatter
//     (PitchProfile, from absolute pitch knots),
//   * terrain (legacy mounds + analytic shapes, see Terrain.swift) sits on the
//     base surface (or is dug into it),
//   * kicker ramps sit on the terrain, rails are absolute 3D polylines.
//
// Parks are authored as a ParkSpec (ParkSpec.swift) and compiled into a Course.

/// Which riding line a feature belongs to (legacy colours; routes are the
/// general mechanism — a route with id "jump" / "jib" / "freeride" / "finale"
/// maps onto these).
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

    var id: String {
        switch self {
        case .jump: return "jump"
        case .jib: return "jib"
        case .freeride: return "freeride"
        case .finale: return "finale"
        }
    }

    init?(routeID: String?) {
        guard let r = routeID, let l = ParkLine.allCases.first(where: { $0.id == r }) else { return nil }
        self = l
    }
}

// MARK: - Kickers

/// A ramp. `yaw` rotates the ramp's riding direction (0 = straight downhill,
/// + = launches toward +x), which makes hips / side hits. `baseY` is the height
/// of the ground it's built on (e.g. a step-down kicker on top of a deck), above
/// the base surface.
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
    var id: String = ""
    var routes: [String] = []
    /// The direction you ride up to it from (radians). A kicker yawed off its
    /// axis is a hip. 0 on the plain run; the trail's direction on a mountain.
    var axisYaw: Double = 0

    var rampSlope: Double { height / length }
    var lipHeight: Double { baseY + height }
    var isHip: Bool { abs(remainder(yaw - axisYaw, 2 * .pi)) > 0.05 }
    /// Centre of the lip.
    var lipX: Double { x + sin(yaw) * length }
    var zLip: Double { zStart - cos(yaw) * length }

    /// Ramp-local coordinates: s along the ramp (0 at the foot, `length` at the lip),
    /// t across it (+ = right of the riding direction).
    func local(x px: Double, z pz: Double) -> (s: Double, t: Double) {
        let dx = px - x, dz = pz - zStart
        return (dx * sin(yaw) - dz * cos(yaw), dx * cos(yaw) + dz * sin(yaw))
    }

    /// Ramp height above the base surface, nil off the ramp.
    func height(atX px: Double, z pz: Double) -> Double? {
        let l = local(x: px, z: pz)
        guard abs(l.t) <= width / 2, l.s >= 0, l.s <= length else { return nil }
        return baseY + height * l.s / length
    }

    func isPastLip(x px: Double, z pz: Double) -> Bool { local(x: px, z: pz).s > length }

    var bounds: (minX: Double, maxX: Double, minZ: Double, maxZ: Double) {
        var xs: [Double] = [], zs: [Double] = []
        for (s, t) in [(0.0, -width / 2), (0.0, width / 2), (length, -width / 2), (length, width / 2)] {
            xs.append(x + s * sin(yaw) + t * cos(yaw))
            zs.append(zStart - s * cos(yaw) + t * sin(yaw))
        }
        return (xs.min()! - 0.05, xs.max()! + 0.05, zs.min()! - 0.05, zs.max()! + 0.05)
    }
}

// MARK: - Legacy terrain shapes (piecewise-linear profiles)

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
    var id: String = ""
    var routes: [String] = []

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

    /// Height above the base surface.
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

// MARK: - Lines / routes

struct LinePoint: Equatable {
    var x: Double
    var z: Double
}

/// The path a route takes down the hill (used for banners, respawns and bots).
struct LineGuide {
    var line: ParkLine?
    var points: [LinePoint]    // z descending
    var routeID: String = ""
    /// The path in riding order (unsorted; on a mountain it winds and may run
    /// level across the hill). `points` is the same, sorted by z for `x(atZ:)`.
    var path: [LinePoint] = []

    init(line: ParkLine?, points: [LinePoint], routeID: String? = nil) {
        self.line = line
        self.points = points.sorted { $0.z > $1.z }
        self.routeID = routeID ?? line?.id ?? ""
        path = points
    }

    /// Closest point on `path` (plan): arc length along it, signed offset (+ =
    /// right of travel) and the path's heading there.
    func project(x px: Double, z pz: Double) -> (s: Double, offset: Double, heading: Double, dist: Double) {
        guard path.count >= 2 else { return (0, px - (path.first?.x ?? 0), 0, abs(px - (path.first?.x ?? 0))) }
        var best = Double.greatestFiniteMagnitude, bs = 0.0, bo = 0.0, bh = 0.0, acc = 0.0
        for i in 0..<(path.count - 1) {
            let a = path[i], b = path[i + 1]
            let ex = b.x - a.x, ez = b.z - a.z
            let l2 = ex * ex + ez * ez, l = sqrt(l2)
            let u = l2 > 1e-12 ? clamp(((px - a.x) * ex + (pz - a.z) * ez) / l2, 0, 1) : 0
            let d = hypot(px - (a.x + ex * u), pz - (a.z + ez * u))
            if d < best {
                best = d
                bs = acc + l * u
                bo = l > 1e-9 ? ((px - a.x) * (-ez) + (pz - a.z) * ex) / l : 0
                bh = atan2(ex, -ez)
            }
            acc += l
        }
        return (bs, bo, bh, best)
    }

    /// Point at arc length s along `path` (clamped).
    func point(at s: Double) -> LinePoint {
        guard path.count >= 2 else { return path.first ?? LinePoint(x: 0, z: 0) }
        var acc = 0.0
        for i in 0..<(path.count - 1) {
            let a = path[i], b = path[i + 1]
            let l = hypot(b.x - a.x, b.z - a.z)
            if acc + l >= s || i == path.count - 2 {
                let u = l > 1e-9 ? clamp((s - acc) / l, 0, 1) : 0
                return LinePoint(x: a.x + (b.x - a.x) * u, z: a.z + (b.z - a.z) * u)
            }
            acc += l
        }
        return path[path.count - 1]
    }

    var length: Double {
        var acc = 0.0
        for i in 0..<max(0, path.count - 1) { acc += hypot(path[i + 1].x - path[i].x, path[i + 1].z - path[i].z) }
        return acc
    }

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

/// A feature's riding line (centre x, extent along the run) — one per kicker,
/// rail / box, and terrain feature (rollers, berms, every analytic shape).
struct FeatureLine: Equatable {
    enum Kind: Equatable { case kicker, rail, box, hip, terrain }
    enum Source: Equatable { case kicker, rail, mound, shape }
    var kind: Kind
    var index: Int          // into course.kickers / .rails / .mounds / .shapes (see `source`)
    var x: Double           // where to be when you ride into it
    var zStart: Double      // uphill end (approach point for terrain)
    var zEnd: Double        // downhill end (lip for kickers)
    var halfWidth: Double
    var line: ParkLine? = nil
    var name: String = ""
    var entrySpeed: Double = 0
    var source: Source = .kicker
    var id: String = ""
    var routes: [String] = []
    /// Terrain shapes: what it is.
    var terrain: TerrainKind? = nil
    /// Footprint (plan bounding box).
    var minX = 0.0, maxX = 0.0, minZ = 0.0, maxZ = 0.0
    /// Direction you ride into it (radians, 0 = -z). Always 0 on the plain run
    /// (features are lined up by z there); the feature's own axis on a mountain.
    var axisYaw = 0.0
    /// Mountains: the trail it sits on (index into `Course.trails`), and where:
    /// arc length of its entry and exit, offset across at the entry.
    var trail: Int? = nil
    var trailStart = 0.0
    var trailEnd = 0.0
    var trailOffset = 0.0

    /// Distance ahead (along its axis) and across (+ = right) from (px, pz) to
    /// the entry point (x, zStart).
    func entryLocal(x px: Double, z pz: Double) -> (ahead: Double, lateral: Double) {
        let sn = sin(axisYaw), cs = cos(axisYaw)
        let dx = px - x, dz = pz - zStart
        return (-(dx * sn - dz * cs), dx * cs + dz * sn)
    }

    func contains(x px: Double, z pz: Double, margin: Double = 0) -> Bool {
        px >= minX - margin && px <= maxX + margin && pz >= minZ - margin && pz <= maxZ + margin
    }
}

/// One sample of the riding surface.
struct SurfacePoint {
    var height: Double
    /// World gradient dh/dx, dh/dz (base surface included).
    var hx: Double
    var hz: Double
    var normal: Vec3
    /// Angle between the surface and the slope frame's plane (radians): 0 on the
    /// plain run, ~1.4 on a pipe lip.
    var steepness: Double
    /// Kicker ramp under you (index), if any.
    var kicker: Int?
    /// Analytic shape contributing the most height here (index into course.shapes).
    var shape: Int?
    /// A legacy mound / kicker is in play (gradient is a 12 cm central difference there).
    var legacy: Bool
}

// MARK: - Course

struct Course {
    var name: String
    var slopeAngle: Double
    var halfWidth: Double
    var startZ: Double
    var finishZ: Double
    private(set) var kickers: [Kicker]
    private(set) var rails: [Rail]
    private(set) var mounds: [Mound]
    private(set) var shapes: [TerrainShape]
    private(set) var pitch: PitchProfile
    var guides: [LineGuide]
    var routes: [Route]
    var props: [Prop]
    /// Everything worth lining up for (and respawning before).
    private(set) var featureLines: [FeatureLine] = []
    /// The mountain under the park (natural terrain + trails), nil on a plain run.
    private(set) var mountain: MountainField?

    private var grid: SpatialGrid
    private var railGrid: SpatialGrid
    private var shapeFeature: [Int] = []
    private var moundFeature: [Int] = []
    private var kickerFeature: [Int] = []
    private var railFeature: [Int] = []

    private static let kMound = 0, kShape = 1, kKicker = 2
    private static let tag = 1_000_000

    init(name: String = "Classic", slopeAngle: Double = rad(15), halfWidth: Double = 16, startZ: Double = 0,
         finishZ: Double = -380, kickers: [Kicker], rails: [Rail], mounds: [Mound] = [], shapes: [TerrainShape] = [],
         pitch: [PitchKnot] = [], guides: [LineGuide] = [], routes: [Route] = [], props: [Prop] = [],
         mountain: MountainField? = nil) {
        self.name = name
        self.slopeAngle = slopeAngle
        self.halfWidth = halfWidth
        self.startZ = startZ
        self.finishZ = finishZ
        self.kickers = kickers
        self.rails = rails
        self.mounds = mounds
        self.shapes = shapes
        self.pitch = PitchProfile(frameAngle: slopeAngle, knots: pitch)
        self.guides = guides
        self.routes = routes
        self.props = props
        self.mountain = mountain
        var boxes: [(minX: Double, maxX: Double, minZ: Double, maxZ: Double)] = []
        var ids: [Int] = []
        for (i, m) in mounds.enumerated() { boxes.append((m.minX, m.maxX, m.minZ, m.maxZ)); ids.append(Course.kMound * Course.tag + i) }
        for (i, s) in shapes.enumerated() { boxes.append((s.minX, s.maxX, s.minZ, s.maxZ)); ids.append(Course.kShape * Course.tag + i) }
        for (i, k) in kickers.enumerated() { boxes.append(k.bounds); ids.append(Course.kKicker * Course.tag + i) }
        grid = SpatialGrid(boxes: boxes, cell: 8)
        // Grid box index -> tagged id (kind * tag + index).
        gridIDs = ids
        railGrid = SpatialGrid(boxes: rails.map { ($0.minX - 3, $0.maxX + 3, $0.minZ - 3, $0.maxZ + 3) }, cell: 10)
        buildFeatures()
    }

    /// Tagged id for each grid box (kind * tag + index).
    private var gridIDs: [Int] = []

    /// v1 park: one kicker, one rail, one box (kept for tests and as a warm-up).
    static let classic = Course(
        name: "Classic",
        finishZ: -380,
        kickers: [
            Kicker(x: 0, zStart: -90, length: 7, width: 7, height: 2.0),
        ],
        rails: [
            Rail.straight(x: -5, zStart: -185, zEnd: -207, height: 0.6, width: 0.08),
            Rail.straight(x: 5, zStart: -275, zEnd: -295, height: 0.45, style: .box, width: 0.7),
        ]
    )

    /// The game's park.
    static let standard = Course(spec: .starfallBasin)
    /// The previous shipping park (kept for tests and as a smaller layout).
    static let auroraPeak = Course(spec: .auroraPeak)
    /// One of every feature type (physics tests, layout reference).
    static let testPark = Course(spec: .testPark)

    // MARK: Base surface

    /// Height of the run's base surface (macro steepness) at z.
    func baseHeight(atZ z: Double) -> Double { pitch.height(atZ: z) }
    /// d(base)/dz at z.
    func baseSlope(atZ z: Double) -> Double { pitch.slope(atZ: z) }
    /// Absolute pitch of the run at z, degrees.
    func pitchDegrees(atZ z: Double) -> Double { pitch.pitchDegrees(atZ: z) }
    /// Normal of the base surface alone (no shapes).
    func baseNormal(atZ z: Double) -> Vec3 { Vec3(0, 1, -baseSlope(atZ: z)).normalized }

    // MARK: Natural surface (pitch profile + mountain)

    /// True when the park sits on a mountain (winding trails, natural terrain).
    var hasMountain: Bool { mountain != nil }
    /// The mountain's trails (empty on a plain run).
    var trails: [Trail] { mountain?.trails ?? [] }

    /// Height of the snow before any feature: the pitch profile plus, on a
    /// mountain, the natural terrain, groomed trails and feature pads. Features
    /// sit on this. Equals `baseHeight(atZ:)` on a plain run.
    @inline(__always) func naturalHeight(x: Double, z: Double) -> Double {
        guard let m = mountain else { return pitch.height(atZ: z) }
        return pitch.height(atZ: z) + m.macro(x: x, z: z).h
    }

    /// Gradient (dh/dx, dh/dz) of the natural surface. (0, baseSlope) on a plain run.
    @inline(__always) func naturalGradient(x: Double, z: Double) -> (hx: Double, hz: Double) {
        guard let m = mountain else { return (0, pitch.slope(atZ: z)) }
        let e = m.macro(x: x, z: z)
        return (e.hx, pitch.slope(atZ: z) + e.hz)
    }

    /// Normal of the natural surface (features left out). `baseNormal` on a plain run.
    func naturalNormal(x: Double, z: Double) -> Vec3 {
        guard mountain != nil else { return baseNormal(atZ: z) }
        let g = naturalGradient(x: x, z: z)
        return Vec3(-g.hx, 1, -g.hz).normalized
    }

    /// 0...1: how groomed the snow is (1 on a trail, 0 off-piste). 1 everywhere on a plain run.
    func groomed(x: Double, z: Double) -> Double { mountain?.groomed(x: x, z: z) ?? 1 }

    /// Plan heading of the natural fall line at (x, z) (radians, 0 = -z, + =
    /// toward +x) and how steep it is (world slope, rise / run). On a plain run
    /// it's always 0. Features are left out.
    func fallLine(x: Double, z: Double) -> (heading: Double, slope: Double) {
        let g = naturalGradient(x: x, z: z)
        let ca = cos(slopeAngle), sa = sin(slopeAngle)
        // World elevation E = y cos(a) + z sin(a); steepest descent = -grad E.
        let ex = g.hx * ca, ez = g.hz * ca + sa
        let n = hypot(ex, ez)
        guard n > 1e-9 else { return (0, 0) }
        return (atan2(-ex, ez), n)
    }

    /// Trails near (x, z) (empty on a plain run or off every trail's reach).
    func trailSamples(x: Double, z: Double) -> [TrailSample] { mountain?.samples(x: x, z: z) ?? [] }

    func trail(id: String) -> Trail? { trails.first { $0.id == id } }

    /// What "level phone" means at (x, z): the direction to ride.
    ///  * On (or near) a trail: the trail's direction, looking `lookahead` metres
    ///    down it (so a level phone follows a bend). Where trails overlap (a
    ///    split) the one best lined up with `heading` wins, `current` is sticky.
    ///  * Off-piste: the natural fall line, blended in as you leave a trail.
    ///  * Plain run: 0 (straight down), always.
    func travelReference(x: Double, z: Double, heading: Double, current: Int? = nil,
                         lookahead: Double = 6) -> (heading: Double, trail: Int?, sample: TrailSample?) {
        guard mountain != nil else { return (0, nil, nil) }
        let fl = fallLine(x: x, z: z)
        var best: TrailSample?
        var bestScore = 0.0
        for t in trailSamples(x: x, z: z) {
            let a = cos(remainder(heading - t.heading, 2 * .pi))
            let score = t.membership * (0.55 + 0.45 * max(a, -0.6)) * (t.trail == current ? 1.35 : 1)
            if score > bestScore { bestScore = score; best = t }
        }
        let fall = fl.slope > 0.02 ? fl.heading : heading
        guard let b = best else { return (fall, nil, nil) }
        let tr = trails[b.trail]
        let ahead = tr.heading(at: b.s + lookahead)
        let h = fall + remainder(ahead - fall, 2 * .pi) * b.membership
        return (h, b.membership > 0.35 ? b.trail : nil, b)
    }

    // MARK: Heights

    /// Terrain (mounds + shapes) above the base surface, no kickers.
    func terrainRelHeight(x: Double, z: Double) -> Double {
        var h = 0.0
        for id in grid.items(x: x, z: z) {
            let g = gridIDs[id]
            switch g / Course.tag {
            case Course.kMound: h += mounds[g % Course.tag].height(x: x, z: z)
            case Course.kShape: h += shapes[g % Course.tag].height(x: x, z: z)
            default: break
            }
        }
        return h
    }

    /// Riding surface above the base surface (terrain max'd with kicker ramps).
    func relHeight(x: Double, z: Double) -> Double {
        var h = 0.0
        var kick = -Double.greatestFiniteMagnitude
        for id in grid.items(x: x, z: z) {
            let g = gridIDs[id]
            let i = g % Course.tag
            switch g / Course.tag {
            case Course.kMound: h += mounds[i].height(x: x, z: z)
            case Course.kShape: h += shapes[i].height(x: x, z: z)
            default: if let kh = kickers[i].height(atX: x, z: z) { kick = max(kick, kh) }
            }
        }
        return max(h, kick)
    }

    /// Height of the snow (natural surface + terrain, no kicker ramps).
    func terrainHeight(x: Double, z: Double) -> Double { naturalHeight(x: x, z: z) + terrainRelHeight(x: x, z: z) }

    /// Height of the riding surface: natural surface + terrain + kicker ramps.
    func groundHeight(x: Double, z: Double) -> Double { naturalHeight(x: x, z: z) + relHeight(x: x, z: z) }

    /// Full surface sample: height, exact gradient (analytic for shapes and the
    /// base; 12 cm central difference where legacy mounds / kickers are), normal.
    func surface(x: Double, z: Double) -> SurfacePoint {
        var h = 0.0, gx = 0.0, gz = 0.0
        var kick = -Double.greatestFiniteMagnitude
        var kickIdx: Int?
        var legacy = false
        var shapeIdx: Int?
        var shapeMag = 0.0
        for id in grid.items(x: x, z: z) {
            let g = gridIDs[id]
            let i = g % Course.tag
            switch g / Course.tag {
            case Course.kMound:
                let mh = mounds[i].height(x: x, z: z)
                h += mh
                if mh != 0 || (x >= mounds[i].minX && x <= mounds[i].maxX && z >= mounds[i].minZ && z <= mounds[i].maxZ) {
                    legacy = true
                }
            case Course.kShape:
                let e = shapes[i].eval(x: x, z: z)
                h += e.h
                gx += e.hx
                gz += e.hz
                let mag = abs(e.h) + abs(e.hx) + abs(e.hz)
                if mag > shapeMag { shapeMag = mag; shapeIdx = i }
            default:
                if let kh = kickers[i].height(atX: x, z: z) {
                    if kh > kick { kick = kh; kickIdx = i }
                }
                legacy = true
            }
        }
        var rel = h
        if kick > h { rel = kick }
        if kickIdx != nil && kick < h { kickIdx = nil }
        if legacy {
            let e = 0.12
            gx = (relHeight(x: x + e, z: z) - relHeight(x: x - e, z: z)) / (2 * e)
            gz = (relHeight(x: x, z: z + e) - relHeight(x: x, z: z - e)) / (2 * e)
        }
        let ng = naturalGradient(x: x, z: z)
        gx += ng.hx
        gz += ng.hz
        let n = Vec3(-gx, 1, -gz).normalized
        return SurfacePoint(height: naturalHeight(x: x, z: z) + rel, hx: gx, hz: gz, normal: n,
                            steepness: acos(clamp(n.y, -1, 1)), kicker: kickIdx, shape: shapeIdx, legacy: legacy)
    }

    /// d(height)/dx and d(height)/dz of the terrain relative to the base surface
    /// (bank steering). Analytic for shapes, central differences for mounds.
    func terrainGradient(x: Double, z: Double, eps: Double = 0.12) -> (hx: Double, hz: Double) {
        var gx = 0.0, gz = 0.0
        var legacy = false
        for id in grid.items(x: x, z: z) {
            let g = gridIDs[id]
            let i = g % Course.tag
            switch g / Course.tag {
            case Course.kMound: legacy = true
            case Course.kShape:
                let e = shapes[i].eval(x: x, z: z)
                gx += e.hx
                gz += e.hz
            default: break
            }
        }
        if legacy {
            gx = (terrainRelHeight(x: x + eps, z: z) - terrainRelHeight(x: x - eps, z: z)) / (2 * eps)
            gz = (terrainRelHeight(x: x, z: z + eps) - terrainRelHeight(x: x, z: z - eps)) / (2 * eps)
        }
        return (gx, gz)
    }

    /// Unit normal of the riding surface at (x, z). Analytic where possible;
    /// `eps` is the central-difference step used around legacy mounds / kickers.
    func surfaceNormal(x: Double, z: Double, eps: Double = 0.12) -> Vec3 {
        let s = surface(x: x, z: z)
        guard s.legacy, abs(eps - 0.12) > 1e-9 else { return s.normal }
        let ng = naturalGradient(x: x, z: z)
        let hx = (relHeight(x: x + eps, z: z) - relHeight(x: x - eps, z: z)) / (2 * eps) + ng.hx
        let hz = (relHeight(x: x, z: z + eps) - relHeight(x: x, z: z - eps)) / (2 * eps) + ng.hz
        return Vec3(-hx, 1, -hz).normalized
    }

    func kickerIndex(atX x: Double, z: Double) -> Int? {
        for id in grid.items(x: x, z: z) {
            let g = gridIDs[id]
            if g / Course.tag == Course.kKicker, kickers[g % Course.tag].height(atX: x, z: z) != nil { return g % Course.tag }
        }
        return nil
    }

    func kicker(atX x: Double, z: Double) -> Kicker? { kickerIndex(atX: x, z: z).map { kickers[$0] } }

    /// Shapes whose footprint covers (x, z) and that change the snow there.
    func shapes(atX x: Double, z: Double) -> [Int] {
        grid.items(x: x, z: z).compactMap { id -> Int? in
            let g = gridIDs[id]
            guard g / Course.tag == Course.kShape else { return nil }
            let i = g % Course.tag
            let e = shapes[i].eval(x: x, z: z)
            return abs(e.h) > 1e-4 || abs(e.hx) + abs(e.hz) > 1e-4 ? i : nil
        }
    }

    /// Rails / boxes whose (3 m padded) footprint overlaps the rectangle.
    func rails(nearX x: Double, z: Double, radius: Double) -> [Int] {
        railGrid.items(minX: x - radius, maxX: x + radius, minZ: z - radius, maxZ: z + radius)
    }

    /// The feature you're on at (x, z): kicker ramp, shape, mound — whatever
    /// shapes the snow there (smallest footprint wins), else a rail within 1 m.
    func feature(atX x: Double, z: Double) -> FeatureLine? {
        var best: FeatureLine?
        var bestArea = Double.greatestFiniteMagnitude
        func consider(_ fi: Int) {
            let f = featureLines[fi]
            let a = (f.maxX - f.minX) * (f.maxZ - f.minZ)
            if a < bestArea { bestArea = a; best = f }
        }
        for id in grid.items(x: x, z: z) {
            let g = gridIDs[id]
            let i = g % Course.tag
            switch g / Course.tag {
            case Course.kMound:
                if moundFeature[i] >= 0, mounds[i].height(x: x, z: z) != 0 { consider(moundFeature[i]) }
                else if moundFeature[i] < 0, mounds[i].height(x: x, z: z) != 0 {
                    // Table family: the kicker's feature line owns it.
                    let m = mounds[i]
                    if let k = kickers.firstIndex(where: { $0.sculpted && (m.id.isEmpty ? $0.name == m.name : $0.id == m.id) && abs($0.x - m.x) < 0.01 }) {
                        consider(kickerFeature[k])
                    }
                }
            case Course.kShape:
                if abs(shapes[i].height(x: x, z: z)) > 1e-4 { consider(shapeFeature[i]) }
            default:
                if kickers[i].height(atX: x, z: z) != nil { consider(kickerFeature[i]) }
            }
        }
        if best == nil {
            for ri in rails(nearX: x, z: z, radius: 1) {
                let c = rails[ri].closestPlan(x: x, z: z)
                if c.dist < rails[ri].width / 2 + 1 { return featureLines[railFeature[ri]] }
            }
        }
        return best
    }

    /// Feature line for a rail index.
    func featureLine(rail i: Int) -> FeatureLine? { i >= 0 && i < railFeature.count ? featureLines[railFeature[i]] : nil }
    func featureLine(kicker i: Int) -> FeatureLine? { i >= 0 && i < kickerFeature.count ? featureLines[kickerFeature[i]] : nil }
    func featureLine(shape i: Int) -> FeatureLine? { i >= 0 && i < shapeFeature.count ? featureLines[shapeFeature[i]] : nil }
    func featureLine(id: String) -> FeatureLine? { featureLines.first { $0.id == id } }

    /// Visual height of the snow banks outside the run (physics never goes there),
    /// above the base surface.
    func bankHeight(x: Double) -> Double {
        let over = abs(x) - halfWidth
        guard over > 0 else { return 0 }
        return pow(over, 1.4) * 0.45
    }

    /// Bank height including the natural surface (use this for props).
    func bankHeight(x: Double, z: Double) -> Double { naturalHeight(x: x, z: z) + bankHeight(x: x) }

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

    private mutating func buildFeatures() {
        var out: [FeatureLine] = []
        kickerFeature = []
        railFeature = []
        moundFeature = []
        shapeFeature = []
        for (i, k) in kickers.enumerated() {
            let b = k.bounds
            kickerFeature.append(out.count)
            out.append(FeatureLine(kind: k.isHip ? .hip : .kicker, index: i, x: k.x, zStart: k.zStart, zEnd: k.zLip,
                                   halfWidth: k.width / 2, line: k.line, name: k.name, entrySpeed: k.entrySpeed,
                                   source: .kicker, id: k.id, routes: k.routes,
                                   minX: b.minX, maxX: b.maxX, minZ: b.minZ, maxZ: b.maxZ))
        }
        for (i, r) in rails.enumerated() {
            railFeature.append(out.count)
            out.append(FeatureLine(kind: r.isBox ? .box : .rail, index: i, x: r.x, zStart: r.zStart, zEnd: r.zEnd,
                                   halfWidth: max(r.width / 2, 0.04), line: r.line, name: r.name,
                                   entrySpeed: r.entrySpeed, source: .rail, id: r.id, routes: r.routes,
                                   minX: r.minX, maxX: r.maxX, minZ: r.minZ, maxZ: r.maxZ))
        }
        for (i, m) in mounds.enumerated() {
            guard m.kind == .rollers || m.kind == .berm else { moundFeature.append(-1); continue }
            let x = m.kind == .berm ? (guides.first { $0.line == m.line }?.x(atZ: m.maxZ) ?? m.x) : m.x
            moundFeature.append(out.count)
            out.append(FeatureLine(kind: .terrain, index: i, x: x, zStart: m.maxZ, zEnd: m.minZ,
                                   halfWidth: m.halfWidth, line: m.line, name: m.name, entrySpeed: m.entrySpeed,
                                   source: .mound, id: m.id, routes: m.routes,
                                   minX: m.minX, maxX: m.maxX, minZ: m.minZ, maxZ: m.maxZ))
        }
        for (i, s) in shapes.enumerated() {
            shapeFeature.append(out.count)
            let ap = s.approach
            out.append(FeatureLine(kind: .terrain, index: i, x: ap.x, zStart: ap.z, zEnd: s.minZ,
                                   halfWidth: (s.maxX - s.minX) / 2, line: ParkLine(routeID: s.routes.first),
                                   name: s.name, entrySpeed: s.entrySpeed, source: .shape, id: s.id, routes: s.routes,
                                   terrain: s.kind, minX: s.minX, maxX: s.maxX, minZ: s.minZ, maxZ: s.maxZ))
        }
        if mountain != nil { attachToTrails(&out) }
        featureLines = out
    }

    /// Mountains: every feature's riding axis, and the trail it sits on (entry /
    /// exit arc length along it).
    private func attachToTrails(_ out: inout [FeatureLine]) {
        for k in out.indices {
            var f = out[k]
            var exit: (x: Double, z: Double)
            switch f.source {
            case .kicker:
                let kk = kickers[f.index]
                f.axisYaw = kk.axisYaw
                // The table family's landing belongs to the jump.
                var len = kk.length
                if kk.sculpted, let m = mounds.first(where: { !kk.id.isEmpty && $0.id == kk.id.split(separator: ".").first.map(String.init) }) {
                    len = max(len, m.sRange.hi - m.local(x: kk.x, z: kk.zStart).s)
                } else {
                    len += 22
                }
                exit = (kk.x + sin(kk.yaw) * len, kk.zStart - cos(kk.yaw) * len)
            case .rail:
                let r = rails[f.index]
                f.axisYaw = r.heading(at: 0)
                exit = (r.end.x, r.end.z)
            case .mound:
                let m = mounds[f.index]
                f.axisYaw = m.yaw
                let p = m.point(s: m.sRange.hi, t: 0)
                exit = (p.x, p.z)
            case .shape:
                let sh = shapes[f.index]
                f.axisYaw = sh.yaw
                let p = sh.point(s: sh.localBounds.sHi, t: 0)
                exit = (p.x, p.z)
            }
            // The trail under the entry (best lined up with the feature's axis).
            var best: TrailSample?
            var bestScore = 0.0
            for t in trailSamples(x: f.x, z: f.zStart) {
                let a = cos(remainder(f.axisYaw - t.heading, 2 * .pi))
                let sc = t.membership * (0.5 + 0.5 * a)
                if sc > bestScore { bestScore = sc; best = t }
            }
            if let b = best, let ex = trails[b.trail].project(x: exit.x, z: exit.z) {
                f.trail = b.trail
                f.trailStart = b.s
                f.trailEnd = max(b.s, ex.s)
                f.trailOffset = b.offset
            }
            out[k] = f
        }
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

    /// Plain snow you can be dropped onto: no shape / mound / kicker under you,
    /// no rail close by, inside the run, not steep.
    func isClearSpot(x: Double, z: Double) -> Bool {
        if mountain != nil { return isClearSpot(x: x, z: z, heading: travelReference(x: x, z: z, heading: 0).heading) }
        guard abs(x) < halfWidth - 2, z <= startZ else { return false }
        for dz in [-3.0, 0, 3] {
            for dx in [-1.5, 0, 1.5] {
                let px = x + dx, pz = z + dz
                // Gentle legacy runouts are fine; kicker ramps, landings, steps
                // and every analytic shape (pipes, balls, cliffs...) are not.
                if kickerIndex(atX: px, z: pz) != nil { return false }
                if abs(relHeight(x: px, z: pz)) > 2.5 { return false }
                let g = terrainGradient(x: px, z: pz)
                if hypot(g.hx, g.hz) > 0.1 { return false }
                for i in shapes(atX: px, z: pz) where abs(shapes[i].height(x: px, z: pz)) > 0.05 { return false }
            }
        }
        for ri in rails(nearX: x, z: z, radius: 3) where rails[ri].closestPlan(x: x, z: z).dist < 2.5 { return false }
        return true
    }

    /// Mountains: clear snow at (x, z) for a rider heading `heading`: the same
    /// tests as on the plain run on a 3 x 3 grid (±1.5 m across, ±3 m along the
    /// heading), plus groomed snow that isn't a steep bank.
    func isClearSpot(x: Double, z: Double, heading h: Double) -> Bool {
        guard abs(x) < halfWidth - 2, z <= startZ + 40, z >= finishZ else { return false }
        let fx = sin(h), fz = -cos(h), rx = cos(h), rz = sin(h)
        let nn = naturalNormal(x: x, z: z)
        for a in [-3.0, 0, 3] {
            for c in [-1.5, 0, 1.5] {
                let px = x + fx * a + rx * c, pz = z + fz * a + rz * c
                if kickerIndex(atX: px, z: pz) != nil { return false }
                if abs(relHeight(x: px, z: pz)) > 2.5 { return false }
                let g = terrainGradient(x: px, z: pz)
                if hypot(g.hx, g.hz) > 0.1 { return false }
                for i in shapes(atX: px, z: pz) where abs(shapes[i].height(x: px, z: pz)) > 0.05 { return false }
                if groomed(x: px, z: pz) < 0.9 { return false }
                // No steep bank (relative to the frame) or a sudden change of slope.
                if naturalNormal(x: px, z: pz).dot(nn) < cos(rad(6)) { return false }
            }
        }
        for ri in rails(nearX: x, z: z, radius: 3) where rails[ri].closestPlan(x: x, z: z).dist < 2.5 { return false }
        return true
    }

    /// A respawn: where, how fast and which way (down the trail).
    struct Respawn {
        var x: Double
        var z: Double
        var speed: Double
        var heading: Double
    }

    /// Where to put you after a bail at (x, z), and which way to face. On a
    /// mountain this walks back up the trail (arc length, not z) before the
    /// feature you stacked on and faces you down the trail; on a plain run it's
    /// `respawnPoint` facing straight downhill.
    func respawn(bailX x: Double, z: Double, last: FeatureLine?, heading: Double = 0) -> Respawn {
        guard let m = mountain else {
            let p = respawnPoint(bailX: x, z: z, last: last)
            return Respawn(x: p.x, z: p.z, speed: p.speed, heading: 0)
        }
        // The trail you went down on.
        let ref = travelReference(x: x, z: z, heading: heading, current: last?.trail)
        let ti = last?.trail ?? ref.trail ?? ref.sample?.trail
        guard let trailIndex = ti else {
            // Off every trail: back to the nearest one, or straight uphill.
            let p = clearSpot(x: x, z: min(startZ, z + 30), route: nil)
            return Respawn(x: p.x, z: p.z, speed: 13, heading: fallLine(x: p.x, z: p.z).heading)
        }
        let t = m.trails[trailIndex]
        let here = t.project(x: x, z: z)
        let sBail = here?.s ?? 0
        var target: FeatureLine?
        if let f = last, f.trail == trailIndex, sBail >= f.trailStart - 2, sBail <= f.trailEnd + 90 {
            target = f
            let later = featureLines.filter { g in
                g.trail == trailIndex && g.trailStart > f.trailStart + 1 && g.trailStart <= sBail + 2 && sBail <= g.trailEnd + 3
                    && abs(g.trailOffset - (here?.offset ?? 0)) < g.halfWidth + 2
            }
            if let g = later.max(by: { $0.trailStart < $1.trailStart }) { target = g }
        } else {
            let off = here?.offset ?? 0
            target = featureLines
                .filter { $0.trail == trailIndex && $0.trailStart <= sBail + 2 && sBail - $0.trailStart < 120 }
                .min { a, b in (sBail - a.trailStart) + 2 * abs(off - a.trailOffset) < (sBail - b.trailStart) + 2 * abs(off - b.trailOffset) }
        }
        let hw = t.halfWidth(at: sBail)
        var s0: Double
        var off: Double
        var speed = 13.0
        if let f = target {
            s0 = f.trailStart - Course.respawnRunIn
            off = f.trailOffset
            speed = max(13, f.entrySpeed - 0.5)
        } else {
            s0 = sBail - 30
            off = clamp(here?.offset ?? 0, -hw + 3, hw - 3)
        }
        // Walk back up the trail (and across it) to clear snow.
        var s = s0
        while s > -40 {
            let sc = max(0, s)
            let h = t.heading(at: sc)
            let w = t.halfWidth(at: sc)
            for o in [off, 0, off - 4, off + 4, off - 8, off + 8] where abs(o) < w - 2 {
                let p = t.point(at: sc, offset: o)
                if isClearSpot(x: p.x, z: p.z, heading: h) { return Respawn(x: p.x, z: p.z, speed: speed, heading: h) }
            }
            if sc <= 0 { break }
            s -= 4
        }
        let p = t.point(at: max(0, s0))
        return Respawn(x: p.x, z: p.z, speed: speed, heading: t.heading(at: max(0, s0)))
    }

    /// Where to put you after a bail at (x, z). `last` is the feature you were on
    /// (launched off / grinding / riding) when it went wrong, if any.
    func respawnPoint(bailX x: Double, z: Double, last: FeatureLine?) -> (x: Double, z: Double, speed: Double) {
        if mountain != nil {
            let r = respawn(bailX: x, z: z, last: last)
            return (r.x, r.z, r.speed)
        }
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
            let p = clearSpot(x: clamp(gx, -halfWidth + 2, halfWidth - 2), z: rz, route: nil)
            return (p.x, p.z, 13)
        }
        let rz = min(startZ, f.zStart + Course.respawnRunIn)
        let p = clearSpot(x: f.x, z: rz, route: f.routes.first)
        return (p.x, p.z, max(13, f.entrySpeed - 0.5))
    }

    /// The first clear spot at or uphill of (x, z): straight uphill first, then on
    /// the route's line, then anywhere across the run.
    func clearSpot(x: Double, z: Double, route: String?) -> (x: Double, z: Double) {
        let xc = clamp(x, -halfWidth + 2.5, halfWidth - 2.5)
        if isClearSpot(x: xc, z: z) { return (xc, z) }
        let g = route.flatMap { r in guides.first { $0.routeID == r } }
        var zz = z
        while zz <= startZ + 1e-9 {
            if isClearSpot(x: xc, z: zz) { return (xc, zz) }
            if let g = g, isClearSpot(x: g.x(atZ: zz), z: zz) { return (g.x(atZ: zz), zz) }
            for off in stride(from: 3.0, through: halfWidth, by: 3) {
                for sx in [-1.0, 1.0] where isClearSpot(x: xc + sx * off, z: zz) { return (xc + sx * off, zz) }
            }
            zz += 4
        }
        return (0, startZ)
    }

    func guide(_ line: ParkLine) -> LineGuide? { guides.first { $0.line == line } }
    func guide(route id: String) -> LineGuide? { guides.first { $0.routeID == id } }
    func route(_ id: String) -> Route? { routes.first { $0.id == id } }

    /// Features belonging to a line, uphill first.
    func features(on line: ParkLine) -> [FeatureLine] {
        featureLines.filter { $0.line == line }.sorted { $0.zStart > $1.zStart }
    }

    /// Features of a route in the route's order (falls back to uphill-first).
    func features(onRoute id: String) -> [FeatureLine] {
        if let r = route(id), !r.features.isEmpty {
            var out: [FeatureLine] = []
            for fid in r.features {
                out += featureLines.filter { $0.id == fid || $0.id.hasPrefix(fid + ".") }
            }
            return out
        }
        return featureLines.filter { $0.routes.contains(id) }.sorted { $0.zStart > $1.zStart }
    }

    // MARK: Render sampling

    /// A sampled height grid (rows = z descending, columns = x ascending).
    struct HeightGrid {
        var xs: [Double]
        var zs: [Double]
        /// heights[j][i] at (xs[i], zs[j]); riding surface incl. base and kickers
        /// (`terrainOnly` excludes kicker ramps).
        var heights: [[Double]]
    }

    /// Mesh spacing to use around (x, z): fine (0.2–0.6 m) on pipe walls, balls
    /// and other curvy shapes, `coarse` on open snow.
    func suggestedSpacing(x: Double, z: Double, coarse: Double = 1.5) -> Double {
        var s = coarse
        for i in shapes(atX: x, z: z) { s = min(s, shapes[i].detail) }
        for id in grid.items(x: x, z: z) where gridIDs[id] / Course.tag == Course.kMound {
            // Yawed mounds (tables on a winding trail) get no axis-aligned key lines.
            let m = mounds[gridIDs[id] % Course.tag]
            let aligned = abs(sin(m.yaw)) < 0.01 || abs(cos(m.yaw)) < 0.01
            s = min(s, aligned ? 1.0 : 0.5)
        }
        if let m = mountain {
            // Trail banks: the groomed / natural blend curves the snow.
            let g = m.groomed(x: x, z: z)
            if g > 0.02 && g < 0.98 { s = min(s, max(0.75, m.grid.cell * 0.75)) }
        }
        return s
    }

    /// Rows / columns a mesh over [minX, maxX] x [minZ, maxZ] should contain:
    /// a base grid at `coarse` spacing, every shape's key lines (toes, copings,
    /// deck edges — exact for axis-aligned shapes), and fine sampling across
    /// curvy parts. Returned ascending (x) and descending (z).
    func meshLines(minX: Double, maxX: Double, minZ: Double, maxZ: Double, coarse: Double = 2) -> (xs: [Double], zs: [Double]) {
        var xs: [Double] = [], zs: [Double] = []
        var x = minX
        while x < maxX { xs.append(x); x += coarse }
        xs.append(maxX)
        var z = maxZ
        while z > minZ { zs.append(z); z -= coarse }
        zs.append(minZ)
        for id in grid.items(minX: minX, maxX: maxX, minZ: minZ, maxZ: maxZ) where gridIDs[id] / Course.tag == Course.kShape {
            let sh = shapes[gridIDs[id] % Course.tag]
            let k = sh.keyLines
            let b = sh.localBounds
            let c = abs(cos(sh.yaw)), sn = abs(sin(sh.yaw))
            let step = sh.detail
            // Dense lines across the shape's footprint, plus its key lines.
            var lx = max(minX, sh.minX)
            while lx < min(maxX, sh.maxX) { xs.append(lx); lx += step }
            var lz = min(maxZ, sh.maxZ)
            while lz > max(minZ, sh.minZ) { zs.append(lz); lz -= step }
            if c > 0.99 || sn > 0.99 {
                for s in k.s {
                    let p = sh.point(s: s, t: 0)
                    if c > 0.99 { zs.append(p.z) } else { xs.append(p.x) }
                }
                for t in k.t {
                    let p = sh.point(s: 0, t: t)
                    if c > 0.99 { xs.append(p.x) } else { zs.append(p.z) }
                }
            }
            _ = b
        }
        func dedupe(_ v: [Double], _ lo: Double, _ hi: Double, desc: Bool) -> [Double] {
            var out: [Double] = []
            for a in v.filter({ $0 >= lo - 1e-9 && $0 <= hi + 1e-9 }).sorted() where out.last.map({ a - $0 > 0.02 }) ?? true {
                out.append(a)
            }
            return desc ? out.reversed() : out
        }
        return (dedupe(xs, minX, maxX, desc: false), dedupe(zs, minZ, maxZ, desc: true))
    }

    /// Samples the surface on the given lines (see `meshLines`).
    func sampleHeights(xs: [Double], zs: [Double], terrainOnly: Bool = false) -> HeightGrid {
        var h: [[Double]] = []
        h.reserveCapacity(zs.count)
        for z in zs {
            if mountain != nil {
                h.append(xs.map { naturalHeight(x: $0, z: z) + (terrainOnly ? terrainRelHeight(x: $0, z: z) : relHeight(x: $0, z: z)) })
                continue
            }
            let b = baseHeight(atZ: z)
            h.append(xs.map { b + (terrainOnly ? terrainRelHeight(x: $0, z: z) : relHeight(x: $0, z: z)) })
        }
        return HeightGrid(xs: xs, zs: zs, heights: h)
    }
}

// MARK: - Park builder (the table family)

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

    private mutating func tag(_ id: String, _ routes: [String], kickersFrom k0: Int, moundsFrom m0: Int) {
        for i in k0..<kickers.count {
            kickers[i].id = i == k0 ? id : id + ".\(i - k0 + 1)"
            kickers[i].routes = routes
        }
        for i in m0..<mounds.count {
            mounds[i].id = id
            mounds[i].routes = routes
        }
    }

    /// Tabletop: sculpted ramp, a long deck a touch below the lip, the knuckle, a
    /// landing and a runout.
    mutating func table(_ name: String, line: ParkLine?, x: Double, zStart: Double, ramp: Double, lip: Double,
                        width: Double, deck: Double, drop: Double, speed: Double, id: String = "", routes: [String] = [],
                        yaw: Double = 0) {
        let k0 = kickers.count, m0 = mounds.count
        let deckH = lip - 0.35
        let knuckle = ramp + deck
        var profile = [
            ProfilePoint(s: 0, h: 0), ProfilePoint(s: ramp, h: lip), ProfilePoint(s: ramp + 0.05, h: deckH),
            ProfilePoint(s: knuckle, h: deckH),
        ]
        let bottom = ParkBuilder.addLanding(&profile, knuckle: knuckle, knuckleH: deckH, drop: drop)
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp, width: width, height: lip, yaw: yaw, name: name, line: line,
                              entrySpeed: speed, sculpted: true, axisYaw: yaw))
        mounds.append(Mound(kind: .table, name: name, line: line, x: x, z: zStart, yaw: yaw, halfWidth: width / 2,
                            skirt: ParkBuilder.skirt(forDig: drop - deckH),
                            profile: profile, deckStartS: ramp + 0.05, knuckleS: knuckle, landingEndS: bottom,
                            entrySpeed: speed))
        tag(id, routes, kickersFrom: k0, moundsFrom: m0)
    }

    /// Gap jump: ramp, an open ditch, the landing's steep front face, a short deck
    /// to the knuckle, landing, runout. Coming up short means hitting the face.
    mutating func gap(_ name: String, line: ParkLine?, x: Double, zStart: Double, ramp: Double, lip: Double,
                      width: Double, knuckleDist: Double, knuckleH: Double, drop: Double, speed: Double,
                      id: String = "", routes: [String] = [], yaw: Double = 0) {
        let k0 = kickers.count, m0 = mounds.count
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
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp, width: width, height: lip, yaw: yaw, name: name, line: line,
                              entrySpeed: speed, sculpted: true, axisYaw: yaw))
        mounds.append(Mound(kind: .gap, name: name, line: line, x: x, z: zStart, yaw: yaw, halfWidth: width / 2,
                            skirt: ParkBuilder.skirt(forDig: drop - knuckleH),
                            profile: profile, deckStartS: faceTop, knuckleS: knuckle, landingEndS: bottom,
                            entrySpeed: speed))
        tag(id, routes, kickersFrom: k0, moundsFrom: m0)
    }

    /// Step-up onto a long raised deck, then a step-down kicker off the end of it
    /// onto a landing back down to the run.
    mutating func stepUpDown(x: Double, zStart: Double, line: ParkLine?, width: Double,
                             ramp1: Double, lip1: Double, faceDist: Double, deckH: Double, deckLen: Double,
                             ramp2: Double, lip2: Double, knuckleDist: Double, drop: Double,
                             speed1: Double, speed2: Double, names: (String, String) = ("Step-Up", "Step-Down"),
                             id: String = "", routes: [String] = [], yaw: Double = 0) {
        let k0 = kickers.count, m0 = mounds.count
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
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp1, width: width, height: lip1, yaw: yaw, name: names.0,
                              line: line, entrySpeed: speed1, sculpted: true, axisYaw: yaw))
        kickers.append(Kicker(x: x + sin(yaw) * deckEnd, zStart: zStart - cos(yaw) * deckEnd, length: ramp2, width: width,
                              height: lip2, yaw: yaw, baseY: deckH, name: names.1, line: line, entrySpeed: speed2,
                              sculpted: true, axisYaw: yaw))
        mounds.append(Mound(kind: .stepUp, name: names.0, line: line, x: x, z: zStart, yaw: yaw, halfWidth: width / 2,
                            skirt: ParkBuilder.skirt(forDig: drop - knuckleH), profile: profile, deckStartS: lip2S + 0.05, knuckleS: knuckle,
                            landingEndS: bottom, entrySpeed: speed1))
        tag(id, routes, kickersFrom: k0, moundsFrom: m0)
        if kickers.count - k0 == 2 { kickers[k0 + 1].id = id + ".down" }
    }

    /// Step-down: a kicker on a raised deck (`deckH` above the snow, reached by a
    /// gentle ramp) launching onto a landing that drops back to the run.
    mutating func stepDown(_ name: String, line: ParkLine?, x: Double, zStart: Double, width: Double,
                           rampUp: Double, deckH: Double, deckLen: Double, ramp: Double, lip: Double,
                           knuckleDist: Double, drop: Double, speed: Double, id: String = "", routes: [String] = [],
                           yaw: Double = 0) {
        let k0 = kickers.count, m0 = mounds.count
        let deckStart = rampUp
        let deckEnd = deckStart + deckLen
        let lipS = deckEnd + ramp
        let knuckleH = deckH + lip - 0.35
        let knuckle = lipS + knuckleDist
        var profile = [
            ProfilePoint(s: 0, h: 0), ProfilePoint(s: deckStart, h: deckH), ProfilePoint(s: deckEnd, h: deckH),
            ProfilePoint(s: lipS, h: deckH + lip), ProfilePoint(s: lipS + 0.05, h: knuckleH),
            ProfilePoint(s: knuckle, h: knuckleH),
        ]
        let bottom = ParkBuilder.addLanding(&profile, knuckle: knuckle, knuckleH: knuckleH, drop: drop)
        kickers.append(Kicker(x: x + sin(yaw) * deckEnd, zStart: zStart - cos(yaw) * deckEnd, length: ramp, width: width,
                              height: lip, yaw: yaw, baseY: deckH, name: name, line: line, entrySpeed: speed, sculpted: true,
                              axisYaw: yaw))
        mounds.append(Mound(kind: .stepUp, name: name, line: line, x: x, z: zStart, yaw: yaw, halfWidth: width / 2,
                            skirt: ParkBuilder.skirt(forDig: drop - knuckleH), profile: profile,
                            deckStartS: lipS + 0.05, knuckleS: knuckle, landingEndS: bottom, entrySpeed: speed))
        tag(id, routes, kickersFrom: k0, moundsFrom: m0)
    }

    /// Hip / side hit: a short angled kicker that throws you sideways.
    mutating func hip(_ name: String, line: ParkLine?, x: Double, zStart: Double, yaw: Double, ramp: Double,
                      lip: Double, width: Double, speed: Double, id: String = "", routes: [String] = [],
                      axisYaw: Double = 0) {
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp, width: width, height: lip, yaw: yaw, name: name,
                              line: line, entrySpeed: speed, id: id, routes: routes, axisYaw: axisYaw))
    }

    /// A free-standing kicker (straight or yawed).
    mutating func kicker(_ name: String, line: ParkLine?, x: Double, zStart: Double, yaw: Double = 0, ramp: Double,
                         lip: Double, width: Double, speed: Double, id: String = "", routes: [String] = [],
                         axisYaw: Double = 0) {
        kickers.append(Kicker(x: x, zStart: zStart, length: ramp, width: width, height: lip, yaw: yaw, name: name,
                              line: line, entrySpeed: speed, id: id, routes: routes, axisYaw: axisYaw))
    }

    mutating func rollers(_ name: String, line: ParkLine?, x: Double, zStart: Double, count: Int, amplitude: Double,
                          wavelength: Double, halfWidth: Double, speed: Double, yaw: Double = 0,
                          id: String = "", routes: [String] = []) {
        var m = Mound(kind: .rollers, name: name, line: line, x: x, z: zStart, yaw: yaw, halfWidth: halfWidth, skirt: 4,
                      waves: (count, amplitude, wavelength), entrySpeed: speed)
        m.id = id
        m.routes = routes
        mounds.append(m)
    }

    /// Banked turn against the edge of the run. `side` -1 = left edge, +1 = right.
    mutating func berm(_ name: String, line: ParkLine?, side: Double, innerX: Double, zTop: Double, length: Double,
                       height: Double, speed: Double, id: String = "", routes: [String] = []) {
        // Profile runs outward from innerX; a quarter-pipe-ish curve.
        let p = [
            ProfilePoint(s: 0, h: 0), ProfilePoint(s: 3, h: 0.25 * height), ProfilePoint(s: 6, h: 0.55 * height),
            ProfilePoint(s: 9, h: 0.85 * height), ProfilePoint(s: 12, h: height), ProfilePoint(s: 40, h: height),
        ]
        var m = Mound(kind: .berm, name: name, line: line, x: innerX, z: zTop - length / 2,
                      yaw: side * .pi / 2, halfWidth: length / 2 - 10, skirt: 10, profile: p,
                      entrySpeed: speed)
        m.id = id
        m.routes = routes
        mounds.append(m)
    }

    static let railLengthScale = 1.4

    /// Legacy straight-downhill rail with a height profile (knots from the uphill
    /// end). Heights are above the base surface; Course(spec:) adds the base.
    mutating func rail(_ name: String, line: ParkLine?, x: Double, knots: [(z: Double, h: Double)],
                       box: Bool = false, width: Double? = nil, id: String = "", routes: [String] = []) {
        // Rails are stretched along their length from the first knot (easier to
        // land on, longer to style out) and drawn chunky.
        let z0 = knots.first?.z ?? 0
        let pts = knots.map { Vec3(x, $0.h, z0 + ($0.z - z0) * Self.railLengthScale) }
        rails.append(Rail(points: pts, width: width.map { $0 * 1.3 } ?? (box ? 1.1 : 0.18),
                          style: box ? .box : .rail, name: name, id: id, line: line, routes: routes, entrySpeed: 20))
    }
}
