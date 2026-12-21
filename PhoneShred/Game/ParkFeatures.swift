import SceneKit
import simd

/// Feature geometry: free-standing kickers (hips, side hits, the classic kicker),
/// profiled rails and boxes, and the coloured route dashes painted on the snow.
/// Sculpted kickers (tables, gap, step-up / step-down) are part of the terrain mesh.
enum ParkFeatures {
    static func build(_ course: Course, into chunks: inout ParkChunks) {
        for k in course.kickers where !k.sculpted {
            let base = course.baseHeight(atZ: k.zStart)
            chunks.add(atZ: k.zStart) { addKicker(k, base: base, into: &$0) }
        }
        for r in course.rails {
            chunks.add(atZ: (r.zStart + r.zEnd) / 2) {
                addRail(r, ground: { course.terrainHeight(x: $0, z: $1) }, into: &$0)
            }
        }
        addRoutes(course, into: &chunks)
    }

    // MARK: Kickers

    /// A free-standing wedge, turned by its yaw, on its base height.
    /// `base` is the slope's pitch-profile height at the ramp foot (0 on a
    /// constant-pitch park); kicker heights are relative to it.
    static func addKicker(_ k: Kicker, base: Double = 0, into mesh: inout ParkMesh) {
        let sy = Float(sin(k.yaw)), cy = Float(cos(k.yaw))
        let fwd = SIMD3<Float>(sy, 0, -cy)       // riding direction
        let right = SIMD3<Float>(cy, 0, sy)      // across (+t)
        let foot = SIMD3<Float>(Float(k.x), Float(base + k.baseY), Float(k.zStart))
        let L = Float(k.length), H = Float(k.height), w2 = Float(k.width / 2)
        func p(_ s: Float, _ t: Float, _ h: Float) -> SIMD3<Float> { foot + fwd * s + right * t + SIMD3<Float>(0, h, 0) }

        let up = SIMD3<Float>(0, 1, 0)
        let a = p(0, -w2, 0), b = p(0, w2, 0)            // ramp foot
        let c = p(L, -w2, H), d = p(L, w2, H)            // lip
        let e = p(L, -w2, 0), f = p(L, w2, 0)            // back face base
        let rampN = simd_normalize(up * L - fwd * H)
        mesh.faceQuad(a, b, d, c, outward: rampN, color: ParkLook.rampSnow)
        mesh.faceTri(a, c, e, outward: -right, color: ParkLook.shadeSnow)
        mesh.faceTri(b, d, f, outward: right, color: ParkLook.shadeSnow)
        mesh.faceQuad(e, c, d, f, outward: fwd, color: ParkLook.shadeSnow * 0.92)

        // Orange lip stripe lying on the ramp, a hair above it.
        let lift = rampN * 0.03
        let s0 = L - 0.35
        let h0 = H * s0 / L
        mesh.faceQuad(p(s0, -w2, h0) + lift, p(s0, w2, h0) + lift, d + lift, c + lift,
                      outward: rampN, color: ParkLook.lipOrange)
        // Blue trim along the top of the back face.
        let out = fwd * 0.03
        mesh.faceQuad(c + out, d + out, p(L, w2, H - 0.14) + out, p(L, -w2, H - 0.14) + out,
                      outward: fwd, color: ParkLook.c(0.15, 0.35, 0.95))
        // Little marker poles at the lip corners so hips read from a distance.
        for t in [-w2 - 0.3, w2 + 0.3] {
            let base = p(L - 0.3, t, 0)
            mesh.beam(from: base, to: base + SIMD3<Float>(0, H + 0.9, 0), thickness: 0.08,
                      color: ParkLook.lineColor(k.line))
        }
    }

    // MARK: Rails and boxes

