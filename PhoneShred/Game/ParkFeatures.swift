import SceneKit
import simd

/// Feature geometry that isn't part of the snow mesh: free-standing kickers
/// (hips, kickers), every rail / box style along its 3D polyline with legs down
/// to the real terrain, steel copings and wallride frames on shapes, pipe deck
/// poles, and the coloured route dashes painted on the snow.
/// Sculpted kickers (tables, gap, step-up / step-down) are part of the terrain mesh.
enum ParkFeatures {

    // MARK: Kickers

    /// A free-standing wedge, turned by its yaw, on its base height.
    /// `base` is the slope's pitch-profile height at the ramp foot (0 on a
    /// constant-pitch park); kicker heights are relative to it.
    static func addKicker(_ k: Kicker, base: Double = 0, accent: SIMD3<Float>, into mesh: inout ParkMesh) {
        let sy = Float(sin(k.yaw)), cy = Float(cos(k.yaw))
        let fwd = SIMD3<Float>(sy, 0, -cy)       // riding direction
        let right = SIMD3<Float>(cy, 0, sy)      // across (+t)
        let foot = SIMD3<Float>(Float(k.x), Float(base + k.baseY), Float(k.zStart))
        let L = Float(k.length), H = Float(k.height), w2 = Float(k.width / 2)
        func p(_ s: Float, _ t: Float, _ h: Float) -> SIMD3<Float> {
            let a: SIMD3<Float> = foot + fwd * s
            let b: SIMD3<Float> = right * t
            return a + b + SIMD3<Float>(0, h, 0)
        }
        let up = SIMD3<Float>(0, 1, 0)
        let a = p(0, -w2, 0), b = p(0, w2, 0)            // ramp foot
        let c = p(L, -w2, H), d = p(L, w2, H)            // lip
        let e = p(L, -w2, -0.05), f = p(L, w2, -0.05)    // back face base
        let rampN: SIMD3<Float> = simd_normalize(up * L - fwd * H)
        // Ramp in three strips: blue dye down both edges, groomed snow between.
        let edge: Float = min(0.35, w2 * 0.15)
        mesh.faceQuad(a, p(0, -w2 + edge, 0), p(L, -w2 + edge, H), c, outward: rampN, color: ParkLook.knuckleDye)
        mesh.faceQuad(p(0, -w2 + edge, 0), p(0, w2 - edge, 0), p(L, w2 - edge, H), p(L, -w2 + edge, H),
                      outward: rampN, color: ParkLook.rampSnow)
        mesh.faceQuad(p(0, w2 - edge, 0), b, d, p(L, w2 - edge, H), outward: rampN, color: ParkLook.knuckleDye)
        // Sloped snow skirts down the sides and a steep packed back.
        let sk = 0.5 + 0.35 * H
        mesh.faceTri(a, c, p(L, -w2 - sk, -0.05), outward: -right + up * 0.6, color: ParkLook.shadeSnow)
        mesh.faceTri(b, d, p(L, w2 + sk, -0.05), outward: right + up * 0.6, color: ParkLook.shadeSnow)
        mesh.faceTri(c, e, p(L, -w2 - sk, -0.05), outward: fwd - right, color: ParkLook.shadeSnow * 0.9)
        mesh.faceTri(d, f, p(L, w2 + sk, -0.05), outward: fwd + right, color: ParkLook.shadeSnow * 0.9)
        mesh.faceQuad(e, c, d, f, outward: fwd, color: ParkLook.shadeSnow * 0.92)

        // Orange lip stripe lying on the ramp, a hair above it.
        let lift: SIMD3<Float> = rampN * 0.03
        let s0 = L - 0.4
        let h0 = H * s0 / L
        mesh.faceQuad(p(s0, -w2, h0) + lift, p(s0, w2, h0) + lift, d + lift, c + lift,
                      outward: rampN, color: ParkLook.lipOrange)
        // Blue trim along the top of the back face.
        let out: SIMD3<Float> = fwd * 0.03
        mesh.faceQuad(c + out, d + out, p(L, w2, H - 0.16) + out, p(L, -w2, H - 0.16) + out,
                      outward: fwd, color: ParkLook.c(0.15, 0.35, 0.95))
        // Marker poles at the lip corners so hips read from a distance.
        for t in [-w2 - sk - 0.2, w2 + sk + 0.2] {
            let base = p(L - 0.3, t, -0.05)
            mesh.beam(from: base, to: base + SIMD3<Float>(0, H + 1.1, 0), thickness: 0.1, color: accent)
            mesh.box(.onSlope(base + SIMD3<Float>(0, H + 1.15, 0)), center: .zero, size: SIMD3<Float>(0.2, 0.2, 0.2),
                     color: ParkLook.rampSnow)
        }
    }

