import Foundation

// Terrain primitives for the slope frame (see Course.swift for the frame).
//
// The riding surface is a height field  y = ground(x, z):
//
//     ground = base(z) + max( Σ mounds + Σ shapes ,  kicker ramps )
//
//  * base(z)   — the run's macro steepness (PitchProfile): absolute pitch knots
//                converted to a height offset in the 15° slope frame.
//  * mounds    — the legacy piecewise-linear "table family" profiles (tables, gap,
//                step-up / step-down, rollers, the old berms). Kept bit-for-bit so
//                the tuned kicker landings stay tuned.
//  * shapes    — analytic, smooth (C1) terrain: halfpipe, quarterpipe / banks /
//                berms / wallrides, spine, bowl, ball, cliffs, pillows, gullies,
//                moguls. Every shape returns its height *and* its gradient, so
//                normals are exact even on 85° pipe lips.
//  * kickers   — free-standing or sculpted ramps; max'd with the snow.
//
// Shapes and mounds are relative to the base surface and simply add up, so a
// ball dropped into a bowl, or rollers in a gully, combine without seams.

// MARK: - Small math helpers

@inline(__always) func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    guard e1 > e0 else { return x >= e1 ? 1 : 0 }
    let t = clamp((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)
}

/// d/dx of `smoothstep(e0, e1, x)`.
@inline(__always) func smoothstepSlope(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    guard e1 > e0, x > e0, x < e1 else { return 0 }
    let t = (x - e0) / (e1 - e0)
    return 6 * t * (1 - t) / (e1 - e0)
}

/// Height + slope pair along one axis.
struct HSlope {
    var h: Double
    var d: Double
    static let zero = HSlope(h: 0, d: 0)
}

/// Height and gradient in a shape's local frame (s forward, t right).
struct LocalSample {
    var h: Double
    var hs: Double
    var ht: Double
    static let zero = LocalSample(h: 0, hs: 0, ht: 0)
}

// MARK: - Run pitch

/// Absolute pitch of the run (degrees, e.g. 8 cruisy, 28 steep, 4 flats) at z.
struct PitchKnot: Equatable {
    var z: Double
    var degrees: Double
}

/// The run's macro steepness. Pitch is linearly interpolated between knots (z
/// descending) and held beyond the ends. Converted to a height offset relative
/// to the tilted slope frame: a section at pitch p drops tan(p - frame) metres
/// per metre downhill (negative = flatter than the frame, the ground rises in
/// the frame). base(firstKnot.z) = 0. No knots = the plain frame plane.
struct PitchProfile {
    let frameAngle: Double
    let knots: [PitchKnot]
    private let rel: [Double]       // relative angle (radians) at each knot
    private let baseAt: [Double]    // base height at each knot

    init(frameAngle: Double, knots: [PitchKnot]) {
        self.frameAngle = frameAngle
        let k = knots.sorted { $0.z > $1.z }
        self.knots = k
        rel = k.map { clamp(rad($0.degrees) - frameAngle, -rad(70), rad(70)) }
        var b: [Double] = []
        for i in k.indices {
            if i == 0 { b.append(0); continue }
            b.append(b[i - 1] - PitchProfile.drop(rel[i - 1], rel[i], k[i - 1].z - k[i].z, u: k[i - 1].z - k[i].z))
        }
        baseAt = b
    }

    var isFlat: Bool { rel.allSatisfy { abs($0) < 1e-9 } }

    /// ∫0^u tan(a + (b - a) u'/L) du'
    private static func drop(_ a: Double, _ b: Double, _ L: Double, u: Double) -> Double {
        guard L > 1e-9 else { return 0 }
        let k = (b - a) / L
        if abs(k) < 1e-9 { return tan(a) * u }
        return (log(cos(a)) - log(cos(a + k * u))) / k
    }

    /// Absolute pitch (degrees) at z.
    func pitchDegrees(atZ z: Double) -> Double { deg(relAngle(atZ: z) + frameAngle) }

