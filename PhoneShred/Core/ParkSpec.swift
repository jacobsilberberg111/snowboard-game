import Foundation

// The park authoring vocabulary: pure data. A ParkSpec is compiled into a
// Course (`Course(spec:)`), which the sim rides and the renderer draws.
// See docs/PARK_AUTHORING.md for every primitive, its units and the sizes that
// are rideable at given speeds.
//
// Conventions (all metres / m/s, slope frame):
//   x across the run (0 = centre, ±halfWidth = edges), z down the run (0 = top,
//   negative downhill). `yaw` (degrees) is always "the direction you're heading
//   when you hit it": 0 = straight downhill (-z), +90 = toward +x, -90 = toward -x.

// MARK: - Shared data

struct RGBColor: Equatable {
    var r: Double
    var g: Double
    var b: Double
    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
}

/// A named, coloured route through the park: an ordered list of feature ids,
/// plus an optional explicit path (z descending). Without a path one is built
/// from the features' approach points.
struct Route: Equatable {
    var id: String
    var name: String
    var color: RGBColor
    var features: [String]
    var path: [LinePoint] = []
    /// Mountains: the trails this route rides, in order (a trail it splits onto
    /// or merges into follows the one before). Used for the path when `path` is
    /// empty.
    var trails: [String] = []
}

/// Decoration (render only; physics never touches props).
enum PropKind: String, CaseIterable {
    case pine, pineCluster, deadTree, rock, boulder, flag, bannerArch, sign, lightTower, fence, hut, snowman,
         inflatable, cone, tent, speaker, crowd, lantern, totem
}

struct Prop: Equatable {
    var kind: PropKind
    var x: Double
    var z: Double
    /// Radians (0 = facing downhill), like everything at runtime.
    var yaw: Double = 0
    var scale: Double = 1
    /// Sign / banner text.
    var text: String? = nil
    var color: RGBColor? = nil
    /// Fences: length (m) along yaw.
    var length: Double = 0
}

// MARK: - Feature parameters

/// Preset table (kicker + deck + knuckle + landing) sizes. Entry speed is the
/// speed at the lip that clears the knuckle with a straight air.
enum JumpSize: String, CaseIterable {
    case s, m, l, xl, xxl

    var params: TableParams {
        switch self {
        case .s: return TableParams(ramp: 6, lip: 1.4, width: 8, deck: 24, drop: 3.5, speed: 25)
        case .m: return TableParams(ramp: 7.5, lip: 2.0, width: 9, deck: 32, drop: 5.0, speed: 26)
        case .l: return TableParams(ramp: 8, lip: 2.4, width: 9, deck: 33, drop: 5.5, speed: 27)
        case .xl: return TableParams(ramp: 9, lip: 2.8, width: 10, deck: 33, drop: 6.2, speed: 27.5)
        case .xxl: return TableParams(ramp: 9.5, lip: 3.2, width: 12, deck: 33, drop: 7.0, speed: 28)
        }
    }

    var title: String {
        switch self {
        case .s: return "Small Table"
        case .m: return "Medium Table"
        case .l: return "Big Table"
        case .xl: return "XL Table"
        case .xxl: return "Mega Table"
        }
    }
}

struct TableParams: Equatable {
    var ramp = 7.5      // ramp length (m)
    var lip = 2.0       // lip height
    var width = 9.0
    var deck = 32.0     // lip -> knuckle
    var drop = 5.0      // knuckle -> bottom of the landing
    var speed = 26.0    // design speed at the lip
}

struct GapParams: Equatable {
    var ramp = 8.0
    var lip = 2.4
    var width = 9.0
    var knuckleDist = 33.0      // lip -> knuckle (the ditch is in between)
    var knuckleH = 2.05
    var drop = 5.5
    var speed = 27.0
}

struct StepUpParams: Equatable {
    var width = 9.0
    var ramp1 = 6.0, lip1 = 1.5
    var faceDist = 10.0         // lip -> top of the deck's face
    var deckH = 2.6, deckLen = 40.0
    var ramp2 = 5.0, lip2 = 1.0 // step-down kicker at the end of the deck
    var knuckleDist = 25.0, drop = 3.5
    var speed1 = 26.0, speed2 = 25.0
}

struct StepDownParams: Equatable {
    var width = 9.0
    var rampUp = 16.0           // gentle ride-up onto the deck
    var deckH = 1.8
    var deckLen = 10.0
    var ramp = 5.0, lip = 1.0
    var knuckleDist = 22.0
    var drop = 5.5
    var speed = 25.0
}

