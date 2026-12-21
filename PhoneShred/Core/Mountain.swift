import Foundation

// Mountains: big natural terrain under the park (see docs/PARK_AUTHORING.md,
// "Mountains & trails").
//
// A `MountainSpec` (on `ParkSpec.mountain`) describes the hill the park is built
// on, in the same slope frame as everything else (x across, z down the hill =
// -z, y up from the 15° frame plane):
//
//   natural  = pitch(z)                         the run's z-only pitch profile
//            + undulation + roughness           multi-octave gradient noise, per-zone amplitude
//            + landforms                        ridges, valleys, rolls, knolls, bowls, tilts
//   groomed  = trails                           centreline splines (any direction that keeps
//                                               going downhill) with a width: the snow is cut /
//                                               filled to a smooth, world-level cross-section
//                                               and blended into the natural snow over `edge`
//                                               metres (the trail's banks / sidewalls)
//   pads     = under every feature              the groomed snow is graded to a plane, so a
//                                               table on a winding trail keeps its designed
//                                               takeoff and landing pitch relative to the slope
//
// All of that is baked once (Course init) into a height grid with Catmull-Rom
// bicubic interpolation (C1: smooth heights and exact-enough gradients), so
// lookups cost the same anywhere (~50 ns). Features (mounds, shapes, kickers,
// rails) are stamped on top of it exactly as on the plain run.

// MARK: - Spec

/// Smooth multi-octave gradient noise: `amplitude` (m, roughly the peak) at
/// `wavelength` (m) for the first octave, each next octave half the wavelength
/// and `persistence` times the amplitude.
struct NoiseLayer: Equatable {
    var amplitude: Double
    var wavelength: Double
    var octaves = 3
    var persistence = 0.5
}

/// A region where the natural terrain is calmer or wilder: multipliers on the
/// mountain's undulation / roughness inside an ellipse, fading over `falloff`.
struct TerrainZone: Equatable {
    var x: Double
    var z: Double
    var radiusX: Double
    var radiusZ: Double
    var falloff = 60.0
    var undulation = 1.0
    var roughness = 1.0
}

/// Large natural shapes of the mountain (heights in metres relative to the
/// pitch profile; paths are smoothed through their points).
enum Landform: Equatable {
    /// A rounded crest along `path`, `height` tall, `width` metres from the crest
    /// to where it meets the slope.
    case ridge(path: [LinePoint], height: Double, width: Double)
    /// A rounded trough along `path` (a natural gully / drainage).
    case valley(path: [LinePoint], depth: Double, width: Double)
    /// A roll across the hill: rises over `up` metres on its uphill side, drops
    /// over `down` metres on its downhill side (short `down` = a rollover you can
    /// boost off).
    case roll(path: [LinePoint], height: Double, up: Double, down: Double)
    /// A round bump (negative height = a hollow).
    case knoll(x: Double, z: Double, radius: Double, height: Double)
    /// A wide, rounded depression in the mountain.
    case bowl(x: Double, z: Double, radiusX: Double, radiusZ: Double, depth: Double)
    /// The fall line swings: inside the box the ground also falls away across
    /// the hill at `degrees` (+ = falling toward +x, so the fall line turns
    /// toward +x). Fades over `blend` m. Keep blend >= half the box's width.
    case tilt(minX: Double, maxX: Double, minZ: Double, maxZ: Double, degrees: Double, blend: Double)
}

enum TrailKind: String, CaseIterable {
    /// A groomed run (default 28 m wide, 9 m banks).
    case run
    /// A narrow, flatter traverse cut across the hill (default 10 m wide, 6 m banks).
    case catTrack
    /// A wide groomed lane for a park (default 40 m wide, 10 m banks).
    case park

    var defaultWidth: Double {
        switch self {
        case .run: return 28
        case .catTrack: return 10
        case .park: return 40
        }
    }
    var defaultEdge: Double {
        switch self {
        case .run: return 9
        case .catTrack: return 6
        case .park: return 10
        }
    }
    /// Where trails cross, the higher priority's snow wins.
    var priority: Int {
        switch self {
        case .catTrack: return 1
        case .run: return 2
        case .park: return 3
        }
    }
}

/// A trail centreline point (uphill first). `width` overrides the trail's width
/// from here (linearly interpolated between knots).
struct TrailKnot: Equatable {
    var x: Double
    var z: Double
    var width: Double?
    init(_ x: Double, _ z: Double, width: Double? = nil) {
        self.x = x
        self.z = z
        self.width = width
    }
}

struct TrailSpec: Equatable {
    var id: String
    var name: String
    var kind: TrailKind = .run
    /// Centreline knots, uphill first. A centripetal Catmull-Rom spline runs
    /// through them. Keep z going down (or level: a 90° traverse is fine).
    var knots: [TrailKnot]
    var width: Double? = nil
    var edge: Double? = nil
    /// Grooming window (m): the trail's long profile is the natural snow averaged
    /// over about this distance (rolls longer than ~2x it survive).
    var smoothing = 40.0
    /// The groomed trail never gets flatter than this (world degrees), so it
    /// always keeps going downhill (cat tracks: 2 to 3).
    var minGrade = 2.0
    /// Cross bank (degrees, + = right side higher). 0 = level across.
    var bank = 0.0
    /// Splits off this trail at its first knot (the knot snaps onto it).
    var from: String? = nil
    /// Merges into this trail at its last knot (the knot snaps onto it).
    var into: String? = nil
    var color: RGBColor? = nil
}

/// Trail-relative placement of a feature (see `FeatureSpec.on`).
struct TrailRef: Equatable {
    var trail: String
    /// Metres along the trail's centreline from its start.
    var at: Double
    /// Metres across, + = right of the direction of travel.
    var offset = 0.0
    /// Degrees relative to the trail's direction (hips: ±20 to 30).
    var yaw = 0.0
    init(_ trail: String, at: Double, offset: Double = 0, yaw: Double = 0) {
        self.trail = trail
        self.at = at
        self.offset = offset
        self.yaw = yaw
    }
}

/// Trees (pine props) scattered in an ellipse, kept off the trails.
struct TreeZone: Equatable {
    var x: Double
    var z: Double
    var radiusX: Double
    var radiusZ: Double
    /// Mean spacing (m) between trees.
    var spacing = 9.0
    /// Metres kept clear beyond a trail's groomed banks.
    var clearance = 3.0
}