    func relAngle(atZ z: Double) -> Double {
        guard let first = knots.first, let last = knots.last else { return 0 }
        if z >= first.z { return rel[0] }
        if z <= last.z { return rel[rel.count - 1] }
        for i in 0..<(knots.count - 1) where z <= knots[i].z && z >= knots[i + 1].z {
            let L = knots[i].z - knots[i + 1].z
            return L > 1e-9 ? lerp(rel[i], rel[i + 1], (knots[i].z - z) / L) : rel[i + 1]
        }
        return rel[rel.count - 1]
    }

    /// d(base)/dz: + = the ground drops going downhill (steeper than the frame).
    func slope(atZ z: Double) -> Double { tan(relAngle(atZ: z)) }

    func height(atZ z: Double) -> Double {
        guard let first = knots.first, let last = knots.last else { return 0 }
        if z >= first.z { return (z - first.z) * tan(rel[0]) }
        if z <= last.z { return baseAt[baseAt.count - 1] - (last.z - z) * tan(rel[rel.count - 1]) }
        for i in 0..<(knots.count - 1) where z <= knots[i].z && z >= knots[i + 1].z {
            return baseAt[i] - PitchProfile.drop(rel[i], rel[i + 1], knots[i].z - knots[i + 1].z, u: knots[i].z - z)
        }
        return baseAt[baseAt.count - 1]
    }
}

// MARK: - Transition (the curve of a ramp / pipe wall)

/// Cross-section of a wall: a circular arc of `radius` from flat up to `lipAngle`,
/// then straight at that angle for `vert` metres more height (vert extension),
/// then flat. `d` is the horizontal distance from the toe into the wall.
struct TransitionProfile: Equatable {
    var radius: Double
    var lipAngle: Double        // radians, capped at 86°
    var vert: Double

    init(radius: Double, lipAngle: Double, vert: Double = 0) {
        self.radius = max(0.3, radius)
        self.lipAngle = clamp(lipAngle, rad(5), rad(86))
        self.vert = max(0, vert)
    }

    /// A wall `height` tall with the given lip angle and vert extension.
    init(height: Double, lipAngleDegrees: Double, vert: Double = 0) {
        let a = clamp(rad(lipAngleDegrees), rad(5), rad(86))
        let v = clamp(vert, 0, max(0, height - 0.3))
        self.init(radius: (height - v) / (1 - cos(a)), lipAngle: a, vert: v)
    }

    var arcRun: Double { radius * sin(lipAngle) }
    var arcRise: Double { radius * (1 - cos(lipAngle)) }
    var vertRun: Double { vert / tan(lipAngle) }
    var height: Double { arcRise + vert }
    /// Horizontal footprint from toe to coping.
    var run: Double { arcRun + vertRun }

    func eval(_ d: Double) -> HSlope {
        if d <= 0 { return .zero }
        if d < arcRun {
            let q = sqrt(max(radius * radius - d * d, 1e-12))
            return HSlope(h: radius - q, d: d / q)
        }
        if d < run {
            return HSlope(h: arcRise + (d - arcRun) * tan(lipAngle), d: tan(lipAngle))
        }
        return HSlope(h: height, d: 0)
    }
}

// MARK: - Smooth profile (monotone cubic through knots)

/// C1 curve through (s, h) knots (Fritsch–Carlson monotone cubic): no overshoot,
/// flat at both ends, constant beyond them. Used for cliffs, pillows, drops.
struct SmoothProfile: Equatable {
    let s: [Double]
    let h: [Double]
    let m: [Double]

    init(_ pts: [(s: Double, h: Double)]) {
        var p = pts.sorted { $0.s < $1.s }
        // Drop knots closer than 1 cm.
        var q: [(s: Double, h: Double)] = []
        for k in p where q.last.map({ k.s - $0.s > 0.01 }) ?? true { q.append(k) }
        p = q
        s = p.map(\.s)
        h = p.map(\.h)
        let n = p.count
        var m = [Double](repeating: 0, count: n)
        if n >= 3 {
            var delta = [Double](repeating: 0, count: n - 1)
            for i in 0..<(n - 1) { delta[i] = (h[i + 1] - h[i]) / (s[i + 1] - s[i]) }
            for i in 1..<(n - 1) {
                let d0 = delta[i - 1], d1 = delta[i]
                if d0 * d1 <= 0 { m[i] = 0; continue }
                let h0 = s[i] - s[i - 1], h1 = s[i + 1] - s[i]
                let w1 = 2 * h1 + h0, w2 = h1 + 2 * h0
                m[i] = (w1 + w2) / (w1 / d0 + w2 / d1)
            }
        }
        self.m = m
    }