struct KickerParams: Equatable {
    var ramp = 5.0
    var lip = 1.3
    var width = 8.0
    var speed = 25.0
}

struct HalfpipeParams: Equatable {
    var length = 120.0
    var floorWidth = 10.0
    var wallHeight = 4.2
    var lipAngle = 82.0         // degrees at the coping
    var vert = 0.3              // straight (vert) extension at the top
    var entry = 18.0            // drop-in ramp length
    var exit = 26.0             // ramp back up to the snow
}

/// Quarterpipe, bank / side hit, berm, wallride: a wall rising toward `yaw`.
struct WallParams: Equatable {
    var length = 30.0           // along the wall
    var height = 3.5
    var lipAngle = 80.0
    var vert = 0.25
    var deck = 3.0              // flat top behind the coping
    var back = 6.0              // back slope to the snow
    var endFade = 6.0           // ramps at both ends

    static let quarterpipe = WallParams()
    static let bank = WallParams(length: 18, height: 1.6, lipAngle: 34, vert: 0, deck: 2, back: 4, endFade: 5)
    static let sideHit = WallParams(length: 14, height: 1.3, lipAngle: 38, vert: 0, deck: 1.5, back: 3, endFade: 4)
    static let berm = WallParams(length: 60, height: 3.0, lipAngle: 42, vert: 0, deck: 4, back: 8, endFade: 12)
    static let wallride = WallParams(length: 22, height: 3.0, lipAngle: 74, vert: 0.5, deck: 1, back: 3, endFade: 5)
}

struct SpineParams: Equatable {
    var length = 24.0           // along the ridge
    var height = 2.6
    var lipAngle = 60.0
    var endFade = 5.0
}

struct BowlParams: Equatable {
    var length = 34.0           // floor length along yaw
    var width = 22.0            // floor width
    var depth = 3.2
    var lipAngle = 78.0
    var vert = 0.2
    var cornerRadius = 9.0
    var exit = 24.0             // open downhill exit channel (0 = closed bowl)
}

struct BallParams: Equatable {
    var radius = 6.0
    var height = 4.0            // <= radius (height = radius: a full hemisphere)
    var fillet = 3.0            // concave blend into the snow
}

struct CliffParams: Equatable {
    var width = 14.0
    var drop = 4.0              // height of the face
    var faceAngle = 72.0
    var landingDrop = 4.0       // the landing keeps dropping this much...
    var landingLength = 16.0    // ...over this distance (steep = soft landings)
    var recoverySlope = 0.1     // runout climbs back to the run at this rise / run
    var skirt = 9.0
}

struct PillowParams: Equatable {
    var count = 4
    var spacing = 9.0
    var stepDrop = 1.6
    var bump = 0.9
    var width = 12.0
    var skirt = 7.0
    var recoverySlope = 0.1
}

struct GullyParams: Equatable {
    var length = 120.0
    var width = 16.0
    var depth = 3.2
    var meander = 4.0           // centre-line swing (m)
    var meanderLength = 60.0
    var fade = 14.0
}

struct RollerParams: Equatable {
    var count = 5
    var amplitude = 1.1
    var wavelength = 16.0
    var halfWidth = 6.0
}

struct MogulParams: Equatable {
    var length = 50.0
    var width = 18.0
    var amplitude = 0.7
    var spacing = 5.5
}

/// Rail shapes, in the feature's frame (along = forward from the start along
/// yaw, heights above the base surface + `RailParams.baseHeight`).
enum RailShape: Equatable {
    case straight(length: Double)
    case down(length: Double, drop: Double)
    /// Flat, then down.
    case kinked(flat: Double, down: Double, drop: Double)
    case downFlatDown(down1: Double, flat: Double, down2: Double, drop1: Double, drop2: Double)
    /// Arc up and over (`rise` at the middle).
    case rainbow(length: Double, rise: Double)
    /// Curved in plan: a circular arc, + degrees curve right (toward +x when
    /// heading downhill). Optional drop along it.
    case cRail(radius: Double, degrees: Double, drop: Double)
    /// Two opposite arcs.
    case sRail(radius: Double, degrees: Double, drop: Double)
    /// Long straight rail (e.g. across a gap / ditch: combine with a cliff,
    /// gully or a dug feature underneath).
    case gapRail(length: Double)
    /// Rises out of the snow (ride onto the low end) up to `endHeight`.
    case poleJam(length: Double, endHeight: Double)
    /// Straight in plan with height knots (along, h) — legacy profiled rails.
    case profile([LinePoint])
    /// Anything: (along, across, h) points in the feature frame.
    case custom([Vec3])
}