struct MountainSpec: Equatable {
    var seed: UInt64 = 1
    var undulation = NoiseLayer(amplitude: 2.5, wavelength: 140, octaves: 3)
    var roughness = NoiseLayer(amplitude: 0.35, wavelength: 11, octaves: 2)
    var zones: [TerrainZone] = []
    var landforms: [Landform] = []
    var trails: [TrailSpec] = []
    var trees: [TreeZone] = []
    /// Bake grid spacing (m). 1.5 holds 9 m trail banks smoothly.
    var cellSize = 1.5
    /// Metres over which a feature's graded pad blends back into the trail.
    var padBlend = 10.0
}

// MARK: - Noise

/// 2D gradient (Perlin) noise, deterministic from a seed. Output roughly -1...1.
struct GradientNoise {
    private let perm: [Int]
    private static let gx: [Double] = (0..<16).map { cos(Double($0) * .pi / 8) }
    private static let gz: [Double] = (0..<16).map { sin(Double($0) * .pi / 8) }

    init(seed: UInt64) {
        var rng = SeededRandom(seed: seed)
        var p = Array(0..<256)
        for i in stride(from: 255, to: 0, by: -1) {
            let j = Int(rng.next() % UInt64(i + 1))
            p.swapAt(i, j)
        }
        perm = p + p
    }

    @inline(__always) private func grad(_ h: Int, _ x: Double, _ z: Double) -> Double {
        let k = h & 15
        return GradientNoise.gx[k] * x + GradientNoise.gz[k] * z
    }

    func value(_ x: Double, _ z: Double) -> Double {
        let fx = x.rounded(.down), fz = z.rounded(.down)
        let xi = Int(fx) & 255, zi = Int(fz) & 255
        let tx = x - fx, tz = z - fz
        let u = tx * tx * tx * (tx * (tx * 6 - 15) + 10)
        let v = tz * tz * tz * (tz * (tz * 6 - 15) + 10)
        let a = perm[xi] + zi, b = perm[xi + 1] + zi
        let n00 = grad(perm[a], tx, tz), n01 = grad(perm[a + 1], tx, tz - 1)
        let n10 = grad(perm[b], tx - 1, tz), n11 = grad(perm[b + 1], tx - 1, tz - 1)
        let nx0 = n00 + (n10 - n00) * u, nx1 = n01 + (n11 - n01) * u
        return (nx0 + (nx1 - nx0) * v) * 1.41
    }

    /// fBm of `layer` at (x, z): amplitude-scaled, octave offsets decorrelate.
    func fbm(_ layer: NoiseLayer, _ x: Double, _ z: Double) -> Double {
        guard layer.amplitude != 0, layer.wavelength > 0 else { return 0 }
        var f = 1 / layer.wavelength, a = 1.0, sum = 0.0, norm = 0.0
        for o in 0..<max(1, layer.octaves) {
            let off = Double(o) * 37.17
            sum += a * value(x * f + off, z * f - off * 0.61)
            norm += a
            a *= layer.persistence
            f *= 2
        }
        return layer.amplitude * sum / max(norm, 1e-9)
    }
}

// MARK: - Splines / polylines

enum SplinePath {
    /// Centripetal Catmull-Rom through `pts`, resampled every `step` metres of
    /// arc length (first and last points exact). Returns the samples and, for
    /// each, the fractional knot index it came from (for interpolating per-knot
    /// values such as width).
    static func resample(_ pts: [(x: Double, z: Double)], step: Double) -> (pts: [(x: Double, z: Double)], knot: [Double]) {
        guard pts.count >= 2 else { return (pts, pts.map { _ in 0 }) }
        // Dense evaluation.
        var dense: [(x: Double, z: Double, k: Double)] = []
        let n = pts.count
        func P(_ i: Int) -> (x: Double, z: Double) {
            if i < 0 { return (2 * pts[0].x - pts[1].x, 2 * pts[0].z - pts[1].z) }
            if i >= n { return (2 * pts[n - 1].x - pts[n - 2].x, 2 * pts[n - 1].z - pts[n - 2].z) }
            return pts[i]
        }
        for i in 0..<(n - 1) {
            let p0 = P(i - 1), p1 = P(i), p2 = P(i + 1), p3 = P(i + 2)
            func tj(_ a: (x: Double, z: Double), _ b: (x: Double, z: Double)) -> Double {
                max(pow(hypot(b.x - a.x, b.z - a.z), 0.5), 1e-4)
            }
            let t0 = 0.0, t1 = t0 + tj(p0, p1), t2 = t1 + tj(p1, p2), t3 = t2 + tj(p2, p3)
            let segLen = hypot(p2.x - p1.x, p2.z - p1.z)
            let m = max(4, Int((segLen / 0.5).rounded(.up)))
            for k in 0..<m {
                let u = Double(k) / Double(m)
                let t = t1 + (t2 - t1) * u
                func mix(_ a: (x: Double, z: Double), _ b: (x: Double, z: Double), _ ta: Double, _ tb: Double) -> (x: Double, z: Double) {
                    let w = (t - ta) / (tb - ta)
                    return (a.x + (b.x - a.x) * w, a.z + (b.z - a.z) * w)
                }
                let a1 = mix(p0, p1, t0, t1), a2 = mix(p1, p2, t1, t2), a3 = mix(p2, p3, t2, t3)
                let b1 = mix(a1, a2, t0, t2), b2 = mix(a2, a3, t1, t3)
                let c = mix(b1, b2, t1, t2)
                dense.append((c.x, c.z, Double(i) + u))
            }
        }
        dense.append((pts[n - 1].x, pts[n - 1].z, Double(n - 1)))
        var cum = [0.0]
        for i in 1..<dense.count { cum.append(cum[i - 1] + hypot(dense[i].x - dense[i - 1].x, dense[i].z - dense[i - 1].z)) }
        let total = cum[cum.count - 1]
        let count = max(1, Int((total / step).rounded()))
        var out: [(x: Double, z: Double)] = []
        var knot: [Double] = []
        var j = 0
        for i in 0...count {
            let s = total * Double(i) / Double(count)
            while j < cum.count - 2 && cum[j + 1] < s { j += 1 }
            let span = cum[j + 1] - cum[j]
            let u = span > 1e-12 ? clamp((s - cum[j]) / span, 0, 1) : 0
            out.append((dense[j].x + (dense[j + 1].x - dense[j].x) * u, dense[j].z + (dense[j + 1].z - dense[j].z) * u))
            knot.append(dense[j].k + (dense[j + 1].k - dense[j].k) * u)
        }
        return (out, knot)
    }
}