    /// Draws a rail / box along its 3D polyline (curved, kinked, rainbow and
    /// yawed rails included). `ground` gives the snow height under a point, so
    /// legs and box bodies reach the snow on pitched slopes and over ditches.
    static func addRail(_ r: Rail, ground: @escaping (Double, Double) -> Double, into mesh: inout ParkMesh) {
        let pts = r.points
        guard pts.count >= 2 else { return }
        func v(_ p: Vec3) -> SIMD3<Float> { SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)) }
        /// Unit plan vector to the rider's right of the segment a -> b.
        func side(_ a: Vec3, _ b: Vec3) -> SIMD3<Float> {
            let dx = b.x - a.x, dz = b.z - a.z
            let l = max(hypot(dx, dz), 1e-6)
            return SIMD3<Float>(Float(-dz / l), 0, Float(dx / l))
        }
        func groundY(_ p: Vec3) -> Float { Float(ground(p.x, p.z)) - 0.05 }

        if r.isBox {
            let w2 = Float(r.width / 2)
            let bw2 = w2 * 0.88
            let slab: Float = 0.06
            let down = SIMD3<Float>(0, slab, 0)
            for i in 0..<(pts.count - 1) {
                let a = v(pts[i]), b = v(pts[i + 1])
                let rt = side(pts[i], pts[i + 1])
                let ab = a - down, bb = b - down
                // Top slab (the sliding surface) following the profile.
                mesh.faceQuad(a - rt * w2, a + rt * w2, b + rt * w2, b - rt * w2,
                              outward: SIMD3<Float>(0, 1, 0), color: ParkLook.boxTop)
                for sx: Float in [-1, 1] {
                    mesh.faceQuad(a + rt * (sx * w2), b + rt * (sx * w2), bb + rt * (sx * w2), ab + rt * (sx * w2),
                                  outward: rt * sx, color: ParkLook.lipOrange)
                    // Body side down to the snow.
                    var a0 = a + rt * (sx * bw2), b0 = b + rt * (sx * bw2)
                    a0.y = groundY(pts[i]); b0.y = groundY(pts[i + 1])
                    mesh.faceQuad(a0, b0, bb + rt * (sx * bw2), ab + rt * (sx * bw2),
                                  outward: rt * sx, color: ParkLook.boxBody)
                }
            }
            // End caps.
            let n = pts.count
            for (i, j, dir) in [(0, 1, Float(1)), (n - 1, n - 2, Float(-1))] {
                let p = v(pts[i])
                let rt = side(pts[min(i, j)], pts[max(i, j)])
                let fwd = simd_normalize(SIMD3<Float>(p.x - Float(pts[j].x), 0, p.z - Float(pts[j].z)))
                let g = groundY(pts[i])
                func at(_ t: Float, _ y: Float) -> SIMD3<Float> { SIMD3<Float>(p.x, y, p.z) + rt * t }
                mesh.faceQuad(at(-bw2, g), at(bw2, g), at(bw2, p.y - slab), at(-bw2, p.y - slab),
                              outward: fwd, color: ParkLook.boxBody * 0.85)
                mesh.faceQuad(at(-w2, p.y - slab), at(w2, p.y - slab), at(w2, p.y), at(-w2, p.y),
                              outward: fwd, color: ParkLook.lipOrange)
                _ = dir
            }
            // Snow on-ramp wedge in front of the box (ride-on).
            let s0 = pts[0], s1 = pts[1]
            let rt = side(s0, s1)
            let p0 = v(s0)
            let back = -simd_normalize(SIMD3<Float>(Float(s1.x - s0.x), 0, Float(s1.z - s0.z)))
            let wedgeLen: Float = 1.6
            let footP = Vec3(s0.x + Double(back.x * wedgeLen), 0, s0.z + Double(back.z * wedgeLen))
            let gf = groundY(footP) + 0.05, g0 = groundY(s0) + 0.05
            let top0 = p0.y - slab
            let foot = SIMD3<Float>(p0.x, gf, p0.z) + back * wedgeLen
            let f0 = foot - rt * bw2, f1 = foot + rt * bw2
            let t0 = SIMD3<Float>(p0.x, top0, p0.z) - rt * bw2 + back * 0.01
            let t1 = SIMD3<Float>(p0.x, top0, p0.z) + rt * bw2 + back * 0.01
            let wn = simd_normalize(SIMD3<Float>(0, 1, 0) * wedgeLen + back * (top0 - gf))
            mesh.faceQuad(f0, f1, t1, t0, outward: wn, color: ParkLook.rampSnow)
            mesh.faceTri(f0, t0, SIMD3<Float>(t0.x, g0, t0.z), outward: -rt, color: ParkLook.shadeSnow)
            mesh.faceTri(f1, t1, SIMD3<Float>(t1.x, g0, t1.z), outward: rt, color: ParkLook.shadeSnow)
        } else {
            let t: Float = max(0.09, Float(r.width))
            let drop = SIMD3<Float>(0, t / 2, 0)
            for i in 0..<(pts.count - 1) {
                let a = v(pts[i]) - drop
                let b = v(pts[i + 1]) - drop
                // Overlap the joints a touch so kinks and curves don't show gaps.
                let dir = simd_normalize(b - a)
                mesh.beam(from: a - dir * 0.03, to: b + dir * 0.03, thickness: t, color: ParkLook.steel)
            }
            // Legs: at both ends and every ~5 m, with foot plates.
            let len = r.length
            let n = max(2, Int((len / 5).rounded(.up)) + 1)
            for i in 0..<n {
                let sl = 0.5 + (len - 1.0) * Double(i) / Double(n - 1)
                let p = r.point(at: sl)
                let g = Float(ground(p.x, p.z))
                let h = Float(p.y) - t - g
                guard h > 0.05 else { continue }
                let base = SIMD3<Float>(Float(p.x), g, Float(p.z))
                mesh.beam(from: base, to: base + SIMD3<Float>(0, h, 0), thickness: 0.06, color: ParkLook.steelDark,
                          up: SIMD3<Float>(0, 0, 1))
                mesh.box(.onSlope(base), center: SIMD3<Float>(0, 0.02, 0), size: SIMD3<Float>(0.5, 0.05, 0.3),
                         color: ParkLook.steelDark)
            }
            // Coloured end caps so the start of the rail reads from a distance.
            let p0 = v(pts[0]) - drop
            let yaw = Float(atan2(pts[1].x - pts[0].x, -(pts[1].z - pts[0].z)))
            mesh.box(.onSlope(p0, yaw: -yaw), center: SIMD3<Float>(0, 0, -0.15), size: SIMD3<Float>(0.13, 0.13, 0.3),
                     color: ParkLook.lineColor(r.line))
        }
    }

    // MARK: Routes

    /// Dashes in each line's colour painted down its path wherever the snow is
    /// flat and no feature is in the way: the routes read from far away.
    static func addRoutes(_ course: Course, into chunks: inout ParkChunks) {
        let dashLen = 1.5, dashW = 0.35, spacing = 6.0
        var z = course.startZ - 10
        while z > course.finishZ + 6 {
            var placed: [Double] = []
            for g in course.guides {
                let x = g.x(atZ: z)
                guard !placed.contains(where: { abs($0 - x) < 1.2 }) else { continue }
                guard routeClear(course, x: x, z: z) else { continue }
                placed.append(x)
                let x2 = g.x(atZ: z - dashLen)
                let a = SIMD3<Float>(Float(x), 0.025, Float(z))
                let b = SIMD3<Float>(Float(x2), 0.025, Float(z - dashLen))
                let side = simd_normalize(simd_cross(b - a, SIMD3<Float>(0, 1, 0))) * Float(dashW / 2)
                chunks.add(atZ: z) { m in
                    m.faceQuad(a - side, a + side, b + side, b - side, outward: SIMD3<Float>(0, 1, 0),
                               color: ParkLook.lineColor(g.line))
                }
            }
            z -= spacing
        }
    }

    private static func routeClear(_ course: Course, x: Double, z: Double) -> Bool {
        for dz in stride(from: 3.0, through: -4.5, by: -1.5) {
            for dx in [-0.6, 0.0, 0.6] where abs(course.groundHeight(x: x + dx, z: z + dz)) > 0.005 {
                return false
            }
        }
        for r in course.rails where abs(r.x - x) < 1.5 && z <= r.zStart + 4 && z >= r.zEnd - 3 {
            return false
        }
        return true
    }
}