    var range: (lo: Double, hi: Double) { (s.first ?? 0, s.last ?? 0) }

    func eval(_ x: Double) -> HSlope {
        guard let first = s.first, let last = s.last else { return .zero }
        if x <= first { return HSlope(h: h[0], d: 0) }
        if x >= last { return HSlope(h: h[h.count - 1], d: 0) }
        // Binary search the segment.
        var lo = 0, hi = s.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if s[mid] <= x { lo = mid } else { hi = mid }
        }
        let dx = s[hi] - s[lo]
        let t = (x - s[lo]) / dx
        let t2 = t * t, t3 = t2 * t
        let h00 = 2 * t3 - 3 * t2 + 1, h10 = t3 - 2 * t2 + t, h01 = -2 * t3 + 3 * t2, h11 = t3 - t2
        let v = h00 * h[lo] + h10 * dx * m[lo] + h01 * h[hi] + h11 * dx * m[hi]
        let d00 = 6 * t2 - 6 * t, d10 = 3 * t2 - 4 * t + 1, d01 = -6 * t2 + 6 * t, d11 = 3 * t2 - 2 * t
        let d = (d00 * h[lo] + d01 * h[hi]) / dx + d10 * m[lo] + d11 * m[hi]
        return HSlope(h: v, d: d)
    }

    /// Steepest slope magnitude (sampled), for validation / docs.
    var maxSlope: Double {
        guard let a = s.first, let b = s.last, b > a else { return 0 }
        var best = 0.0
        var x = a
        while x <= b { best = max(best, abs(eval(x).d)); x += 0.05 }
        return best
    }
}

// MARK: - Shape geometries (all in local s / t, metres)

/// Halfpipe dug into the snow: s along the pipe (0 = top of the drop-in ramp),
/// t across. Flat bottom `floorWidth`, a wall each side, decks flush with the
/// surrounding snow. The floor ramps down from the snow over `entry` metres and
/// back up over `exit` metres.
struct HalfpipeGeom: Equatable {
    var length: Double
    var floorWidth: Double
    var wall: TransitionProfile
    var entry: Double
    var exit: Double

    var halfSpan: Double { floorWidth / 2 + wall.run + 0.02 }

    private func depthFactor(_ s: Double) -> HSlope {
        let a = smoothstep(0, entry, s), da = smoothstepSlope(0, entry, s)
        let b = 1 - smoothstep(length - exit, length, s), db = -smoothstepSlope(length - exit, length, s)
        return HSlope(h: a * b, d: da * b + a * db)
    }

    func eval(_ s: Double, _ t: Double) -> LocalSample {
        guard s > 0, s < length, abs(t) < halfSpan else { return .zero }
        let e = depthFactor(s)
        let w = wall.eval(abs(t) - floorWidth / 2)
        let base = -wall.height + w.h
        return LocalSample(h: e.h * base, hs: e.d * base, ht: e.h * w.d * (t < 0 ? -1 : 1))
    }
}

/// A built-up wall: quarterpipe, bank, berm, side hit, wallride. s runs into the
/// wall (it rises toward +s), t along it (centred, |t| <= length / 2). Toe at
/// s = 0, coping at s = wall.run, then a flat deck and a back slope to the snow.
/// Both ends fade over `endFade` metres so you can ride onto it from the side.
struct WallGeom: Equatable {
    var length: Double
    var wall: TransitionProfile
    var deck: Double
    var back: Double
    var endFade: Double

    var depth: Double { wall.run + deck + max(back, 0.5) }

    func profile(_ s: Double) -> HSlope {
        if s <= 0 { return .zero }
        if s < wall.run { return wall.eval(s) }
        let H = wall.height
        let u = s - wall.run - deck
        if u <= 0 { return HSlope(h: H, d: 0) }
        let b = max(back, 0.5)
        return HSlope(h: H * (1 - smoothstep(0, b, u)), d: -H * smoothstepSlope(0, b, u))
    }