/// Closest point on a polyline (plan), with signed lateral distance.
struct PolylineProjection {
    /// Arc length of the closest point, clamped to 0...length.
    var s: Double
    /// Arc length extended past the ends along the end segments' directions
    /// (< 0 before the start, > length past the end).
    var along: Double
    /// Signed distance across, + = right of the direction of travel.
    var offset: Double
    /// Plan distance to the closest point.
    var dist: Double
}

// MARK: - Trails (runtime)

/// A compiled trail: the centreline sampled every `step` metres, its width, the
/// groomed long profile and its direction. Coordinates are the slope frame.
struct Trail {
    let id: String
    let name: String
    let kind: TrailKind
    let index: Int
    let edge: Double
    let bank: Double
    let priority: Int
    let color: RGBColor?
    let smoothing: Double
    let minGrade: Double
    /// Trail it splits off / merges into (indices), and where on that trail.
    var from: Int?
    var into: Int?
    var fromS = 0.0
    var intoS = 0.0
    let step: Double
    private(set) var xs: [Double]
    private(set) var zs: [Double]
    private(set) var cum: [Double]
    /// Plan heading per sample (radians, 0 = -z, + = toward +x).
    private(set) var headings: [Double]
    /// Half the groomed width per sample.
    private(set) var halfWidths: [Double]
    /// Groomed centreline height per sample (absolute, frame y, pitch included).
    var profile: [Double] = []
    private var grid: SpatialGrid
    let maxHalf: Double
    /// Bounding box of the trail's whole influence (groomed + banks + 30 m).
    let minX: Double, maxX: Double, minZ: Double, maxZ: Double

    static let reach = 30.0

    init(spec: TrailSpec, index: Int, points: [(x: Double, z: Double)], step: Double = 2) {
        id = spec.id
        name = spec.name
        kind = spec.kind
        self.index = index
        edge = max(1, spec.edge ?? spec.kind.defaultEdge)
        bank = spec.bank
        priority = spec.kind.priority
        color = spec.color
        smoothing = spec.smoothing
        minGrade = spec.minGrade
        self.step = step
        let width = spec.width ?? spec.kind.defaultWidth
        let knotWidths = spec.knots.map { $0.width ?? width }
        let r = SplinePath.resample(points, step: step)
        var xs: [Double] = [], zs: [Double] = [], hw: [Double] = []
        for (i, p) in r.pts.enumerated() {
            xs.append(p.x)
            zs.append(p.z)
            let k = clamp(r.knot[i], 0, Double(max(0, knotWidths.count - 1)))
            let k0 = Int(k.rounded(.down)), k1 = min(knotWidths.count - 1, k0 + 1)
            hw.append(max(1.5, lerp(knotWidths[k0], knotWidths[k1], k - Double(k0)) / 2))
        }
        if xs.count < 2 { xs.append(xs[0]); zs.append(zs[0] - 1); hw.append(hw[0]) }
        var cum = [0.0]
        for i in 1..<xs.count { cum.append(cum[i - 1] + hypot(xs[i] - xs[i - 1], zs[i] - zs[i - 1])) }
        var hd: [Double] = []
        for i in xs.indices {
            let a = max(0, i - 1), b = min(xs.count - 1, i + 1)
            hd.append(atan2(xs[b] - xs[a], -(zs[b] - zs[a])))
        }
        self.xs = xs
        self.zs = zs
        self.cum = cum
        headings = hd
        halfWidths = hw
        let mh = hw.max() ?? 10
        maxHalf = mh
        let pad = mh + max(1, spec.edge ?? spec.kind.defaultEdge) + Trail.reach
        var boxes: [(minX: Double, maxX: Double, minZ: Double, maxZ: Double)] = []
        for i in 0..<(xs.count - 1) {
            boxes.append((min(xs[i], xs[i + 1]) - pad, max(xs[i], xs[i + 1]) + pad,
                          min(zs[i], zs[i + 1]) - pad, max(zs[i], zs[i + 1]) + pad))
        }
        grid = SpatialGrid(boxes: boxes, cell: 12)
        minX = (xs.min() ?? 0) - pad
        maxX = (xs.max() ?? 0) + pad
        minZ = (zs.min() ?? 0) - pad
        maxZ = (zs.max() ?? 0) + pad
    }

    var length: Double { cum[cum.count - 1] }
    var count: Int { xs.count }
    var start: (x: Double, z: Double) { (xs[0], zs[0]) }
    var end: (x: Double, z: Double) { (xs[xs.count - 1], zs[zs.count - 1]) }

    /// Segment index and fraction at arc length s (clamped to the trail).
    @inline(__always) func seg(_ s: Double) -> (i: Int, u: Double) {
        let sc = clamp(s, 0, length)
        let n = xs.count
        var i = min(n - 2, max(0, Int((sc / max(length, 1e-9) * Double(n - 1)).rounded(.down))))
        while i < n - 2 && cum[i + 1] < sc { i += 1 }
        while i > 0 && cum[i] > sc { i -= 1 }
        let span = cum[i + 1] - cum[i]
        return (i, span > 1e-12 ? clamp((sc - cum[i]) / span, 0, 1) : 0)
    }

    /// Arc length of sample i.
    func sampleS(_ i: Int) -> Double { cum[i] }
    func sample(_ i: Int) -> (x: Double, z: Double) { (xs[i], zs[i]) }

    /// Centreline point at arc length s (clamped).
    func point(at s: Double) -> (x: Double, z: Double) {
        let g = seg(s)
        return (xs[g.i] + (xs[g.i + 1] - xs[g.i]) * g.u, zs[g.i] + (zs[g.i + 1] - zs[g.i]) * g.u)
    }

    /// Plan heading (radians, 0 = straight down the frame, + = toward +x) at s.
    func heading(at s: Double) -> Double {
        let g = seg(s)
        let a = headings[g.i], b = headings[g.i + 1]
        return a + remainder(b - a, 2 * .pi) * g.u
    }

