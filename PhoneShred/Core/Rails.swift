import Foundation

/// How a rail / box looks and rides.
enum RailStyle: String, CaseIterable {
    case rail       // round bar, ollie onto it
    case box        // wide flat top, ride straight onto it from the snow
    case ledge      // wide, square-edged box (ride on or ollie)
    case tube       // fat round pipe, ollie onto it
    case log        // natural log, ollie onto it
    case poleJam    // a bar rising out of the snow: ride onto the low end

    /// Wide, flat sliding surface (box slide names / haptics).
    var isBox: Bool { self == .box || self == .ledge }
    /// Default width (m) of the sliding surface.
    var defaultWidth: Double {
        switch self {
        case .rail: return 0.18
        case .box: return 1.1
        case .ledge: return 0.9
        case .tube: return 0.55
        case .log: return 0.45
        case .poleJam: return 0.16
        }
    }
}

/// A rail, box or ledge as a 3D polyline in the slope frame. `points` are
/// absolute (x, y, z) — y already includes the run's base surface — and the
/// slide follows them in 3D: curves in plan (C / S rails), arcs (rainbows),
/// kinks, any direction. You normally ride it from `points[0]` to the end, but
/// you can also lock on going the other way.
struct Rail {
    var points: [Vec3]
    var width: Double
    var style: RailStyle
    var name: String
    var id: String
    var line: ParkLine?
    var routes: [String]
    var entrySpeed: Double
    /// Cumulative 3D arc length at each point.
    private(set) var cum: [Double] = []
    private(set) var minX = 0.0, maxX = 0.0, minZ = 0.0, maxZ = 0.0

    init(points: [Vec3], width: Double? = nil, style: RailStyle = .rail, name: String? = nil, id: String = "",
         line: ParkLine? = nil, routes: [String] = [], entrySpeed: Double = 20) {
        var pts: [Vec3] = []
        for p in points where pts.last.map({ ($0 - p).length > 0.01 }) ?? true { pts.append(p) }
        if pts.count == 1 { pts.append(pts[0] + Vec3(0, 0, -0.5)) }
        self.points = pts
        self.style = style
        self.width = width ?? style.defaultWidth
        self.name = name ?? (style.isBox ? "Box" : "Rail")
        self.id = id
        self.line = line
        self.routes = routes
        self.entrySpeed = entrySpeed
        var c: [Double] = [0]
        for i in 1..<pts.count { c.append(c[i - 1] + (pts[i] - pts[i - 1]).length) }
        cum = c
        minX = pts.map(\.x).min()! - self.width / 2
        maxX = pts.map(\.x).max()! + self.width / 2
        minZ = pts.map(\.z).min()!
        maxZ = pts.map(\.z).max()!
    }

    /// Straight rail down the hill at a fixed x (legacy / tests).
    static func straight(x: Double, zStart: Double, zEnd: Double, height: Double, style: RailStyle = .rail,
                         width: Double? = nil, name: String? = nil) -> Rail {
        Rail(points: [Vec3(x, height, zStart), Vec3(x, height, zEnd)], width: width, style: style, name: name)
    }

    var isBox: Bool { style.isBox }
    var length: Double { cum.last ?? 0 }
    var start: Vec3 { points[0] }
    var end: Vec3 { points[points.count - 1] }
    /// Legacy accessors (rails used to run straight downhill).
    var x: Double { start.x }
    var zStart: Double { start.z }
    var zEnd: Double { end.z }