    func eval(_ s: Double, _ t: Double) -> LocalSample {
        let half = length / 2
        guard s > 0, s < depth, abs(t) < half else { return .zero }
        let f = smoothstep(0, endFade, half - abs(t))
        let df = -smoothstepSlope(0, endFade, half - abs(t)) * (t < 0 ? -1 : 1)
        let p = profile(s)
        return LocalSample(h: f * p.h, hs: f * p.d, ht: df * p.h)
    }
}

/// Spine: two transitions back to back meeting at a coping ridge (s = 0). s runs
/// across the ridge (you ride up at s < 0, over, and down at s > 0), t along it.
struct SpineGeom: Equatable {
    var length: Double
    var wall: TransitionProfile
    var endFade: Double

    func eval(_ s: Double, _ t: Double) -> LocalSample {
        let half = length / 2, run = wall.run
        guard abs(s) < run, abs(t) < half else { return .zero }
        let f = smoothstep(0, endFade, half - abs(t))
        let df = -smoothstepSlope(0, endFade, half - abs(t)) * (t < 0 ? -1 : 1)
        let l = wall.eval(s + run), r = wall.eval(run - s)
        let p = l.h <= r.h ? HSlope(h: l.h, d: l.d) : HSlope(h: r.h, d: -r.d)
        return LocalSample(h: f * p.h, hs: f * p.d, ht: df * p.h)
    }
}

/// Bowl dug into the snow: a rounded-rectangle flat floor (s along its axis,
/// centred; t across) with transitions all round. With `exitLength` > 0 the
/// downhill (+s) end opens into a channel that rises back to the snow, so you
/// can ride out; 0 = closed (air out over the wall).
struct BowlGeom: Equatable {
    var length: Double
    var width: Double
    var wall: TransitionProfile
    var cornerRadius: Double
    var exitLength: Double

    var sRange: (lo: Double, hi: Double) {
        (-(length / 2 + wall.run + 0.02), exitLength > 0 ? length / 2 + exitLength : length / 2 + wall.run + 0.02)
    }
    var halfSpan: Double { width / 2 + wall.run + 0.02 }

    func eval(_ s: Double, _ t: Double) -> LocalSample {
        let r = sRange
        guard s > r.lo, s < r.hi, abs(t) < halfSpan else { return .zero }
        let hl = length / 2, hw = width / 2
        let rc = clamp(cornerRadius, 0.01, min(hl, hw))
        let sgT: Double = t < 0 ? -1 : 1
        let qx = abs(t) - (hw - rc)
        let qy: Double, dqy: Double
        if exitLength > 0 { qy = -s - (hl - rc); dqy = -1 } else { qy = abs(s) - (hl - rc); dqy = s < 0 ? -1 : 1 }
        let ax = max(qx, 0), ay = max(qy, 0)
        let outside = sqrt(ax * ax + ay * ay)
        let d = outside + min(max(qx, qy), 0) - rc
        var dds = 0.0, ddt = 0.0
        if outside > 1e-9 {
            ddt = ax / outside * sgT
            dds = ay / outside * dqy
        } else if qx > qy {
            ddt = sgT
        } else {
            dds = dqy
        }
        let w = wall.eval(d)
        let base = -wall.height + w.h
        var e = 1.0, de = 0.0
        if exitLength > 0 {
            e = 1 - smoothstep(hl, hl + exitLength, s)
            de = -smoothstepSlope(hl, hl + exitLength, s)
        }
        return LocalSample(h: e * base, hs: de * base + e * w.d * dds, ht: e * w.d * ddt)
    }
}

/// Ball: a spherical cap (`radius`, `height` <= radius above the snow) with a
/// concave `fillet` blending it into the snow so you can ride straight onto it.
/// Centred on the origin; round, so yaw doesn't matter.
struct BallGeom: Equatable {
    var radius: Double
    var height: Double
    var fillet: Double
    let y0: Double          // sphere centre height
    let rc: Double          // fillet centre radius (outer edge of the shape)
    let rt: Double          // sphere / fillet tangent radius