    func halfWidth(at s: Double) -> Double {
        let g = seg(s)
        return lerp(halfWidths[g.i], halfWidths[g.i + 1], g.u)
    }

    /// Point `offset` metres right of the centreline at s.
    func point(at s: Double, offset: Double) -> (x: Double, z: Double) {
        let p = point(at: s), h = heading(at: s)
        return (p.x + cos(h) * offset, p.z + sin(h) * offset)
    }

    /// Groomed centreline height (frame y) at s, extended linearly past the ends.
    func profileHeight(at s: Double) -> Double {
        guard profile.count == xs.count else { return 0 }
        if s < 0 {
            let d = (profile[1] - profile[0]) / max(cum[1], 1e-9)
            return profile[0] + d * s
        }
        if s > length {
            let n = profile.count
            let d = (profile[n - 1] - profile[n - 2]) / max(cum[n - 1] - cum[n - 2], 1e-9)
            return profile[n - 1] + d * (s - length)
        }
        let g = seg(s)
        return lerp(profile[g.i], profile[g.i + 1], g.u)
    }

    /// Curvature radius (m) of the centreline around s (∞ when straight).
    func radius(at s: Double, span: Double = 10) -> Double {
        let a = heading(at: s - span / 2), b = heading(at: s + span / 2)
        let d = abs(remainder(b - a, 2 * .pi))
        return d > 1e-6 ? span / d : .infinity
    }

    /// Closest point on the centreline. nil when (x, z) is beyond the trail's
    /// reach (groomed half width + banks + 30 m).
    func project(x px: Double, z pz: Double) -> PolylineProjection? {
        guard px >= minX, px <= maxX, pz >= minZ, pz <= maxZ else { return nil }
        let cand = grid.items(x: px, z: pz)
        guard !cand.isEmpty else { return nil }
        var bestD2 = Double.greatestFiniteMagnitude, bestI = 0, bestU = 0.0
        for i in cand {
            let ax = xs[i], az = zs[i]
            let ex = xs[i + 1] - ax, ez = zs[i + 1] - az
            let l2 = ex * ex + ez * ez
            var u = 0.0
            if l2 > 1e-12 { u = clamp(((px - ax) * ex + (pz - az) * ez) / l2, 0, 1) }
            let dx = px - (ax + ex * u), dz = pz - (az + ez * u)
            let d2 = dx * dx + dz * dz
            if d2 < bestD2 { bestD2 = d2; bestI = i; bestU = u }
        }
        let i = bestI
        let ex = xs[i + 1] - xs[i], ez = zs[i + 1] - zs[i]
        let l = max(hypot(ex, ez), 1e-9)
        let s = cum[i] + (cum[i + 1] - cum[i]) * bestU
        var along = s
        // Signed offset: right of travel = (-ez, ex) / l.
        var off = ((px - xs[i]) * (-ez) + (pz - zs[i]) * ex) / l
        if i == 0 && bestU <= 0 {
            along = ((px - xs[0]) * ex + (pz - zs[0]) * ez) / l
        } else if i == xs.count - 2 && bestU >= 1 {
            along = length + ((px - xs[i + 1]) * ex + (pz - zs[i + 1]) * ez) / l
            off = ((px - xs[i + 1]) * (-ez) + (pz - zs[i + 1]) * ex) / l
        }
        return PolylineProjection(s: s, along: along, offset: off, dist: sqrt(bestD2))
    }

    /// How much of the groomed trail is at a projection (1 on the trail, fading
    /// to 0 across its banks and past open ends).
    func groomWeight(_ p: PolylineProjection) -> Double {
        let hw = halfWidth(at: p.s)
        var w = 1 - smoothstep(hw, hw + edge, abs(p.offset))
        if p.along < 0 { w *= 1 - smoothstep(0, edge, -p.along) }
        if p.along > length { w *= 1 - smoothstep(0, edge, p.along - length) }
        return w
    }

    /// Groomed snow height (frame y) at a projection: the centreline profile,
    /// level across in world terms (so a traverse is a bench cut into the hill),
    /// plus the trail's bank.
    func groomedHeight(_ p: PolylineProjection, frameAngle: Double) -> Double {
        let h = heading(at: p.s)
        return profileHeight(at: p.along) + p.offset * (-sin(h) * tan(frameAngle) + tan(rad(bank)))
    }

    /// The centreline as plan points every `every` metres (for drawing).
    func polyline(every: Double = 4) -> [LinePoint] {
        var out: [LinePoint] = []
        var s = 0.0
        while s < length {
            let p = point(at: s)
            out.append(LinePoint(x: p.x, z: p.z))
            s += every
        }
        out.append(LinePoint(x: end.x, z: end.z))
        return out
    }
}

/// One trail near a point (see `Course.trailSamples`).
struct TrailSample {
    var trail: Int
    var id: String
    var s: Double
    var offset: Double
    /// Trail direction at s (radians, slope frame heading).
    var heading: Double
    var halfWidth: Double
    /// 1 on the groomed trail, fading across its banks to 0 at `Trail.reach` beyond.
    var membership: Double
    /// 1 on the groomed snow, 0 past its banks.
    var groom: Double
}

// MARK: - Baked height grid

/// Heights on a regular grid with Catmull-Rom bicubic interpolation (C1) and
/// its analytic gradient, plus a bilinear "groomed" channel.
struct BakedGrid {
    let x0: Double
    let z0: Double
    let cell: Double
    let nx: Int
    let nz: Int
    var h: [Float]
    var groom: [Float]
    private let inv: Double

    init(minX: Double, maxX: Double, minZ: Double, maxZ: Double, cell: Double) {
        self.cell = max(0.25, cell)
        x0 = minX
        z0 = minZ
        nx = max(4, Int(((maxX - minX) / self.cell).rounded(.up)) + 1)
        nz = max(4, Int(((maxZ - minZ) / self.cell).rounded(.up)) + 1)
        h = [Float](repeating: 0, count: nx * nz)
        groom = [Float](repeating: 0, count: nx * nz)
        inv = 1 / self.cell
    }

    @inline(__always) func x(_ i: Int) -> Double { x0 + Double(i) * cell }
    @inline(__always) func z(_ j: Int) -> Double { z0 + Double(j) * cell }