struct RailParams: Equatable {
    var shape: RailShape
    var style: RailStyle = .rail
    var height = 0.6            // height of the start above the base surface (ignored by poleJam / profile / custom)
    var width: Double? = nil
    /// Extra height under the whole rail (e.g. it starts on a deck).
    var baseHeight = 0.0
    var speed = 20.0
}

/// What a feature is.
enum FeatureShape: Equatable {
    case table(JumpSize)
    case tableCustom(TableParams)
    case gap(GapParams)
    case stepUp(StepUpParams)
    case stepDown(StepDownParams)
    case kicker(KickerParams)
    /// Yawed kicker that throws you sideways (yaw = launch direction, ±20-30°).
    case hip(KickerParams)
    case halfpipe(HalfpipeParams)
    case quarterpipe(WallParams)
    case bank(WallParams)
    case sideHit(WallParams)
    case berm(WallParams)
    case wallride(WallParams)
    case spine(SpineParams)
    case bowl(BowlParams)
    case ball(BallParams)
    case cliff(CliffParams)
    case pillows(PillowParams)
    case gully(GullyParams)
    case rollers(RollerParams)
    case moguls(MogulParams)
    case rail(RailParams)
    /// Legacy Aurora berm (piecewise, against the run edge: side -1 / +1).
    case legacyBerm(side: Double, length: Double, height: Double)
}

struct FeatureSpec: Equatable {
    var id: String
    var name: String
    var x: Double
    var z: Double
    /// Degrees; the direction you're heading when you hit it (0 = downhill).
    var yaw: Double = 0
    var shape: FeatureShape
    var routes: [String] = []
    /// Recommended entry speed (m/s); defaults per shape.
    var entrySpeed: Double? = nil
    /// Override for where you ride in from (respawns / bots / banners).
    var approach: LinePoint? = nil
    /// Trail-relative placement (mountains): when set, `x`, `z` and `yaw` are
    /// computed from the trail (its centreline at `at` metres, `offset` across,
    /// `yaw` relative to the trail's direction) and the values above are ignored.
    var on: TrailRef? = nil
}

extension FeatureSpec {
    /// A feature placed on a trail (see `TrailRef`).
    init(id: String, name: String, on: TrailRef, shape: FeatureShape, routes: [String] = [],
         entrySpeed: Double? = nil, approach: LinePoint? = nil) {
        self.init(id: id, name: name, x: 0, z: 0, yaw: 0, shape: shape, routes: routes, entrySpeed: entrySpeed,
                  approach: approach, on: on)
    }
}

struct ParkSpec {
    var name: String
    var halfWidth = 36.0
    var startZ = 0.0
    var finishZ: Double
    /// Absolute pitch knots (degrees). Empty = constant 15°.
    var pitch: [PitchKnot] = []
    var features: [FeatureSpec] = []
    var props: [Prop] = []
    var routes: [Route] = []
    /// Slope frame angle (degrees). Leave at 15: the renderer tilts by it.
    var frameAngle = 15.0
    /// The mountain the park is built on (natural terrain, trails, trees). nil =
    /// the plain run (pitch profile only).
    var mountain: MountainSpec? = nil
}

// MARK: - Compiler