    init(radius: Double, height: Double, fillet: Double) {
        let R = max(0.5, radius)
        let H = clamp(height, 0.2, R)
        let f = max(0.3, fillet)
        self.radius = R
        self.height = H
        self.fillet = f
        y0 = H - R
        let c = sqrt(max((R + f) * (R + f) - (f - y0) * (f - y0), 1e-9))
        rc = c
        rt = R * c / (R + f)
    }

    func evalR(_ r: Double) -> HSlope {
        if r >= rc { return .zero }
        if r < rt {
            let q = sqrt(max(radius * radius - r * r, 1e-12))
            return HSlope(h: y0 + q, d: -r / q)
        }
        let u = rc - r
        let q = sqrt(max(fillet * fillet - u * u, 1e-12))
        return HSlope(h: fillet - q, d: -u / q)
    }

    func eval(_ s: Double, _ t: Double) -> LocalSample {
        let r = sqrt(s * s + t * t)
        guard r < rc else { return .zero }
        let p = evalR(r)
        guard r > 1e-9 else { return LocalSample(h: p.h, hs: 0, ht: 0) }
        return LocalSample(h: p.h, hs: p.d * s / r, ht: p.d * t / r)
    }
}

/// A smooth profile along s with full height across `halfWidth` and a smooth
/// fade over `skirt` either side. Cliffs, pillow lines and drops.
struct ProfileGeom: Equatable {
    var profile: SmoothProfile
    var halfWidth: Double
    var skirt: Double

    func eval(_ s: Double, _ t: Double) -> LocalSample {
        let r = profile.range
        let a = abs(t)
        guard s > r.lo, s < r.hi, a < halfWidth + skirt else { return .zero }
        let f = 1 - smoothstep(halfWidth, halfWidth + skirt, a)
        let df = -smoothstepSlope(halfWidth, halfWidth + skirt, a) * (t < 0 ? -1 : 1)
        let p = profile.eval(s)
        return LocalSample(h: f * p.h, hs: f * p.d, ht: df * p.h)
    }
}

/// Gully / natural pipe: a U-shaped channel dug along s (0...length), with an
/// optional meander of its centre line, fading in and out over `fade` metres.
struct GullyGeom: Equatable {
    var length: Double
    var width: Double
    var depth: Double
    var meanderAmplitude: Double
    var meanderLength: Double
    var fade: Double

    func eval(_ s: Double, _ t: Double) -> LocalSample {
        guard s > 0, s < length else { return .zero }
        let w2 = width / 2
        let k = meanderLength > 0 ? 2 * Double.pi / meanderLength : 0
        let c = meanderAmplitude * sin(k * s)
        let dc = meanderAmplitude * k * cos(k * s)
        let u = (t - c) / w2
        guard abs(u) < 1 else { return .zero }
        let cu = cos(Double.pi * u / 2)
        let g = -depth * cu * cu
        let dgdu = depth * Double.pi / 2 * sin(Double.pi * u)
        let a = smoothstep(0, fade, s), da = smoothstepSlope(0, fade, s)
        let b = 1 - smoothstep(length - fade, length, s), db = -smoothstepSlope(length - fade, length, s)
        let e = a * b, de = da * b + a * db
        return LocalSample(h: e * g, hs: de * g + e * dgdu * (-dc / w2), ht: e * dgdu / w2)
    }
}

/// Mogul field: staggered bumps (an egg crate that never dips below the snow)
/// over s 0...length, t centred within ±width/2, faded at the edges.
struct MogulGeom: Equatable {
    var length: Double
    var width: Double
    var amplitude: Double
    var spacing: Double