    /// Node index range covering [lo, hi] along x / z.
    func iRange(_ lo: Double, _ hi: Double) -> ClosedRange<Int>? {
        let a = max(0, Int(((lo - x0) * inv).rounded(.up))), b = min(nx - 1, Int(((hi - x0) * inv).rounded(.down)))
        return a <= b ? a...b : nil
    }
    func jRange(_ lo: Double, _ hi: Double) -> ClosedRange<Int>? {
        let a = max(0, Int(((lo - z0) * inv).rounded(.up))), b = min(nz - 1, Int(((hi - z0) * inv).rounded(.down)))
        return a <= b ? a...b : nil
    }

    @inline(__always) private static func weights(_ t: Double) -> (Double, Double, Double, Double) {
        let t2 = t * t, t3 = t2 * t
        return (0.5 * (-t + 2 * t2 - t3), 0.5 * (2 - 5 * t2 + 3 * t3), 0.5 * (t + 4 * t2 - 3 * t3), 0.5 * (t3 - t2))
    }
    @inline(__always) private static func dweights(_ t: Double) -> (Double, Double, Double, Double) {
        let t2 = t * t
        return (0.5 * (-1 + 4 * t - 3 * t2), 0.5 * (-10 * t + 9 * t2), 0.5 * (1 + 8 * t - 9 * t2), 0.5 * (3 * t2 - 2 * t))
    }

    @inline(__always) private func cellOf(_ v: Double, _ origin: Double, _ n: Int) -> (i: Int, t: Double) {
        guard v.isFinite else { return (0, 0) }
        let f = clamp((v - origin) * inv, 0, Double(n - 1))
        let i = min(n - 2, Int(f.rounded(.down)))
        return (i, f - Double(i))
    }

    /// Height and gradient (dh/dx, dh/dz). Clamped to the grid's edge outside it.
    @inline(__always) func sample(x: Double, z: Double) -> (h: Double, hx: Double, hz: Double) {
        let cx = cellOf(x, x0, nx), cz = cellOf(z, z0, nz)
        let wx = BakedGrid.weights(cx.t), dx = BakedGrid.dweights(cx.t)
        let wz = BakedGrid.weights(cz.t), dz = BakedGrid.dweights(cz.t)
        let i0 = max(0, cx.i - 1), i1 = cx.i, i2 = cx.i + 1, i3 = min(nx - 1, cx.i + 2)
        var v = 0.0, gx = 0.0, gz = 0.0
        @inline(__always) func row(_ j: Int) -> (Double, Double) {
            let b = j * nx
            let a0 = Double(h[b + i0]), a1 = Double(h[b + i1]), a2 = Double(h[b + i2]), a3 = Double(h[b + i3])
            return (wx.0 * a0 + wx.1 * a1 + wx.2 * a2 + wx.3 * a3, dx.0 * a0 + dx.1 * a1 + dx.2 * a2 + dx.3 * a3)
        }
        let j0 = max(0, cz.i - 1), j1 = cz.i, j2 = cz.i + 1, j3 = min(nz - 1, cz.i + 2)
        let r0 = row(j0), r1 = row(j1), r2 = row(j2), r3 = row(j3)
        v = wz.0 * r0.0 + wz.1 * r1.0 + wz.2 * r2.0 + wz.3 * r3.0
        gx = wz.0 * r0.1 + wz.1 * r1.1 + wz.2 * r2.1 + wz.3 * r3.1
        gz = dz.0 * r0.0 + dz.1 * r1.0 + dz.2 * r2.0 + dz.3 * r3.0
        return (v, gx * inv, gz * inv)
    }

    @inline(__always) func height(x: Double, z: Double) -> Double { sample(x: x, z: z).h }

    /// Groomed amount 0...1 (bilinear).
    func groomed(x: Double, z: Double) -> Double {
        let cx = cellOf(x, x0, nx), cz = cellOf(z, z0, nz)
        let b = cz.i * nx + cx.i
        let a = lerp(Double(groom[b]), Double(groom[b + 1]), cx.t)
        let c = lerp(Double(groom[b + nx]), Double(groom[b + nx + 1]), cx.t)
        return lerp(a, c, cz.t)
    }
}

// MARK: - The mountain (runtime)

/// The baked mountain a course sits on: natural terrain + groomed trails +
/// feature pads, relative to the course's pitch profile.
struct MountainField {
    let spec: MountainSpec
    private(set) var trails: [Trail]
    private(set) var grid: BakedGrid
    /// Seconds the bake took (diagnostics).
    var bakeSeconds = 0.0

    /// Macro height above the pitch profile, and its gradient.
    @inline(__always) func macro(x: Double, z: Double) -> (h: Double, hx: Double, hz: Double) { grid.sample(x: x, z: z) }
    func groomed(x: Double, z: Double) -> Double { grid.groomed(x: x, z: z) }

    func trailIndex(_ id: String) -> Int? { trails.firstIndex { $0.id == id } }

    /// Every trail whose reach covers (x, z).
    func samples(x: Double, z: Double) -> [TrailSample] {
        var out: [TrailSample] = []
        for t in trails {
            guard let p = t.project(x: x, z: z) else { continue }
            let hw = t.halfWidth(at: p.s)
            let lat = abs(p.offset)
            var m = 1 - smoothstep(hw + t.edge * 0.5, hw + t.edge + Trail.reach, lat)
            if p.along < 0 { m *= 1 - smoothstep(0, t.edge + 6, -p.along) }
            if p.along > t.length { m *= 1 - smoothstep(0, t.edge + 6, p.along - t.length) }
            guard m > 0 else { continue }
            out.append(TrailSample(trail: t.index, id: t.id, s: p.s, offset: p.offset, heading: t.heading(at: p.s),
                                   halfWidth: hw, membership: m, groom: t.groomWeight(p)))
        }
        return out
    }

    /// The spans a route riding trails `ids` in order uses: each trail from
    /// where the route joins it (0, or where the trail before merges into it)
    /// to where it leaves (its end, or where the next trail splits off it).
    func routeSpans(_ ids: [String]) -> [(trail: Int, s0: Double, s1: Double)] {
        let idx = ids.compactMap { trailIndex($0) }
        var out: [(trail: Int, s0: Double, s1: Double)] = []
        for (k, ti) in idx.enumerated() {
            let t = trails[ti]
            var s0 = 0.0, s1 = t.length
            if k > 0 {
                let pi = idx[k - 1], prev = trails[pi]
                if prev.into == ti { s0 = prev.intoS } else if t.from != pi, let p = t.project(x: prev.end.x, z: prev.end.z) { s0 = p.s }
            }
            if k + 1 < idx.count {
                let ni = idx[k + 1], next = trails[ni]
                if next.from == ti { s1 = next.fromS } else if t.into != ni, let p = t.project(x: next.start.x, z: next.start.z) { s1 = p.s }
            }
            out.append((ti, s0, max(s0, s1)))
        }
        return out
    }