extension Course {
    init(spec: ParkSpec) {
        let frame = rad(spec.frameAngle)
        let pitch = PitchProfile(frameAngle: frame, knots: spec.pitch)
        var b = ParkBuilder()
        var shapes: [TerrainShape] = []
        var railSpecs: [(rail: Rail, fromBuilder: Bool)] = []
        var approaches: [String: LinePoint] = [:]
        let onMountain = spec.mountain != nil

        // Mountains: trail centrelines first (trail-relative placement needs them).
        let trailGeo = spec.mountain.map { MountainField.buildTrails($0) } ?? []
        var axisOf: [String: Double] = [:]      // feature id -> riding direction (radians)
        var features: [FeatureSpec] = []
        for var f in spec.features {
            if let on = f.on, let t = trailGeo.first(where: { $0.id == on.trail }) {
                let p = t.point(at: on.at, offset: on.offset)
                let h = t.heading(at: on.at)
                f.x = p.x
                f.z = p.z
                f.yaw = deg(h) + on.yaw
                axisOf[f.id] = h
            }
            features.append(f)
        }

        for f in features {
            let yaw = rad(f.yaw)
            let line = ParkLine(routeID: f.routes.first)
            let routes = f.routes
            let sn = sin(yaw), cs = cos(yaw)
            func world(_ s: Double, _ t: Double) -> (x: Double, z: Double) { (f.x + s * sn + t * cs, f.z - s * cs + t * sn) }
            func addShape(_ kind: TerrainKind, _ g: TerrainShape.Geometry, speed: Double, x: Double? = nil, z: Double? = nil) {
                var s = TerrainShape(kind: kind, id: f.id, name: f.name, x: x ?? f.x, z: z ?? f.z, yaw: yaw, geometry: g,
                                     routes: routes, entrySpeed: f.entrySpeed ?? speed)
                if let a = f.approach {
                    s.approachPoint = (a.x, a.z)
                } else if onMountain {
                    let p = s.point(s: s.localBounds.sLo - 10, t: 0)
                    s.approachPoint = (clamp(p.x, -spec.halfWidth + 3, spec.halfWidth - 3), p.z)
                } else {
                    let p = s.point(s: s.localBounds.sLo - 10, t: 0)
                    s.approachPoint = (clamp(p.x, -spec.halfWidth + 3, spec.halfWidth - 3), max(s.maxZ, min(p.z, spec.startZ)))
                }
                shapes.append(s)
                approaches[f.id] = LinePoint(x: s.approach.x, z: s.approach.z)
            }
            func wall(_ p: WallParams) -> WallGeom {
                WallGeom(length: p.length, wall: TransitionProfile(height: p.height, lipAngleDegrees: p.lipAngle, vert: p.vert),
                         deck: p.deck, back: p.back, endFade: p.endFade)
            }
            switch f.shape {
            case .table(let size):
                let p = size.params
                b.table(f.name, line: line, x: f.x, zStart: f.z, ramp: p.ramp, lip: p.lip, width: p.width, deck: p.deck,
                        drop: p.drop, speed: f.entrySpeed ?? p.speed, id: f.id, routes: routes, yaw: yaw)
            case .tableCustom(let p):
                b.table(f.name, line: line, x: f.x, zStart: f.z, ramp: p.ramp, lip: p.lip, width: p.width, deck: p.deck,
                        drop: p.drop, speed: f.entrySpeed ?? p.speed, id: f.id, routes: routes, yaw: yaw)
            case .gap(let p):
                b.gap(f.name, line: line, x: f.x, zStart: f.z, ramp: p.ramp, lip: p.lip, width: p.width,
                      knuckleDist: p.knuckleDist, knuckleH: p.knuckleH, drop: p.drop, speed: f.entrySpeed ?? p.speed,
                      id: f.id, routes: routes, yaw: yaw)
            case .stepUp(let p):
                b.stepUpDown(x: f.x, zStart: f.z, line: line, width: p.width, ramp1: p.ramp1, lip1: p.lip1,
                             faceDist: p.faceDist, deckH: p.deckH, deckLen: p.deckLen, ramp2: p.ramp2, lip2: p.lip2,
                             knuckleDist: p.knuckleDist, drop: p.drop, speed1: f.entrySpeed ?? p.speed1, speed2: p.speed2,
                             names: (f.name, f.name == "Step-Up" ? "Step-Down" : f.name + " Step-Down"), id: f.id, routes: routes,
                             yaw: yaw)
            case .stepDown(let p):
                b.stepDown(f.name, line: line, x: f.x, zStart: f.z, width: p.width, rampUp: p.rampUp, deckH: p.deckH,
                           deckLen: p.deckLen, ramp: p.ramp, lip: p.lip, knuckleDist: p.knuckleDist, drop: p.drop,
                           speed: f.entrySpeed ?? p.speed, id: f.id, routes: routes, yaw: yaw)
            case .kicker(let p):
                b.kicker(f.name, line: line, x: f.x, zStart: f.z, yaw: yaw, ramp: p.ramp, lip: p.lip, width: p.width,
                         speed: f.entrySpeed ?? p.speed, id: f.id, routes: routes, axisYaw: axisOf[f.id] ?? (onMountain ? yaw : 0))
            case .hip(let p):
                b.hip(f.name, line: line, x: f.x, zStart: f.z, yaw: yaw, ramp: p.ramp, lip: p.lip, width: p.width,
                      speed: f.entrySpeed ?? p.speed, id: f.id, routes: routes, axisYaw: axisOf[f.id] ?? 0)
            case .halfpipe(let p):
                let g = HalfpipeGeom(length: p.length, floorWidth: p.floorWidth,
                                     wall: TransitionProfile(height: p.wallHeight, lipAngleDegrees: p.lipAngle, vert: p.vert),
                                     entry: p.entry, exit: p.exit)
                addShape(.halfpipe, .halfpipe(g), speed: 15)
            case .quarterpipe(let p): addShape(.quarterpipe, .wall(wall(p)), speed: 15)
            case .bank(let p): addShape(.bank, .wall(wall(p)), speed: 16)
            case .sideHit(let p): addShape(.sideHit, .wall(wall(p)), speed: 16)
            case .berm(let p): addShape(.berm, .wall(wall(p)), speed: 18)
            case .wallride(let p): addShape(.wallride, .wall(wall(p)), speed: 16)
            case .spine(let p):
                let g = SpineGeom(length: p.length, wall: TransitionProfile(height: p.height, lipAngleDegrees: p.lipAngle),
                                  endFade: p.endFade)
                addShape(.spine, .spine(g), speed: 15)
            case .bowl(let p):
                let g = BowlGeom(length: p.length, width: p.width,
                                 wall: TransitionProfile(height: p.depth, lipAngleDegrees: p.lipAngle, vert: p.vert),
                                 cornerRadius: p.cornerRadius, exitLength: p.exit)
                addShape(.bowl, .bowl(g), speed: 14)
            case .ball(let p):
                addShape(.ball, .ball(BallGeom(radius: p.radius, height: p.height, fillet: p.fillet)), speed: 14)
            case .cliff(let p):
                let fRun = p.drop / tan(rad(clamp(p.faceAngle, 30, 85)))
                let bottom = -(p.drop + p.landingDrop)
                let land = fRun + p.landingLength
                let rec = land + 4 + (-bottom) / max(0.03, p.recoverySlope)
                let prof = SmoothProfile([(-1, 0), (0, 0), (fRun, -p.drop), (land, bottom), (rec, 0), (rec + 1, 0)])
                let g = ProfileGeom(profile: prof, halfWidth: p.width / 2, skirt: max(p.skirt, -bottom * 1.6))
                addShape(.cliff, .profile(g), speed: 14)
            case .pillows(let p):
                var pts: [(s: Double, h: Double)] = [(-1, 0)]
                let sp = p.spacing
                for k in 0..<max(1, p.count) {
                    let b0 = -Double(k) * p.stepDrop
                    let s0 = Double(k) * sp
                    pts += [(s0, b0), (s0 + 0.4 * sp, b0 + p.bump), (s0 + 0.72 * sp, b0 + p.bump * 0.55)]
                }
                let n = Double(max(1, p.count))
                let bottom = -n * p.stepDrop - 1.0
                pts.append((n * sp + 1, -n * p.stepDrop))
                pts.append((n * sp + 11, bottom))
                let rec = n * sp + 15 + (-bottom) / max(0.03, p.recoverySlope)
                pts.append((rec, 0))
                pts.append((rec + 1, 0))
                let g = ProfileGeom(profile: SmoothProfile(pts), halfWidth: p.width / 2, skirt: max(p.skirt, -bottom * 1.6))
                addShape(.pillows, .profile(g), speed: 13)
            case .gully(let p):
                let g = GullyGeom(length: p.length, width: p.width, depth: p.depth, meanderAmplitude: p.meander,
                                  meanderLength: p.meanderLength, fade: p.fade)
                addShape(.gully, .gully(g), speed: 16)
            case .moguls(let p):
                addShape(.moguls, .moguls(MogulGeom(length: p.length, width: p.width, amplitude: p.amplitude, spacing: p.spacing)),
                         speed: 12)
            case .rollers(let p):
                b.rollers(f.name, line: line, x: f.x, zStart: f.z, count: p.count, amplitude: p.amplitude,
                          wavelength: p.wavelength, halfWidth: p.halfWidth, speed: f.entrySpeed ?? 22, yaw: yaw,
                          id: f.id, routes: routes)
            case .legacyBerm(let side, let length, let height):
                b.berm(f.name, line: line, side: side, innerX: f.x, zTop: f.z, length: length, height: height,
                       speed: f.entrySpeed ?? 24, id: f.id, routes: routes)
            case .rail(let p):
                var local: [Vec3] = []      // (along, across, h)
                let h0 = p.height
                switch p.shape {
                case .straight(let L), .gapRail(let L):
                    local = [Vec3(0, 0, h0), Vec3(L, 0, h0)]
                case .down(let L, let d):
                    local = [Vec3(0, 0, h0), Vec3(L, 0, h0 - d)]
                case .kinked(let fl, let dn, let d):
                    local = [Vec3(0, 0, h0), Vec3(fl, 0, h0), Vec3(fl + dn, 0, h0 - d)]
                case .downFlatDown(let d1, let fl, let d2, let dr1, let dr2):
                    local = [Vec3(0, 0, h0), Vec3(d1, 0, h0 - dr1), Vec3(d1 + fl, 0, h0 - dr1),
                             Vec3(d1 + fl + d2, 0, h0 - dr1 - dr2)]
                case .rainbow(let L, let rise):
                    let n = max(8, Int(L / 0.6))
                    for i in 0...n {
                        let u = Double(i) / Double(n)
                        local.append(Vec3(L * u, 0, h0 + rise * sin(Double.pi * u)))
                    }
                case .cRail(let r, let degs, let d):
                    let a = RailPath.arc(radius: r, degrees: degs, height: h0)
                    let L = a.last.map { _ in abs(rad(degs)) * r } ?? 1
                    var acc = 0.0
                    for (i, q) in a.enumerated() {
                        if i > 0 { acc += hypot(q.s - a[i - 1].s, q.t - a[i - 1].t) }
                        local.append(Vec3(q.s, q.t, h0 - d * acc / max(L, 1e-6)))
                    }
                case .sRail(let r, let degs, let d):
                    let a = RailPath.arc(radius: r, degrees: degs, height: h0)
                    guard let end = a.last else { break }
                    // Second arc: mirrored, continuing from the end heading.
                    let th = rad(degs)
                    let sn2 = sin(th), cs2 = cos(th)
                    let b2 = RailPath.arc(radius: r, degrees: -degs, height: h0)
                    var pts = a.map { (s: $0.s, t: $0.t) }
                    for q in b2.dropFirst() {
                        // Rotate (s, t) by the first arc's heading change: s' = s cos - t sin... (t is right)
                        pts.append((end.s + q.s * cs2 - q.t * sn2, end.t + q.s * sn2 + q.t * cs2))
                    }
                    var total = 0.0
                    for i in 1..<pts.count { total += hypot(pts[i].s - pts[i - 1].s, pts[i].t - pts[i - 1].t) }
                    var acc = 0.0
                    for (i, q) in pts.enumerated() {
                        if i > 0 { acc += hypot(q.s - pts[i - 1].s, q.t - pts[i - 1].t) }
                        local.append(Vec3(q.s, q.t, h0 - d * acc / max(total, 1e-6)))
                    }
                case .poleJam(let L, let top):
                    local = [Vec3(0, 0, 0.12), Vec3(L * 0.55, 0, top * 0.75), Vec3(L, 0, top)]
                case .profile(let knots):
                    local = knots.map { Vec3($0.x, 0, $0.z) }
                case .custom(let pts):
                    local = pts.map { Vec3($0.x, $0.y, $0.z) }
                }
                let pts = local.map { q -> Vec3 in
                    let w = world(q.x, q.y)
                    return Vec3(w.x, q.z + p.baseHeight, w.z)
                }
                let r = Rail(points: pts, width: p.width, style: p.style, name: f.name, id: f.id, line: line,
                             routes: routes, entrySpeed: f.entrySpeed ?? p.speed)
                railSpecs.append((r, false))
                approaches[f.id] = LinePoint(x: pts[0].x, z: pts[0].z)
            }
            if approaches[f.id] == nil { approaches[f.id] = LinePoint(x: f.x, z: f.z) }
        }

        // Mountain: bake the natural terrain and the groomed trails, then grade a
        // flat pad under every feature so it rides as designed on any slope.
        var mountain: MountainField?
        if let ms = spec.mountain {
            var m = MountainField.bake(spec: ms, pitch: pitch, frameAngle: frame,
                                       minX: -(spec.halfWidth + 45), maxX: spec.halfWidth + 45,
                                       minZ: spec.finishZ - 135, maxZ: spec.startZ + 55)
            m.applyPads(Course.featurePads(mounds: b.mounds, kickers: b.kickers, shapes: shapes,
                                           rails: b.rails + railSpecs.map(\.rail)), pitch: pitch)
            mountain = m
        }
        func natural(_ x: Double, _ z: Double) -> Double { pitch.height(atZ: z) + (mountain?.macro(x: x, z: z).h ?? 0) }

        // Rails: lift onto the base surface, subdividing long segments so they
        // follow pitch changes (and the mountain's pads).
        func lift(_ r: Rail) -> Rail {
            guard !pitch.isFlat || mountain != nil else { return r }
            var out: [Vec3] = []
            for i in r.points.indices {
                let p = r.points[i]
                if i > 0 {
                    let q = r.points[i - 1]
                    let n = Int(((p - q).length / 3).rounded(.down))
                    if n > 0 {
                        for k in 1...n {
                            let u = Double(k) / Double(n + 1)
                            let m = q + (p - q) * u
                            out.append(Vec3(m.x, m.y + natural(m.x, m.z), m.z))
                        }
                    }
                }
                out.append(Vec3(p.x, p.y + natural(p.x, p.z), p.z))
            }
            var r2 = Rail(points: out, width: r.width, style: r.style, name: r.name, id: r.id, line: r.line,
                          routes: r.routes, entrySpeed: r.entrySpeed)
            r2.width = r.width
            return r2
        }
        let rails = (b.rails + railSpecs.map(\.rail)).map(lift)

        // Routes -> guides.
        var guides: [LineGuide] = []
        for r in spec.routes {
            var pts = r.path
            if pts.isEmpty, !r.trails.isEmpty, let m = mountain {
                pts = m.routePath(r.trails)
            }
            if pts.isEmpty {
                let ap = r.features.compactMap { approaches[$0] }.sorted { $0.z > $1.z }
                if let f = ap.first { pts.append(LinePoint(x: f.x, z: spec.startZ)) }
                pts += ap
                if let l = ap.last { pts.append(LinePoint(x: l.x, z: spec.finishZ - 20)) }
            }
            guides.append(LineGuide(line: ParkLine(routeID: r.id), points: pts, routeID: r.id))
        }

        self.init(name: spec.name, slopeAngle: frame, halfWidth: spec.halfWidth, startZ: spec.startZ,
                  finishZ: spec.finishZ, kickers: b.kickers, rails: rails, mounds: b.mounds, shapes: shapes,
                  pitch: spec.pitch, guides: guides, routes: spec.routes,
                  props: spec.props + (mountain?.treeProps(halfWidth: spec.halfWidth) ?? []), mountain: mountain)
    }
}