    func eval(_ s: Double, _ t: Double) -> LocalSample {
        let w2 = width / 2
        guard s > 0, s < length, abs(t) < w2 else { return .zero }
        let k = 2 * Double.pi / spacing
        let fs = smoothstep(0, spacing, s) * (1 - smoothstep(length - spacing, length, s))
        let dfs = smoothstepSlope(0, spacing, s) * (1 - smoothstep(length - spacing, length, s))
            - smoothstep(0, spacing, s) * smoothstepSlope(length - spacing, length, s)
        let at = abs(t)
        let ft = 1 - smoothstep(w2 - spacing, w2, at)
        let dft = -smoothstepSlope(w2 - spacing, w2, at) * (t < 0 ? -1 : 1)
        let cs = cos(k * s), ct = cos(k * t)
        let bump = amplitude * 0.5 * (1 + cs * ct)
        let dbs = -amplitude * 0.5 * k * sin(k * s) * ct
        let dbt = -amplitude * 0.5 * k * cs * sin(k * t)
        return LocalSample(h: fs * ft * bump, hs: dfs * ft * bump + fs * ft * dbs, ht: fs * dft * bump + fs * ft * dbt)
    }
}

// MARK: - Shapes

/// What a terrain shape is (names it, tells the renderer how to dress it, and
/// tells the sim how launches off it behave).
enum TerrainKind: String, CaseIterable {
    case halfpipe, quarterpipe, bank, berm, sideHit, wallride, spine, bowl, ball, cliff, pillows, gully, moguls, drop

    /// Launches off the lip get the vert assist (velocity squared up so pipe airs
    /// come back down into the transition instead of onto the deck).
    var vertAssist: Bool { self == .halfpipe || self == .quarterpipe || self == .bowl }
    /// Big launches off it can open the slow-mo toss window.
    var bigAir: Bool { self != .moguls && self != .gully && self != .berm }
    /// Drops: going off the edge is the feature.
    var isDrop: Bool { self == .cliff || self == .pillows || self == .drop }
}

struct TerrainShape {
    enum Geometry {
        case halfpipe(HalfpipeGeom)
        case wall(WallGeom)
        case spine(SpineGeom)
        case bowl(BowlGeom)
        case ball(BallGeom)
        case profile(ProfileGeom)
        case gully(GullyGeom)
        case moguls(MogulGeom)
    }

    var kind: TerrainKind
    var id: String
    var name: String
    var x: Double
    var z: Double
    var yaw: Double
    var geometry: Geometry
    /// Routes it belongs to (ids) and the speed it's designed to be ridden at.
    var routes: [String] = []
    var entrySpeed: Double = 18
    /// Where you ride into it from (respawns, bots, banners). Defaults to the
    /// uphill-centre of its footprint.
    var approachPoint: (x: Double, z: Double)?
    private(set) var minX = 0.0, maxX = 0.0, minZ = 0.0, maxZ = 0.0
    private let sn: Double, cs: Double

    var approach: (x: Double, z: Double) { approachPoint ?? ((minX + maxX) / 2, maxZ) }

    init(kind: TerrainKind, id: String, name: String, x: Double, z: Double, yaw: Double, geometry: Geometry,
         routes: [String] = [], entrySpeed: Double = 18, approach: (x: Double, z: Double)? = nil) {
        self.routes = routes
        self.entrySpeed = entrySpeed
        self.approachPoint = approach
        self.kind = kind
        self.id = id
        self.name = name
        self.x = x
        self.z = z
        self.yaw = yaw
        self.geometry = geometry
        sn = sin(yaw)
        cs = cos(yaw)
        let b = localBounds
        var xs: [Double] = [], zs: [Double] = []
        for s in [b.sLo, b.sHi] {
            for t in [b.tLo, b.tHi] {
                let p = point(s: s, t: t)
                xs.append(p.x)
                zs.append(p.z)
            }
        }
        minX = xs.min()! - 0.05
        maxX = xs.max()! + 0.05
        minZ = zs.min()! - 0.05
        maxZ = zs.max()! + 0.05
    }