    // MARK: Rails and boxes

    /// The polyline resampled so no segment is longer than `maxSeg`, with
    /// breaks `endBand` from both ends (for coloured bands).
    static func resample(_ pts: [Vec3], maxSeg: Double, endBand: Double = 0) -> (pts: [Vec3], s: [Double]) {
        var cum: [Double] = [0]
        for i in 1..<pts.count { cum.append(cum[i - 1] + (pts[i] - pts[i - 1]).length) }
        let total = cum.last ?? 0
        var out: [Vec3] = []
        var outS: [Double] = []
        var marks: [Double] = []
        if endBand > 0 && total > endBand * 3 { marks = [endBand, total - endBand] }
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            let s0 = cum[i], s1 = cum[i + 1]
            let len = s1 - s0
            guard len > 1e-6 else { continue }
            var cuts: [Double] = []
            let n = max(1, Int((len / maxSeg).rounded(.up)))
            for k in 0..<n { cuts.append(s0 + len * Double(k) / Double(n)) }
            for m in marks where m > s0 + 0.05 && m < s1 - 0.05 { cuts.append(m) }
            cuts.sort()
            for s in cuts {
                out.append(a + (b - a) * ((s - s0) / len))
                outS.append(s)
            }
        }
        out.append(pts[pts.count - 1])
        outS.append(total)
        return (out, outS)
    }

    static func v(_ p: Vec3) -> SIMD3<Float> { SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)) }

    /// Unit plan vector to the right of travel a -> b.
    static func planRight(_ a: Vec3, _ b: Vec3) -> SIMD3<Float> {
        let dx = b.x - a.x, dz = b.z - a.z
        let l = max(hypot(dx, dz), 1e-6)
        return SIMD3<Float>(Float(-dz / l), 0, Float(dx / l))
    }

    /// Draws a rail / box / ledge / tube / log / pole jam along its 3D polyline
    /// (straight, kinked, rainbow, C / S, custom...). `ground` gives the snow
    /// height under a point, so legs and bodies reach the real terrain on pitched
    /// slopes and over ditches. `accent` is the route colour.
    static func addRail(_ r: Rail, accent: SIMD3<Float>, ground: (Double, Double) -> Double, lo: Bool = false,
                        into mesh: inout ParkMesh) {
        guard r.points.count >= 2 else { return }
        switch r.style {
        case .box: addBox(r, accent: accent, ground: ground, ledge: false, into: &mesh)
        case .ledge: addBox(r, accent: accent, ground: ground, ledge: true, into: &mesh)
        case .tube: addTube(r, accent: accent, ground: ground, lo: lo, into: &mesh)
        case .log: addLog(r, ground: ground, lo: lo, into: &mesh)
        case .poleJam: addPoleJam(r, accent: accent, ground: ground, lo: lo, into: &mesh)
        case .rail: addBar(r, accent: accent, ground: ground, lo: lo, into: &mesh)
        }
    }

    /// Visual radius of a round rail (chunky enough to read at low resolution).
    static func barRadius(_ r: Rail) -> Float {
        switch r.style {
        case .rail: return Float(max(r.width, 0.2)) / 2
        case .poleJam: return Float(max(r.width, 0.17)) / 2
        default: return Float(r.width) / 2
        }
    }

    private static func addBar(_ r: Rail, accent: SIMD3<Float>, ground: (Double, Double) -> Double, lo: Bool,
                               into mesh: inout ParkMesh) {
        let rad = barRadius(r)
        let rs = resample(r.points, maxSeg: 1.5, endBand: 0.6)
        let total = rs.s.last ?? 0
        let centre = rs.pts.map { v($0) - SIMD3<Float>(0, rad, 0) }
        let n = lo ? 4 : 8
        let phase: Float = .pi / Float(n)
        mesh.sweep(centre, radius: rad, sides: n, phase: phase, capStart: accent, capEnd: accent) { seg, side in
            let s = rs.s[seg]
            if s < 0.59 || s > total - 0.59 { return accent }
            let a = phase + (Float(side) + 0.5) / Float(n) * 2 * .pi
            return sin(a) > 0.4 ? ParkLook.steelLight : (sin(a) < -0.4 ? ParkLook.steel * 0.75 : ParkLook.steel)
        }
        // Legs every ~3.5 m (and near both ends): post, saddle, foot plate.
        let legs = max(2, Int((total / 3.5).rounded(.up)) + 1)
        for i in 0..<legs {
            let sl = min(total - 0.4, max(0.4, 0.4 + (total - 0.8) * Double(i) / Double(legs - 1)))
            let p = r.point(at: sl)
            let g = Float(ground(p.x, p.z))
            let bottom = Float(p.y) - 2 * rad
            let h = bottom - g
            guard h > 0.06 else { continue }
            let base = SIMD3<Float>(Float(p.x), g - 0.05, Float(p.z))
            mesh.beam(from: base, to: SIMD3<Float>(base.x, bottom + 0.02, base.z), thickness: 0.1,
                      color: ParkLook.steelDark, up: SIMD3<Float>(0, 0, 1))
            if !lo {
                let yaw = Float(r.heading(at: sl))
                mesh.box(.onSlope(SIMD3<Float>(base.x, bottom, base.z), yaw: -yaw), center: SIMD3<Float>(0, -0.03, 0),
                         size: SIMD3<Float>(0.3, 0.06, 0.12), color: ParkLook.steelDark)
                mesh.box(.onSlope(base, yaw: -yaw), center: SIMD3<Float>(0, 0.07, 0), size: SIMD3<Float>(0.55, 0.08, 0.35),
                         color: accent * 0.8)
            }
        }
    }

    private static func addPoleJam(_ r: Rail, accent: SIMD3<Float>, ground: (Double, Double) -> Double, lo: Bool,
                                   into mesh: inout ParkMesh) {
        let rad = barRadius(r)
        var pts = r.points
        // Bury the low end: extend 0.7 m back along the pole into the snow.
        let t0 = (pts[1] - pts[0]).normalized
        pts.insert(pts[0] - t0 * 0.7, at: 0)
        let rs = resample(pts, maxSeg: 0.5)
        let centre = rs.pts.map { v($0) - SIMD3<Float>(0, rad, 0) }
        let n = lo ? 4 : 6
        mesh.sweep(centre, radius: rad, sides: n, phase: .pi / Float(n), capEnd: ParkLook.steelDark) { seg, _ in
            seg % 2 == 0 ? ParkLook.lipOrange : ParkLook.c(0.12, 0.12, 0.16)
        }
        // A packed snow collar where it goes in.
        let p0 = r.points[0]
        let g0 = Float(ground(p0.x, p0.z))
        mesh.cone(.onSlope(SIMD3<Float>(Float(p0.x), g0 - 0.02, Float(p0.z))), base: .zero, radius: 0.45, height: 0.22,
                  segments: lo ? 4 : 6, color: ParkLook.rampSnow, tip: 0.12)
        // A-frame under the high end.
        let end = r.end, prev = r.points[r.points.count - 2]
        let rt = planRight(prev, end)
        let fwd = SIMD3<Float>(-rt.z, 0, rt.x) * -1      // plan direction prev -> end
        let top: SIMD3<Float> = v(end) - SIMD3<Float>(0, 2 * rad, 0)
        for side: Float in [-1, 1] {
            let off: SIMD3<Float> = rt * (side * 0.55) + fwd * 0.25
            let fx = end.x + Double(off.x), fz = end.z + Double(off.z)
            let foot = SIMD3<Float>(Float(fx), Float(ground(fx, fz)) - 0.05, Float(fz))
            mesh.beam(from: foot, to: top, thickness: 0.08, color: ParkLook.steelDark)
        }
    }

    private static func addTube(_ r: Rail, accent: SIMD3<Float>, ground: (Double, Double) -> Double, lo: Bool,
                                into mesh: inout ParkMesh) {
        let rad = Float(r.width) / 2
        let rs = resample(r.points, maxSeg: 1.2)
        let centre = rs.pts.map { v($0) - SIMD3<Float>(0, rad, 0) }
        let n = lo ? 6 : 12
        let body: SIMD3<Float> = accent * 0.8 + SIMD3<Float>(0.2, 0.2, 0.2)
        let band: SIMD3<Float> = ParkLook.c(0.96, 0.96, 1.0)
        let dark = ParkLook.c(0.10, 0.12, 0.22)
        mesh.sweep(centre, radius: rad, sides: n, phase: .pi / Float(n), capStart: dark, capEnd: dark) { seg, side in
            let c = seg % 3 == 1 ? band : body
            return side % 2 == 0 ? c : c * 0.92
        }
        // Saddles: short dark blocks under the pipe down to the snow.
        let total = rs.s.last ?? 0
        for f in [0.12, 0.5, 0.88] where total > 4 || f != 0.5 {
            let sl = total * f
            let p = r.point(at: sl)
            let g = Float(ground(p.x, p.z))
            let bottom = Float(p.y) - 2 * rad
            let h = bottom + rad * 0.5 - g
            guard h > 0.05 else { continue }
            let yaw = Float(r.heading(at: sl))
            mesh.box(.onSlope(SIMD3<Float>(Float(p.x), g - 0.05, Float(p.z)), yaw: -yaw),
                     center: SIMD3<Float>(0, (h + 0.05) / 2, 0), size: SIMD3<Float>(rad * 2.4, h + 0.05, 0.35),
                     color: ParkLook.steelDark)
        }
    }

    private static func addLog(_ r: Rail, ground: (Double, Double) -> Double, lo: Bool, into mesh: inout ParkMesh) {
        let rad = Float(r.width) / 2
        let rs = resample(r.points, maxSeg: 0.9)
        let centre = rs.pts.map { v($0) - SIMD3<Float>(0, rad, 0) }
        let n = lo ? 5 : 7
        let seed = ParkLook.hash(r.id)
        mesh.sweep(centre, radius: rad, sides: n, phase: 0.3, capStart: ParkLook.logEnd, capEnd: ParkLook.logEnd) { seg, side in
            let k = (seg &* 31 &+ side &* 17 &+ Int(seed % 13)) % 5
            let c = side % 2 == 0 ? ParkLook.bark : ParkLook.barkDark
            return c * (0.9 + 0.05 * Float(k))
        }
        // Inner rings on the cut ends.
        if !lo {
            for (i, j) in [(0, 1), (rs.pts.count - 1, rs.pts.count - 2)] {
                let c = centre[i]
                let out = simd_normalize(centre[i] - centre[j])
                let f = PropFrame(origin: c + out * 0.012, rotation: simd_quatf(from: SIMD3<Float>(0, 1, 0), to: out))
                mesh.cylinder(f, base: .zero, radius: rad * 0.55, height: 0.005, segments: n, color: ParkLook.logEnd * 0.82)
            }
        }
        // Cross logs underneath, resting on the snow.
        let total = rs.s.last ?? 0
        for fr in [0.15, 0.85] {
            let sl = total * fr
            let p = r.point(at: sl)
            let g = ground(p.x, p.z)
            let bottom = p.y - Double(2 * rad)
            let rt = planRight(r.point(at: max(0, sl - 0.3)), r.point(at: min(total, sl + 0.3)))
            let cr: Float = 0.14
            let cy = Float(g) + cr - 0.04
            let a = SIMD3<Float>(Float(p.x), cy, Float(p.z)) - rt * 0.7
            let b = SIMD3<Float>(Float(p.x), cy, Float(p.z)) + rt * 0.7
            mesh.sweep([a, b], radius: cr, sides: lo ? 4 : 6, capStart: ParkLook.logEnd, capEnd: ParkLook.logEnd) { _, side in
                side % 2 == 0 ? ParkLook.barkDark : ParkLook.bark
            }
            if bottom - (g + Double(2 * cr)) > 0.05 {
                let top = SIMD3<Float>(Float(p.x), Float(bottom) + 0.02, Float(p.z))
                mesh.beam(from: SIMD3<Float>(top.x, cy, top.z), to: top, thickness: 0.16, color: ParkLook.woodDark)
            }
        }
    }

    /// Box (ride-on jib box) or ledge (concrete block), following the profile.
    private static func addBox(_ r: Rail, accent: SIMD3<Float>, ground: (Double, Double) -> Double, ledge: Bool,
                               into mesh: inout ParkMesh) {
        let pts = r.points
        let w2 = Float(r.width / 2)
        let bw2 = ledge ? w2 : w2 * 0.88
        let slab: Float = ledge ? 0.05 : 0.07
        let topC = ledge ? ParkLook.concrete * 1.12 : ParkLook.boxTop
        let trim = ledge ? ParkLook.steelLight : accent
        let bodyC = ledge ? ParkLook.concrete : ParkLook.boxBody
        let up = SIMD3<Float>(0, 1, 0)
        for i in 0..<(pts.count - 1) {
            let a = v(pts[i]), b = v(pts[i + 1])
            let rt = planRight(pts[i], pts[i + 1])
            // Mitre the slab's corners on curved boxes: use the averaged right at joints.
            let rtA = i > 0 ? simd_normalize(rt + planRight(pts[i - 1], pts[i])) : rt
            let rtB = i < pts.count - 2 ? simd_normalize(rt + planRight(pts[i + 1], pts[i + 2])) : rt
            let ab = a - up * slab, bb = b - up * slab
            mesh.faceQuad(a - rtA * w2, a + rtA * w2, b + rtB * w2, b - rtB * w2, outward: up, color: topC)
            if ledge {
                // Steel angle along both top edges.
                for sx: Float in [-1, 1] {
                    let ia = a + rtA * (sx * (w2 - 0.08)), ib = b + rtB * (sx * (w2 - 0.08))
                    mesh.faceQuad(ia + up * 0.004, a + rtA * (sx * w2) + up * 0.004, b + rtB * (sx * w2) + up * 0.004,
                                  ib + up * 0.004, outward: up, color: ParkLook.steelLight)
                }
            }
            for sx: Float in [-1, 1] {
                mesh.faceQuad(a + rtA * (sx * w2), b + rtB * (sx * w2), bb + rtB * (sx * w2), ab + rtA * (sx * w2),
                              outward: rt * sx, color: trim)
                // Body down to the snow.
                var a0: SIMD3<Float> = a + rtA * (sx * bw2)
                var b0: SIMD3<Float> = b + rtB * (sx * bw2)
                a0.y = Float(ground(Double(a0.x), Double(a0.z))) - 0.05
                b0.y = Float(ground(Double(b0.x), Double(b0.z))) - 0.05
                let shade = ledge ? bodyC * Float(0.94 + 0.06 * ParkLook.hash(Double(i), sx > 0 ? 1 : 2, 3)) : bodyC
                mesh.faceQuad(a0, b0, bb + rtB * (sx * bw2), ab + rtA * (sx * bw2), outward: rt * sx, color: shade)
                if !ledge {
                    // Route-coloured stripe low on the body.
                    let sa = a0 + up * 0.12, sb = b0 + up * 0.12
                    let off: SIMD3<Float> = rt * (sx * 0.006)
                    mesh.faceQuad(a0 + off, b0 + off, sb + off, sa + off, outward: rt * sx, color: accent * 0.85)
                }
            }
        }
        // End caps.
        let n = pts.count
        for (i, j) in [(0, 1), (n - 1, n - 2)] {
            let p = v(pts[i])
            let rt = planRight(pts[min(i, j)], pts[max(i, j)])
            let fwd = simd_normalize(SIMD3<Float>(p.x - Float(pts[j].x), 0, p.z - Float(pts[j].z)))
            let g = Float(ground(pts[i].x, pts[i].z)) - 0.05
            func at(_ t: Float, _ y: Float) -> SIMD3<Float> { SIMD3<Float>(p.x, y, p.z) + rt * t }
            mesh.faceQuad(at(-bw2, g), at(bw2, g), at(bw2, p.y - slab), at(-bw2, p.y - slab),
                          outward: fwd, color: bodyC * 0.85)
            mesh.faceQuad(at(-w2, p.y - slab), at(w2, p.y - slab), at(w2, p.y), at(-w2, p.y),
                          outward: fwd, color: trim)
        }
        // Snow on-ramp wedge in front (ride-on).
        let s0 = pts[0], s1 = pts[1]
        let rt = planRight(s0, s1)
        let p0 = v(s0)
        let back: SIMD3<Float> = -simd_normalize(SIMD3<Float>(Float(s1.x - s0.x), 0, Float(s1.z - s0.z)))
        let top0 = p0.y - slab
        let g0 = Float(ground(s0.x, s0.z))
        let rise = max(0.1, top0 - g0)
        let wedgeLen: Float = max(1.2, rise * 3.2)
        let footX = Double(p0.x + back.x * wedgeLen), footZ = Double(p0.z + back.z * wedgeLen)
        let gf = Float(ground(footX, footZ))
        let foot = SIMD3<Float>(Float(footX), gf - 0.02, Float(footZ))
        let f0 = foot - rt * bw2, f1 = foot + rt * bw2
        let t0 = SIMD3<Float>(p0.x, top0, p0.z) - rt * bw2 + back * 0.01
        let t1 = SIMD3<Float>(p0.x, top0, p0.z) + rt * bw2 + back * 0.01
        let wn: SIMD3<Float> = simd_normalize(up * wedgeLen + back * (top0 - gf))
        mesh.faceQuad(f0, f1, t1, t0, outward: wn, color: ParkLook.rampSnow)
        mesh.faceTri(f0, t0, SIMD3<Float>(t0.x, g0 - 0.02, t0.z), outward: -rt, color: ParkLook.shadeSnow)
        mesh.faceTri(f1, t1, SIMD3<Float>(t1.x, g0 - 0.02, t1.z), outward: rt, color: ParkLook.shadeSnow)
    }

    // MARK: Shape extras

    /// Copings, wallride frames, pipe deck poles and berm flags for a shape.
    static func addShapeExtras(_ sh: TerrainShape, course: Course, accent: SIMD3<Float>, into mesh: inout ParkMesh,
                               glow: inout ParkMesh) {
        func surfaceY(_ s: Double, _ t: Double) -> (SIMD3<Float>, Double) {
            let p = sh.point(s: s, t: t)
            let y = course.terrainHeight(x: p.x, z: p.z)
            return (SIMD3<Float>(Float(p.x), Float(y), Float(p.z)), y)
        }
        switch sh.geometry {
        case .wall(let g) where sh.kind == .quarterpipe || sh.kind == .wallride:
            let half = g.length / 2
            let tEnd = half - g.endFade * 0.55
            guard tEnd > 0.5 else { return }
            let run = g.wall.run
            var line: [SIMD3<Float>] = []
            var t = -tEnd
            while t < tEnd + 1e-6 {
                let (p, _) = surfaceY(run + 0.02, t)
                line.append(p)
                t += 0.6
            }
            let inward = sh.point(s: -1, t: 0), here = sh.point(s: 0, t: 0)
            let toFace = simd_normalize(SIMD3<Float>(Float(inward.x - here.x), 0, Float(inward.z - here.z)))
            if sh.kind == .quarterpipe {
                // Steel coping pipe, half sunk into the lip.
                let cop = line.map { $0 + toFace * 0.03 - SIMD3<Float>(0, 0.035, 0) }
                mesh.sweep(cop, radius: 0.06, sides: 6, capStart: ParkLook.steelDark, capEnd: ParkLook.steelDark) { _, side in
                    side % 2 == 0 ? ParkLook.steelLight : ParkLook.steel
                }
            } else {
                // Wallride: a wooden cap and a post-and-rail frame behind the panel.
                let cap = line.map { $0 - SIMD3<Float>(0, 0.06, 0) }
                for i in 0..<(cap.count - 1) {
                    mesh.beam(from: cap[i], to: cap[i + 1], thickness: 0.16, color: ParkLook.woodDark)
                }
                var tt = -tEnd
                var prevTop: SIMD3<Float>?
                while tt < tEnd + 1e-6 {
                    let sPost = run + g.deck + max(g.back, 0.5) * 0.35
                    let (foot, _) = surfaceY(sPost, tt)
                    let (lip, _) = surfaceY(run + 0.02, tt)
                    let top = SIMD3<Float>(foot.x, lip.y + 0.5, foot.z)
                    mesh.beam(from: foot - SIMD3<Float>(0, 0.1, 0), to: top, thickness: 0.14, color: ParkLook.wood)
                    if let pt = prevTop { mesh.beam(from: pt, to: top, thickness: 0.1, color: ParkLook.woodLight) }
                    prevTop = top
                    tt += 2.4
                }
            }
        case .spine(let g):
            let tEnd = g.length / 2 - g.endFade * 0.55
            guard tEnd > 0.5 else { return }
            var line: [SIMD3<Float>] = []
            var t = -tEnd
            while t < tEnd + 1e-6 {
                let (p, _) = surfaceY(0, t)
                line.append(p - SIMD3<Float>(0, 0.045, 0))
                t += 0.6
            }
            mesh.sweep(line, radius: 0.06, sides: 6, capStart: ParkLook.steelDark, capEnd: ParkLook.steelDark) { _, side in
                side % 2 == 0 ? ParkLook.steelLight : ParkLook.steel
            }
        case .wall(let g) where sh.kind == .berm:
            // Pennants along the deck.
            let half = g.length / 2 - g.endFade
            guard half > 1 else { return }
            var t = -half
            var i = 0
            while t <= half {
                let (p, _) = surfaceY(g.wall.run + g.deck * 0.6, t)
                addPennant(&mesh, at: p, color: i % 2 == 0 ? accent : ParkLook.rampSnow)
                t += 7
                i += 1
            }
        case .halfpipe(let g):
            // Marker poles with little lamps along both decks.
            let dOut = g.floorWidth / 2 + g.wall.run + 1.6
            var s = g.entry
            var i = 0
            while s <= g.length - g.exit * 0.5 {
                for side in [-1.0, 1.0] {
                    let (p, _) = surfaceY(s, side * dOut)
                    let top: SIMD3<Float> = p + SIMD3<Float>(0, 1.6, 0)
                    mesh.beam(from: p - SIMD3<Float>(0, 0.1, 0), to: top, thickness: 0.1,
                              color: i % 2 == 0 ? ParkLook.fenceOrange : ParkLook.rampSnow)
                    if i % 2 == 0 {
                        glow.box(.onSlope(top + SIMD3<Float>(0, 0.12, 0)), center: .zero,
                                 size: SIMD3<Float>(0.24, 0.24, 0.24), color: ParkLook.glowWarm, bottom: true)
                    }
                }
                s += 14
                i += 1
            }
        case .bowl(let g):
            // Poles at the four corners of the deck.
            let a = g.length / 2 + g.wall.run + 1.5, b = g.width / 2 + g.wall.run + 1.5
            for (ss, tt) in [(-a, -b), (-a, b), (g.exitLength > 0 ? g.length / 2 : a, -b), (g.exitLength > 0 ? g.length / 2 : a, b)] {
                let (p, _) = surfaceY(ss, tt)
                let top: SIMD3<Float> = p + SIMD3<Float>(0, 1.6, 0)
                mesh.beam(from: p - SIMD3<Float>(0, 0.1, 0), to: top, thickness: 0.1, color: ParkLook.fenceOrange)
                glow.box(.onSlope(top + SIMD3<Float>(0, 0.12, 0)), center: .zero, size: SIMD3<Float>(0.24, 0.24, 0.24),
                         color: ParkLook.glowWarm, bottom: true)
            }
        default:
            break
        }
    }

    static func addPennant(_ mesh: inout ParkMesh, at p: SIMD3<Float>, color: SIMD3<Float>) {
        let top: SIMD3<Float> = p + SIMD3<Float>(0, 1.5, 0)
        mesh.beam(from: p - SIMD3<Float>(0, 0.1, 0), to: top, thickness: 0.05, color: ParkLook.postDark)
        mesh.faceTri(top, top - SIMD3<Float>(0, 0.45, 0), top + SIMD3<Float>(0.55, -0.2, 0.05),
                     outward: SIMD3<Float>(0, 0, 1), color: color)
    }

    // MARK: Routes

    struct Dash {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var color: SIMD3<Float>
    }

    /// Dashes in each route's colour down its path wherever the snow is flat and
    /// no feature is in the way: the routes read from far away.
    static func routeDashes(_ course: Course) -> [Dash] {
        let dashLen = 1.6, dashW = 0.4, spacing = 6.0
        var out: [Dash] = []
        var z = course.startZ - 10
        var row = 0
        while z > course.finishZ + 6 {
            var placed: [Double] = []
            for (gi, g) in course.guides.enumerated() {
                let x = g.x(atZ: z)
                guard abs(x) < course.halfWidth - 1.5 else { continue }
                guard !placed.contains(where: { abs($0 - x) < 1.2 }) else { continue }
                // Shared stretches alternate colours row by row.
                let sharing = course.guides.indices.filter { abs(course.guides[$0].x(atZ: z) - x) < 1.2 }
                if sharing.count > 1 && sharing[row % sharing.count] != gi { continue }
                guard routeClear(course, x: x, z: z) else { continue }
                placed.append(x)
                let x2 = g.x(atZ: z - dashLen)
                let a = SIMD3<Float>(Float(x), Float(course.baseHeight(atZ: z) + 0.03), Float(z))
                let b = SIMD3<Float>(Float(x2), Float(course.baseHeight(atZ: z - dashLen) + 0.03), Float(z - dashLen))
                let col = course.route(g.routeID).map { ParkLook.c($0.color) } ?? ParkLook.lineColor(g.line)
                // Dye soaked into the snow, not paint on top.
                out.append(Dash(a: a, b: b, color: col * 0.6 + ParkLook.runSnow * 0.4))
                _ = dashW
            }
            z -= spacing
            row += 1
        }
        return out
    }

    static func addDash(_ d: Dash, into m: inout ParkMesh) {
        let dir: SIMD3<Float> = d.b - d.a
        let side: SIMD3<Float> = simd_normalize(simd_cross(dir, SIMD3<Float>(0, 1, 0))) * 0.2
        // A chevron-ish dash: a quad with a pointed nose downhill.
        let nose: SIMD3<Float> = d.b + simd_normalize(dir) * 0.35
        m.faceQuad(d.a - side, d.a + side, d.b + side, d.b - side, outward: SIMD3<Float>(0, 1, 0), color: d.color)
        m.faceTri(d.b - side, d.b + side, nose, outward: SIMD3<Float>(0, 1, 0), color: d.color)
    }

    static func routeClear(_ course: Course, x: Double, z: Double) -> Bool {
        for dz in stride(from: 3.0, through: -4.5, by: -1.5) {
            for dx in [-0.6, 0.0, 0.6] where abs(course.relHeight(x: x + dx, z: z + dz)) > 0.005 {
                return false
            }
        }
        for ri in course.rails(nearX: x, z: z, radius: 5) {
            let c = course.rails[ri].closestPlan(x: x, z: z)
            if c.dist < course.rails[ri].width / 2 + 1.5 { return false }
        }
        return true
    }
}