    /// Plan path (points every `every` m) of a route riding trails `ids` in order.
    func routePath(_ ids: [String], every: Double = 4) -> [LinePoint] {
        var out: [LinePoint] = []
        for sp in routeSpans(ids) {
            let t = trails[sp.trail]
            var s = sp.s0
            while s < sp.s1 {
                let p = t.point(at: s)
                out.append(LinePoint(x: p.x, z: p.z))
                s += every
            }
            let p = t.point(at: sp.s1)
            out.append(LinePoint(x: p.x, z: p.z))
        }
        return out
    }

    // MARK: Building

    /// Compiles the trail centrelines (geometry only: no heights yet). Trails
    /// with `from` / `into` snap their first / last knot onto that trail.
    static func buildTrails(_ spec: MountainSpec) -> [Trail] {
        var out: [Trail] = []
        var byID: [String: Int] = [:]
        // Pass 1: raw geometry. Pass 2: snap junctions onto their parents.
        for (i, t) in spec.trails.enumerated() where t.knots.count >= 1 {
            let pts = t.knots.map { (x: $0.x, z: $0.z) }
            byID[t.id] = out.count
            out.append(Trail(spec: t, index: i, points: pts.count == 1 ? pts + [(pts[0].x, pts[0].z - 10)] : pts))
        }
        var fixed: [Trail] = []
        for t in spec.trails where t.knots.count >= 1 {
            var pts = t.knots.map { (x: $0.x, z: $0.z) }
            if pts.count == 1 { pts.append((pts[0].x, pts[0].z - 10)) }
            var fromS: Double?, intoS: Double?
            if let f = t.from, let pi = byID[f], let p = out[pi].project(x: pts[0].x, z: pts[0].z) {
                pts[0] = out[pi].point(at: p.s)
                fromS = p.s
            }
            if let f = t.into, let pi = byID[f], let p = out[pi].project(x: pts[pts.count - 1].x, z: pts[pts.count - 1].z) {
                pts[pts.count - 1] = out[pi].point(at: p.s)
                intoS = p.s
            }
            var tr = Trail(spec: t, index: fixed.count, points: pts)
            tr.from = t.from.flatMap { byID[$0] }
            tr.into = t.into.flatMap { byID[$0] }
            tr.fromS = fromS ?? 0
            tr.intoS = intoS ?? 0
            fixed.append(tr)
        }
        return fixed
    }

    /// Natural terrain (macro, relative to the pitch profile): noise, zones and landforms.
    struct Natural {
        let spec: MountainSpec
        let noise: GradientNoise
        let rough: GradientNoise
        struct Path { var xs: [Double]; var zs: [Double]; var minX, maxX, minZ, maxZ: Double }
        let paths: [Path?]

        init(_ spec: MountainSpec) {
            self.spec = spec
            noise = GradientNoise(seed: spec.seed)
            rough = GradientNoise(seed: spec.seed &+ 7919)
            var ps: [Path?] = []
            for lf in spec.landforms {
                var pts: [LinePoint] = []
                var pad = 0.0
                switch lf {
                case .ridge(let p, _, let w), .valley(let p, _, let w): pts = p; pad = w
                case .roll(let p, _, let up, let down): pts = p; pad = max(up, down)
                default: break
                }
                guard pts.count >= 2 else { ps.append(nil); continue }
                let r = SplinePath.resample(pts.map { (x: $0.x, z: $0.z) }, step: 3)
                let xs = r.pts.map(\.x), zs = r.pts.map(\.z)
                ps.append(Path(xs: xs, zs: zs, minX: xs.min()! - pad, maxX: xs.max()! + pad,
                               minZ: zs.min()! - pad, maxZ: zs.max()! + pad))
            }
            paths = ps
        }

        /// Distance to a path, signed + on its downhill (lower z) side.
        private func signedDistance(_ p: Path, _ x: Double, _ z: Double) -> Double {
            var best = Double.greatestFiniteMagnitude, sign = 1.0
            for i in 0..<(p.xs.count - 1) {
                let ax = p.xs[i], az = p.zs[i]
                let ex = p.xs[i + 1] - ax, ez = p.zs[i + 1] - az
                let l2 = ex * ex + ez * ez
                let u = l2 > 1e-12 ? clamp(((x - ax) * ex + (z - az) * ez) / l2, 0, 1) : 0
                let dx = x - (ax + ex * u), dz = z - (az + ez * u)
                let d2 = dx * dx + dz * dz
                if d2 < best {
                    best = d2
                    // Normal (-ez, ex) or its opposite, whichever points to lower z.
                    var nx = -ez, nz = ex
                    if nz > 0 || (nz == 0 && nx < 0) { nx = -nx; nz = -nz }
                    sign = dx * nx + dz * nz >= 0 ? 1 : -1
                }
            }
            return sqrt(best) * sign
        }

        @inline(__always) private func bump(_ d: Double, _ w: Double) -> Double {
            guard w > 0, abs(d) < w else { return 0 }
            let c = cos(Double.pi / 2 * d / w)
            return c * c
        }

        /// ∫ of a plateau weight: 0 below lo - b, 1 on [lo, hi], smooth ramps of width b.
        private static func plateauIntegral(_ x: Double, _ lo: Double, _ hi: Double, _ b: Double) -> Double {
            func I(_ t: Double) -> Double { let c = clamp(t, 0, 1); return c * c * c - c * c * c * c / 2 }
            let a = lo - b
            if x <= a { return 0 }
            if x <= lo { return b * I((x - a) / b) }
            if x <= hi { return b / 2 + (x - lo) }
            let u = clamp((x - hi) / b, 0, 1)
            return b / 2 + (hi - lo) + b * (u - I(u))
        }