    /// Local extent (s along yaw's forward, t to its right).
    var localBounds: (sLo: Double, sHi: Double, tLo: Double, tHi: Double) {
        switch geometry {
        case .halfpipe(let g): return (0, g.length, -g.halfSpan, g.halfSpan)
        case .wall(let g): return (0, g.depth, -g.length / 2, g.length / 2)
        case .spine(let g): return (-g.wall.run, g.wall.run, -g.length / 2, g.length / 2)
        case .bowl(let g): let r = g.sRange; return (r.lo, r.hi, -g.halfSpan, g.halfSpan)
        case .ball(let g): return (-g.rc, g.rc, -g.rc, g.rc)
        case .profile(let g):
            let r = g.profile.range
            return (r.lo, r.hi, -(g.halfWidth + g.skirt), g.halfWidth + g.skirt)
        case .gully(let g):
            let w = g.width / 2 + abs(g.meanderAmplitude)
            return (0, g.length, -w, w)
        case .moguls(let g): return (0, g.length, -g.width / 2, g.width / 2)
        }
    }

    func local(x px: Double, z pz: Double) -> (s: Double, t: Double) {
        let dx = px - x, dz = pz - z
        return (dx * sn - dz * cs, dx * cs + dz * sn)
    }

    func point(s: Double, t: Double) -> (x: Double, z: Double) {
        (x + s * sn + t * cs, z - s * cs + t * sn)
    }

    func evalLocal(_ s: Double, _ t: Double) -> LocalSample {
        switch geometry {
        case .halfpipe(let g): return g.eval(s, t)
        case .wall(let g): return g.eval(s, t)
        case .spine(let g): return g.eval(s, t)
        case .bowl(let g): return g.eval(s, t)
        case .ball(let g): return g.eval(s, t)
        case .profile(let g): return g.eval(s, t)
        case .gully(let g): return g.eval(s, t)
        case .moguls(let g): return g.eval(s, t)
        }
    }

    /// Height (relative to the base surface) and world gradient (dh/dx, dh/dz).
    func eval(x px: Double, z pz: Double) -> (h: Double, hx: Double, hz: Double) {
        guard px > minX, px < maxX, pz > minZ, pz < maxZ else { return (0, 0, 0) }
        let l = local(x: px, z: pz)
        let e = evalLocal(l.s, l.t)
        return (e.h, e.hs * sn + e.ht * cs, -e.hs * cs + e.ht * sn)
    }

    func height(x px: Double, z pz: Double) -> Double { eval(x: px, z: pz).h }

    /// Height of the highest point (above the base), for validation / props.
    var topHeight: Double {
        switch geometry {
        case .wall(let g): return g.wall.height
        case .spine(let g): return g.wall.height
        case .ball(let g): return g.height
        case .moguls(let g): return g.amplitude
        case .profile(let g): return g.profile.h.max() ?? 0
        default: return 0
        }
    }

    /// Deepest point (below the base), for validation.
    var bottomDepth: Double {
        switch geometry {
        case .halfpipe(let g): return g.wall.height
        case .bowl(let g): return g.wall.height
        case .gully(let g): return g.depth
        case .profile(let g): return -(g.profile.h.min() ?? 0)
        default: return 0
        }
    }

    /// Lines (in local s and t) where the surface changes character: toes,
    /// copings, deck edges. A renderer sampling this shape should put mesh rows /
    /// columns on these (they're exact for yaw 0 / ±90°) and sample densely
    /// between `detail` spacing.
    var keyLines: (s: [Double], t: [Double]) {
        switch geometry {
        case .halfpipe(let g):
            let f = g.floorWidth / 2
            return ([0, g.entry, g.length - g.exit, g.length], [-f - g.wall.run, -f - g.wall.arcRun, -f, f, f + g.wall.arcRun, f + g.wall.run])
        case .wall(let g):
            let h = g.length / 2
            return ([0, g.wall.arcRun, g.wall.run, g.wall.run + g.deck, g.depth], [-h, -h + g.endFade, h - g.endFade, h])
        case .spine(let g):
            let h = g.length / 2, r = g.wall.run
            return ([-r, -g.wall.vertRun, 0, g.wall.vertRun, r], [-h, -h + g.endFade, h - g.endFade, h])
        case .bowl(let g):
            let hl = g.length / 2, hw = g.width / 2
            return ([-hl - g.wall.run, -hl, hl, g.sRange.hi], [-hw - g.wall.run, -hw, hw, hw + g.wall.run])
        case .ball(let g): return ([-g.rc, -g.rt, 0, g.rt, g.rc], [-g.rc, -g.rt, 0, g.rt, g.rc])
        case .profile(let g):
            return (g.profile.s, [-(g.halfWidth + g.skirt), -g.halfWidth, g.halfWidth, g.halfWidth + g.skirt])
        case .gully(let g): return ([0, g.fade, g.length - g.fade, g.length], [])
        case .moguls(let g): return ([0, g.length], [-g.width / 2, g.width / 2])
        }
    }