// MARK: - Validation

extension ParkSpec {
    /// Authoring problems: duplicate ids, unknown route features, things outside
    /// the run, overlapping footprints, pitch changes that are too sudden.
    /// Empty = good. (Rails crossing terrain are allowed.)
    func validate() -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for f in features {
            if f.id.isEmpty { out.append("feature '\(f.name)' has no id") }
            if seen.contains(f.id) { out.append("duplicate id '\(f.id)'") }
            seen.insert(f.id)
        }
        for r in routes {
            for fid in r.features where !seen.contains(fid) { out.append("route '\(r.id)' references unknown '\(fid)'") }
        }
        let k = pitch.sorted { $0.z > $1.z }
        if k.count >= 2 {
            for i in 0..<(k.count - 1) {
                let rate = abs(k[i + 1].degrees - k[i].degrees) / max(k[i].z - k[i + 1].z, 1e-6)
                // Convex (getting steeper) rollovers throw fast riders into the air.
                let limit = k[i + 1].degrees > k[i].degrees ? 0.3 : 0.6
                if rate > limit {
                    out.append(String(format: "pitch %.0f° -> %.0f° between z %.0f and %.0f is too sudden (%.2f°/m, max %.1f)",
                                      k[i].degrees, k[i + 1].degrees, k[i].z, k[i + 1].z, rate, limit))
                }
            }
        }
        let course = Course(spec: self)
        // Footprints.
        let feats = course.featureLines
        for f in feats {
            // Walls and the legacy edge berms may lean on the run's edge banks.
            let edgeOK = (f.source == .shape && [.berm, .quarterpipe, .bank, .sideHit, .wallride].contains(f.terrain ?? .ball))
                || (f.source == .mound && course.mounds[f.index].kind == .berm)
            let inside = edgeOK ? abs(f.x) < halfWidth : (f.minX > -halfWidth - 0.5 && f.maxX < halfWidth + 0.5)
            if !inside { out.append("'\(f.id)' (\(f.name)) sits outside the run (x \(Int(f.minX))...\(Int(f.maxX)))") }
            if f.maxZ > startZ + 1 || f.minZ < finishZ - 150 { out.append("'\(f.id)' outside the run's length") }
        }
        // Overlaps between different features (rails excepted; a feature's own pieces excepted).
        let solid = feats.filter { $0.source != .rail }
        for i in solid.indices {
            for j in solid.indices where j > i {
                let a = solid[i], b = solid[j]
                let baseA = a.id.split(separator: ".").first.map(String.init) ?? a.id
                let baseB = b.id.split(separator: ".").first.map(String.init) ?? b.id
                if baseA == baseB && !baseA.isEmpty { continue }
                if a.source == .kicker && b.source == .kicker { continue }
                let ox = min(a.maxX, b.maxX) - max(a.minX, b.minX)
                let oz = min(a.maxZ, b.maxZ) - max(a.minZ, b.minZ)
                if ox > 1 && oz > 1 {
                    // Bounding boxes overlap; check the actual snow.
                    var clash = false
                    var x = max(a.minX, b.minX)
                    while x < min(a.maxX, b.maxX) && !clash {
                        var z = max(a.minZ, b.minZ)
                        while z < min(a.maxZ, b.maxZ) && !clash {
                            if let fa = course.featureContribution(a, x: x, z: z), let fb = course.featureContribution(b, x: x, z: z),
                               abs(fa) > 0.05 && abs(fb) > 0.05 { clash = true }
                            z += 1
                        }
                        x += 1
                    }
                    if clash { out.append("'\(a.id)' and '\(b.id)' overlap") }
                }
            }
        }
        return out
    }
}