        func height(x: Double, z: Double) -> Double {
            var ku = 1.0, kr = 1.0
            for zn in spec.zones {
                let q = hypot((x - zn.x) / max(zn.radiusX, 1), (z - zn.z) / max(zn.radiusZ, 1))
                guard q < 1 + zn.falloff / max(1, min(zn.radiusX, zn.radiusZ)) + 0.01 else { continue }
                let d = (q - 1) * min(zn.radiusX, zn.radiusZ)
                let w = 1 - smoothstep(0, max(zn.falloff, 1), d)
                ku *= lerp(1, zn.undulation, w)
                kr *= lerp(1, zn.roughness, w)
            }
            var h = ku * noise.fbm(spec.undulation, x, z) + kr * rough.fbm(spec.roughness, x, z)
            for (i, lf) in spec.landforms.enumerated() {
                switch lf {
                case .ridge(_, let ht, let w), .valley(_, let ht, let w):
                    guard let p = paths[i], x > p.minX, x < p.maxX, z > p.minZ, z < p.maxZ else { continue }
                    let sgn: Double
                    if case .valley = lf { sgn = -1 } else { sgn = 1 }
                    h += sgn * ht * bump(abs(signedDistance(p, x, z)), w)
                case .roll(_, let ht, let up, let down):
                    guard let p = paths[i], x > p.minX, x < p.maxX, z > p.minZ, z < p.maxZ else { continue }
                    let d = signedDistance(p, x, z)
                    h += ht * bump(abs(d), d >= 0 ? down : up)
                case .knoll(let kx, let kz, let r, let ht):
                    h += ht * bump(hypot(x - kx, z - kz), r)
                case .bowl(let bx, let bz, let rx, let rz, let depth):
                    let q = hypot((x - bx) / max(rx, 1), (z - bz) / max(rz, 1))
                    h -= depth * bump(q, 1)
                case .tilt(let x0, let x1, let z0, let z1, let degs, let b):
                    let bb = max(b, 1)
                    let gz = smoothstep(z0 - bb, z0, z) * (1 - smoothstep(z1, z1 + bb, z))
                    guard gz > 0 else { continue }
                    let total = Natural.plateauIntegral(.greatestFiniteMagnitude, x0, x1, bb)
                    let f = Natural.plateauIntegral(x, x0, x1, bb) - total / 2
                    h -= tan(rad(degs)) * f * gz
                }
            }
            return h
        }
    }

    /// Grooms every trail's long profile from the natural terrain: averaged over
    /// the trail's smoothing window in world elevation, never climbing (and never
    /// flatter than `minGrade`), junctions matched to their parent trails.
    static func groomProfiles(_ trails: inout [Trail], natural: (Double, Double) -> Double, frameAngle a: Double) {
        let ca = cos(a), sa = sin(a)
        var elev: [[Double]] = []
        func boxSmooth(_ v: [Double], radius r: Int) -> [Double] {
            guard r > 0, v.count > 2 else { return v }
            var pre = [0.0]
            for x in v { pre.append(pre[pre.count - 1] + x) }
            return v.indices.map { i in
                let lo = max(0, i - r), hi = min(v.count - 1, i + r)
                return (pre[hi + 1] - pre[lo]) / Double(hi - lo + 1)
            }
        }
        func descend(_ v: inout [Double], grade: Double, step: Double) {
            guard v.count > 1 else { return }
            for i in 1..<v.count { v[i] = min(v[i], v[i - 1] - grade * step) }
        }
        for t in trails {
            var e: [Double] = []
            for i in 0..<t.count {
                let s = t.sampleS(i)
                let p = t.sample(i)
                // World elevation averaged across the middle of the trail (the
                // level the cross-section is cut / filled to).
                let h = t.heading(at: s)
                let hw = t.halfWidth(at: s) * 0.5
                var acc = 0.0
                for o in [-hw, 0, hw] {
                    let x = p.x + cos(h) * o, z = p.z + sin(h) * o
                    acc += natural(x, z) * ca + z * sa
                }
                e.append(acc / 3)
            }
            let ds = t.length / Double(max(1, t.count - 1))
            let r = max(1, Int((t.smoothing / 2 / ds).rounded()))
            e = boxSmooth(boxSmooth(e, radius: r), radius: r)
            descend(&e, grade: tan(rad(max(0, t.minGrade))), step: ds)
            e = boxSmooth(e, radius: max(1, r / 2))
            descend(&e, grade: tan(rad(max(0, t.minGrade) * 0.5)), step: ds)
            elev.append(e)
        }
        // Junctions: blend each child's ends onto its parent's elevation.
        func elevAt(_ k: Int, _ s: Double) -> Double {
            let g = trails[k].seg(s)
            return lerp(elev[k][g.i], elev[k][g.i + 1], g.u)
        }
        for _ in 0..<2 {
            for k in trails.indices {
                let t = trails[k]
                let L = t.length
                let blend = min(70, L * 0.45)
                if let p = t.from, p != k {
                    let d = elevAt(p, t.fromS) - elev[k][0]
                    for i in elev[k].indices { elev[k][i] += d * (1 - smoothstep(0, blend, t.sampleS(i))) }
                }
                if let p = t.into, p != k {
                    let d = elevAt(p, t.intoS) - elev[k][elev[k].count - 1]
                    for i in elev[k].indices { elev[k][i] += d * smoothstep(L - blend, L, t.sampleS(i)) }
                }
                descend(&elev[k], grade: 0, step: 1)
            }
        }
        for k in trails.indices {
            let t = trails[k]
            trails[k].profile = elev[k].indices.map { i in (elev[k][i] - t.sample(i).z * sa) / ca }
        }
    }