    /// Suggested mesh spacing (m) for this shape's curvy bits.
    var detail: Double {
        switch geometry {
        case .halfpipe(let g): return clamp(g.wall.radius / 10, 0.2, 0.6)
        case .wall(let g): return clamp(g.wall.radius / 10, 0.2, 0.6)
        case .spine(let g): return clamp(g.wall.radius / 10, 0.2, 0.6)
        case .bowl(let g): return clamp(g.wall.radius / 10, 0.2, 0.6)
        case .ball(let g): return clamp(min(g.radius, g.fillet) / 8, 0.2, 0.6)
        case .profile: return 0.35
        case .gully(let g): return clamp(g.width / 24, 0.3, 1.0)
        case .moguls(let g): return clamp(g.spacing / 10, 0.25, 0.6)
        }
    }
}

// MARK: - Spatial hash

/// Uniform grid over item bounding boxes. `items(x:z:)` returns the indices of
/// everything whose box contains the cell (a few per query even with hundreds
/// of features in the park).
struct SpatialGrid {
    let cell: Double
    let minX: Double
    let minZ: Double
    let nx: Int
    let nz: Int
    private(set) var cells: [[Int]]
    private static let empty: [Int] = []

    init(boxes: [(minX: Double, maxX: Double, minZ: Double, maxZ: Double)], cell: Double = 8) {
        self.cell = cell
        let lx = boxes.map(\.minX).min() ?? 0, hx = boxes.map(\.maxX).max() ?? 0
        let lz = boxes.map(\.minZ).min() ?? 0, hz = boxes.map(\.maxZ).max() ?? 0
        minX = lx - cell
        minZ = lz - cell
        nx = max(1, Int(((hx - lx) / cell).rounded(.up)) + 2)
        nz = max(1, Int(((hz - lz) / cell).rounded(.up)) + 2)
        var c = [[Int]](repeating: [], count: nx * nz)
        for (i, b) in boxes.enumerated() {
            let i0 = max(0, Int(((b.minX - minX) / cell).rounded(.down)))
            let i1 = min(nx - 1, Int(((b.maxX - minX) / cell).rounded(.down)))
            let j0 = max(0, Int(((b.minZ - minZ) / cell).rounded(.down)))
            let j1 = min(nz - 1, Int(((b.maxZ - minZ) / cell).rounded(.down)))
            guard i0 <= i1, j0 <= j1 else { continue }
            for j in j0...j1 {
                for ii in i0...i1 { c[j * nx + ii].append(i) }
            }
        }
        cells = c
    }

    @inline(__always) func items(x: Double, z: Double) -> [Int] {
        let i = Int(((x - minX) / cell).rounded(.down))
        let j = Int(((z - minZ) / cell).rounded(.down))
        guard i >= 0, i < nx, j >= 0, j < nz else { return SpatialGrid.empty }
        return cells[j * nx + i]
    }

    /// Everything overlapping a rectangle (deduplicated, ascending).
    func items(minX x0: Double, maxX x1: Double, minZ z0: Double, maxZ z1: Double) -> [Int] {
        let i0 = max(0, Int(((x0 - minX) / cell).rounded(.down)))
        let i1 = min(nx - 1, Int(((x1 - minX) / cell).rounded(.down)))
        let j0 = max(0, Int(((z0 - minZ) / cell).rounded(.down)))
        let j1 = min(nz - 1, Int(((z1 - minZ) / cell).rounded(.down)))
        guard i0 <= i1, j0 <= j1 else { return [] }
        var set = Set<Int>()
        for j in j0...j1 {
            for i in i0...i1 { set.formUnion(cells[j * nx + i]) }
        }
        return set.sorted()
    }
}