    private func segment(at s: Double) -> (i: Int, u: Double) {
        let sc = clamp(s, 0, length)
        var lo = 0, hi = cum.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cum[mid] <= sc { lo = mid } else { hi = mid }
        }
        let span = cum[hi] - cum[lo]
        return (lo, span > 1e-9 ? (sc - cum[lo]) / span : 0)
    }

    /// Point at arc length s (clamped to the ends).
    func point(at s: Double) -> Vec3 {
        let g = segment(at: s)
        let a = points[g.i], b = points[g.i + 1]
        return a + (b - a) * g.u
    }

    /// Unit 3D tangent at arc length s (start -> end direction).
    func tangent(at s: Double) -> Vec3 {
        let g = segment(at: s)
        return (points[g.i + 1] - points[g.i]).normalized
    }

    /// Closest point to (x, z) in plan (top view).
    /// - s: arc length of the closest point (clamped to 0...length)
    /// - dist: plan distance to it
    /// - before: metres before the start along the first segment's direction
    ///   (> 0 when you're still approaching the start), after: past the end.
    /// - lateral: signed plan distance across the rail (+ = right of the rail's
    ///   start->end direction) measured to the nearest segment, or to the line
    ///   through the start / end when you're before / past it.
    func closestPlan(x px: Double, z pz: Double) -> (s: Double, dist: Double, before: Double, after: Double, lateral: Double) {
        var bestS = 0.0, bestD = Double.greatestFiniteMagnitude, bestLat = 0.0
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let ex = b.x - a.x, ez = b.z - a.z
            let l2 = ex * ex + ez * ez
            var u = 0.0
            if l2 > 1e-12 { u = clamp(((px - a.x) * ex + (pz - a.z) * ez) / l2, 0, 1) }
            let cx = a.x + ex * u, cz = a.z + ez * u
            let d = hypot(px - cx, pz - cz)
            if d < bestD {
                bestD = d
                bestS = cum[i] + (cum[i + 1] - cum[i]) * u
                let l = sqrt(l2)
                // Right of travel: rotate the plan direction (ex, ez) by +90° (heading frame: x right, -z forward).
                bestLat = l > 1e-9 ? ((px - a.x) * (-ez) + (pz - a.z) * ex) / l : 0
            }
        }
        let a = points[0], b = points[1]
        let fx = b.x - a.x, fz = b.z - a.z
        let fl = max(hypot(fx, fz), 1e-9)
        let before = -((px - a.x) * fx + (pz - a.z) * fz) / fl
        let c = points[points.count - 2], d = points[points.count - 1]
        let gx = d.x - c.x, gz = d.z - c.z
        let gl = max(hypot(gx, gz), 1e-9)
        let after = ((px - d.x) * gx + (pz - d.z) * gz) / gl
        if before > 0 { bestLat = ((px - a.x) * (-fz) + (pz - a.z) * fx) / fl }
        return (bestS, bestD, before, after, bestLat)
    }

    /// Plan heading (radians, 0 = downhill, + = toward +x) of the rail at s.
    func heading(at s: Double, reversed: Bool = false) -> Double {
        let t = tangent(at: s) * (reversed ? -1 : 1)
        return atan2(t.x, -t.z)
    }

    /// Highest point above the frame plane (for validation / render).
    var maxY: Double { points.map(\.y).max() ?? 0 }

    // MARK: Legacy (straight-downhill) accessors

    /// The polyline as (z, height) knots — exact for rails that run straight
    /// down the hill (every Aurora rail), approximate for curved ones.
    var knots: [RailKnot] { points.map { RailKnot(z: $0.z, h: $0.y) } }

    /// Height of the rail top at z (interpolated along the segment spanning z;
    /// clamped to the ends). Exact for straight-downhill rails.
    func height(atZ z: Double) -> Double {
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let lo = min(a.z, b.z), hi = max(a.z, b.z)
            if z >= lo && z <= hi {
                let span = b.z - a.z
                return abs(span) > 1e-9 ? a.y + (b.y - a.y) * (z - a.z) / span : max(a.y, b.y)
            }
        }
        return abs(z - start.z) < abs(z - end.z) ? start.y : end.y
    }

    /// Downward slope (m drop per m travelled downhill) at z. + = going down.
    func drop(atZ z: Double) -> Double {
        let e = 0.05
        return (height(atZ: z + e) - height(atZ: z - e)) / (2 * e)
    }
}

/// (z, height) knot of a straight-downhill rail (legacy view of `Rail.points`).
struct RailKnot: Equatable {
    var z: Double
    var h: Double
}

/// Rail shape presets, in a feature's local frame (s forward along its yaw,
/// t to the right, h above the base surface). See ParkSpec.RailShape.
enum RailPath {
    /// Samples an arc in plan: centre on the t side, `radius`, sweeping `degrees`
    /// (+ = curving right), starting heading straight along s.
    static func arc(radius: Double, degrees: Double, height: Double, step: Double = 0.6) -> [(s: Double, t: Double, h: Double)] {
        let sweep = rad(degrees)
        let n = max(2, Int((abs(sweep) * radius / step).rounded(.up)))
        var out: [(Double, Double, Double)] = []
        let side: Double = sweep >= 0 ? 1 : -1
        for i in 0...n {
            let a = abs(sweep) * Double(i) / Double(n)
            out.append((radius * sin(a), side * radius * (1 - cos(a)), height))
        }
        return out
    }
}