extension Course {
    /// The footprints graded flat under features on a mountain: every mound
    /// (table family, rollers), free-standing kicker (+ its landing), analytic
    /// shape and rail, in their own frames.
    static func featurePads(mounds: [Mound], kickers: [Kicker], shapes: [TerrainShape], rails: [Rail]) -> [MountainField.Pad] {
        var pads: [MountainField.Pad] = []
        for m in mounds {
            let r = m.sRange, w = m.halfWidth + m.skirt
            pads.append(MountainField.Pad(x: m.x, z: m.z, yaw: m.yaw, sLo: r.lo - 2, sHi: r.hi, tLo: -w, tHi: w))
        }
        for k in kickers where !k.sculpted {
            let w = k.width / 2 + 1.5
            pads.append(MountainField.Pad(x: k.x, z: k.zStart, yaw: k.yaw, sLo: -4, sHi: k.length + 28, tLo: -w, tHi: w))
        }
        for s in shapes {
            let b = s.localBounds
            pads.append(MountainField.Pad(x: s.x, z: s.z, yaw: s.yaw, sLo: b.sLo, sHi: b.sHi, tLo: b.tLo, tHi: b.tHi))
        }
        for r in rails {
            let h0 = r.heading(at: 0)
            let sn = sin(h0), cs = cos(h0)
            var sl = 0.0, sh = 0.0, tl = 0.0, th = 0.0
            for p in r.points {
                let dx = p.x - r.start.x, dz = p.z - r.start.z
                let s = dx * sn - dz * cs, t = dx * cs + dz * sn
                sl = min(sl, s); sh = max(sh, s); tl = min(tl, t); th = max(th, t)
            }
            let w = r.width / 2 + 1.5
            pads.append(MountainField.Pad(x: r.start.x, z: r.start.z, yaw: h0, sLo: sl - 4, sHi: sh + 3, tLo: tl - w, tHi: th + w))
        }
        return pads
    }

    /// Height a single feature contributes at (x, z) (nil if unknown).
    func featureContribution(_ f: FeatureLine, x: Double, z: Double) -> Double? {
        switch f.source {
        case .shape: return shapes[f.index].height(x: x, z: z)
        case .mound: return mounds[f.index].height(x: x, z: z)
        case .kicker:
            if let h = kickers[f.index].height(atX: x, z: z) { return h }
            // The table family: the kicker's sculpted mound.
            let k = kickers[f.index]
            if k.sculpted, let m = mounds.first(where: { !k.id.isEmpty && $0.id == k.id.split(separator: ".").first.map(String.init) }) {
                return m.height(x: x, z: z)
            }
            return 0
        case .rail: return nil
        }
    }
}