    /// Bakes natural terrain + groomed trails into a grid over the given extent.
    /// `pitch` is the course's pitch profile; heights are stored relative to it.
    static func bake(spec: MountainSpec, pitch: PitchProfile, frameAngle: Double,
                     minX: Double, maxX: Double, minZ: Double, maxZ: Double) -> MountainField {
        let t0 = Date()
        let nat = Natural(spec)
        var trails = buildTrails(spec)
        groomProfiles(&trails, natural: { x, z in pitch.height(atZ: z) + nat.height(x: x, z: z) }, frameAngle: frameAngle)
        var grid = BakedGrid(minX: minX, maxX: maxX, minZ: minZ, maxZ: maxZ, cell: spec.cellSize)
        let order = trails.indices.sorted { (trails[$0].priority, $0) < (trails[$1].priority, $1) }
        let nx = grid.nx
        for j in 0..<grid.nz {
            let z = grid.z(j)
            let base = pitch.height(atZ: z)
            for i in 0..<nx {
                let x = grid.x(i)
                var y = base + nat.height(x: x, z: z)
                var g = 0.0
                for k in order {
                    let t = trails[k]
                    guard let p = t.project(x: x, z: z) else { continue }
                    let w = t.groomWeight(p)
                    guard w > 0 else { continue }
                    y += (t.groomedHeight(p, frameAngle: frameAngle) - y) * w
                    g = 1 - (1 - g) * (1 - w)
                }
                grid.h[j * nx + i] = Float(y - base)
                grid.groom[j * nx + i] = Float(g)
            }
        }
        var m = MountainField(spec: spec, trails: trails, grid: grid)
        m.bakeSeconds = Date().timeIntervalSince(t0)
        return m
    }

    /// A rectangle (feature-local s along `yaw`, t to its right) graded flat.
    struct Pad {
        var x: Double
        var z: Double
        var yaw: Double
        var sLo: Double
        var sHi: Double
        var tLo: Double
        var tHi: Double
    }

    /// Grades each pad's footprint (+ 2 m) to the best-fit plane of the snow
    /// there, blending back over `spec.padBlend` metres. Applied in order.
    mutating func applyPads(_ pads: [Pad], pitch: PitchProfile) {
        let blend = max(2, spec.padBlend)
        let margin = 2.0
        for p in pads {
            let sn = sin(p.yaw), cs = cos(p.yaw)
            func world(_ s: Double, _ t: Double) -> (x: Double, z: Double) { (p.x + s * sn + t * cs, p.z - s * cs + t * sn) }
            // Least-squares plane through the current surface (absolute heights).
            var a = [[Double]](repeating: [0, 0, 0], count: 3), b = [0.0, 0, 0]
            let ns = max(2, Int(((p.sHi - p.sLo) / 3).rounded(.up))), nt = max(2, Int(((p.tHi - p.tLo) / 3).rounded(.up)))
            for i in 0...ns {
                for k in 0...nt {
                    let q = world(lerp(p.sLo, p.sHi, Double(i) / Double(ns)), lerp(p.tLo, p.tHi, Double(k) / Double(nt)))
                    let y = pitch.height(atZ: q.z) + grid.height(x: q.x, z: q.z)
                    let r = [1, q.x - p.x, q.z - p.z]
                    for u in 0..<3 {
                        for v in 0..<3 { a[u][v] += r[u] * r[v] }
                        b[u] += r[u] * y
                    }
                }
            }
            guard let c = MountainField.solve3(a, b) else { continue }
            // Rasterize.
            var xs: [Double] = [], zs: [Double] = []
            let e = margin + blend
            for s in [p.sLo - e, p.sHi + e] {
                for t in [p.tLo - e, p.tHi + e] {
                    let q = world(s, t)
                    xs.append(q.x)
                    zs.append(q.z)
                }
            }
            guard let ir = grid.iRange(xs.min()!, xs.max()!), let jr = grid.jRange(zs.min()!, zs.max()!) else { continue }
            for j in jr {
                let z = grid.z(j)
                let base = pitch.height(atZ: z)
                for i in ir {
                    let x = grid.x(i)
                    let dx = x - p.x, dz = z - p.z
                    let s = dx * sn - dz * cs, t = dx * cs + dz * sn
                    let os = max(p.sLo - margin - s, 0, s - p.sHi - margin)
                    let ot = max(p.tLo - margin - t, 0, t - p.tHi - margin)
                    let d = hypot(os, ot)
                    guard d < blend else { continue }
                    let w = 1 - smoothstep(0, blend, d)
                    let plane = c[0] + c[1] * dx + c[2] * dz
                    let idx = j * grid.nx + i
                    let cur = Double(grid.h[idx]) + base
                    grid.h[idx] = Float(cur + (plane - cur) * w - base)
                }
            }
        }
    }

    static func solve3(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        var m = a, v = b
        for c in 0..<3 {
            var piv = c
            for r in c..<3 where abs(m[r][c]) > abs(m[piv][c]) { piv = r }
            guard abs(m[piv][c]) > 1e-12 else { return nil }
            m.swapAt(c, piv)
            v.swapAt(c, piv)
            for r in 0..<3 where r != c {
                let f = m[r][c] / m[c][c]
                for k in c..<3 { m[r][k] -= f * m[c][k] }
                v[r] -= f * v[c]
            }
        }
        return (0..<3).map { v[$0] / m[$0][$0] }
    }

    /// Trees for the tree zones: a jittered lattice, kept off every trail's
    /// groomed snow and banks (plus `clearance`) and inside ±`halfWidth`.
    func treeProps(halfWidth: Double) -> [Prop] {
        var out: [Prop] = []
        for (zi, tz) in spec.trees.enumerated() {
            var rng = SeededRandom(seed: spec.seed &+ UInt64(zi) &* 7_919 &+ 101)
            let sp = max(3, tz.spacing)
            var z = tz.z + tz.radiusZ
            while z > tz.z - tz.radiusZ {
                var x = tz.x - tz.radiusX
                while x < tz.x + tz.radiusX {
                    let px = x + rng.range(-0.45, 0.45) * sp, pz = z + rng.range(-0.45, 0.45) * sp
                    let roll = rng.unit()
                    x += sp
                    guard hypot((px - tz.x) / tz.radiusX, (pz - tz.z) / tz.radiusZ) < 1, abs(px) < halfWidth - 2 else { continue }
                    var clear = true
                    for t in trails {
                        guard let p = t.project(x: px, z: pz) else { continue }
                        let lim = t.halfWidth(at: p.s) + t.edge + tz.clearance
                        if abs(p.offset) < lim && p.along > -lim && p.along < t.length + lim { clear = false; break }
                    }
                    guard clear else { continue }
                    let kind: PropKind = roll < 0.12 ? .pineCluster : (roll < 0.16 ? .deadTree : (roll < 0.2 ? .rock : .pine))
                    out.append(Prop(kind: kind, x: px, z: pz, yaw: rng.range(0, 2 * .pi), scale: rng.range(0.8, 1.35)))
                }
                z -= sp
            }
        }
        return out
    }
}
