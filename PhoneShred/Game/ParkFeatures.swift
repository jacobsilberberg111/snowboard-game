import SceneKit
import simd

/// Feature geometry: free-standing kickers (hips, side hits, the classic kicker),
/// profiled rails and boxes, and the coloured route dashes painted on the snow.
/// Sculpted kickers (tables, gap, step-up / step-down) are part of the terrain mesh.
enum ParkFeatures {
    static func build(_ course: Course, into chunks: inout ParkChunks) {
        for k in course.kickers where !k.sculpted {
            chunks.add(atZ: k.zStart) { addKicker(k, into: &$0) }
        }
        for r in course.rails {
            chunks.add(atZ: (r.zStart + r.zEnd) / 2) { addRail(r, into: &$0) }
        }
        addRoutes(course, into: &chunks)
    }

    // MARK: Kickers

    /// A free-standing wedge, turned by its yaw, on its base height.
    static func addKicker(_ k: Kicker, into mesh: inout ParkMesh) {
        let sy = Float(sin(k.yaw)), cy = Float(cos(k.yaw))
        let fwd = SIMD3<Float>(sy, 0, -cy)       // riding direction
        let right = SIMD3<Float>(cy, 0, sy)      // across (+t)
        let foot = SIMD3<Float>(Float(k.x), Float(k.baseY), Float(k.zStart))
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

    static func addRail(_ r: Rail, into mesh: inout ParkMesh) {
        let x = Float(r.x)
        let knots = r.knots
        guard knots.count >= 2 else { return }
        func top(_ k: RailKnot) -> SIMD3<Float> { SIMD3<Float>(x, Float(k.h), Float(k.z)) }

        if r.isBox {
            let w2 = Float(r.width / 2)
            let bw2 = w2 * 0.88
            let slab: Float = 0.06
            for i in 0..<(knots.count - 1) {
                let a = top(knots[i]), b = top(knots[i + 1])
                // Top slab (the sliding surface) following the profile.
                let at = a, bt = b, ab = a - SIMD3<Float>(0, slab, 0), bb = b - SIMD3<Float>(0, slab, 0)
                mesh.faceQuad(at + SIMD3<Float>(-w2, 0, 0), at + SIMD3<Float>(w2, 0, 0),
                              bt + SIMD3<Float>(w2, 0, 0), bt + SIMD3<Float>(-w2, 0, 0),
                              outward: SIMD3<Float>(0, 1, 0), color: ParkLook.boxTop)
                for sx: Float in [-1, 1] {
                    mesh.faceQuad(at + SIMD3<Float>(sx * w2, 0, 0), bt + SIMD3<Float>(sx * w2, 0, 0),
                                  bb + SIMD3<Float>(sx * w2, 0, 0), ab + SIMD3<Float>(sx * w2, 0, 0),
                                  outward: SIMD3<Float>(sx, 0, 0), color: ParkLook.lipOrange)
                    // Body side down to the snow.
                    let a0 = SIMD3<Float>(x + sx * bw2, -0.05, a.z), b0 = SIMD3<Float>(x + sx * bw2, -0.05, b.z)
                    mesh.faceQuad(a0, b0, SIMD3<Float>(x + sx * bw2, bb.y, b.z), SIMD3<Float>(x + sx * bw2, ab.y, a.z),
                                  outward: SIMD3<Float>(sx, 0, 0), color: ParkLook.boxBody)
                }
            }
            // End caps.
            for (k, dir) in [(knots.first!, Float(1)), (knots.last!, Float(-1))] {
                let z = Float(k.z), h = Float(k.h)
                mesh.faceQuad(SIMD3<Float>(x - bw2, -0.05, z), SIMD3<Float>(x + bw2, -0.05, z),
                              SIMD3<Float>(x + bw2, h - slab, z), SIMD3<Float>(x - bw2, h - slab, z),
                              outward: SIMD3<Float>(0, 0, dir), color: ParkLook.boxBody * 0.85)
                mesh.faceQuad(SIMD3<Float>(x - w2, h - slab, z), SIMD3<Float>(x + w2, h - slab, z),
                              SIMD3<Float>(x + w2, h, z), SIMD3<Float>(x - w2, h, z),
                              outward: SIMD3<Float>(0, 0, dir), color: ParkLook.lipOrange)
            }
            // Snow on-ramp wedge in front of the box (ride-on).
            let s = knots[0]
            let z0 = Float(s.z), h0 = Float(s.h) - slab
            let wedgeLen: Float = 1.6
            let f0 = SIMD3<Float>(x - bw2, 0, z0 + wedgeLen), f1 = SIMD3<Float>(x + bw2, 0, z0 + wedgeLen)
            let t0 = SIMD3<Float>(x - bw2, h0, z0 + 0.01), t1 = SIMD3<Float>(x + bw2, h0, z0 + 0.01)
            let wn = simd_normalize(SIMD3<Float>(0, wedgeLen, h0))
            mesh.faceQuad(f0, f1, t1, t0, outward: wn, color: ParkLook.rampSnow)
            mesh.faceTri(f0, t0, SIMD3<Float>(x - bw2, 0, z0 + 0.01), outward: SIMD3<Float>(-1, 0, 0), color: ParkLook.shadeSnow)
            mesh.faceTri(f1, t1, SIMD3<Float>(x + bw2, 0, z0 + 0.01), outward: SIMD3<Float>(1, 0, 0), color: ParkLook.shadeSnow)
        } else {
            let t: Float = max(0.09, Float(r.width))
            for i in 0..<(knots.count - 1) {
                let a = top(knots[i]) - SIMD3<Float>(0, t / 2, 0)
                let b = top(knots[i + 1]) - SIMD3<Float>(0, t / 2, 0)
                // Overlap the joints a touch so kinks don't show gaps.
                let dir = simd_normalize(b - a)
                mesh.beam(from: a - dir * 0.03, to: b + dir * 0.03, thickness: t, color: ParkLook.steel)
            }
            // Legs: at both ends and every ~5 m, with foot plates.
            let len = r.length
            let n = max(2, Int((len / 5).rounded(.up)) + 1)
            for i in 0..<n {
                let zl = r.zStart - 0.5 - (len - 1.0) * Double(i) / Double(n - 1)
                let h = Float(r.height(atZ: zl)) - t
                guard h > 0.05 else { continue }
                let base = SIMD3<Float>(x, 0, Float(zl))
                mesh.beam(from: base, to: base + SIMD3<Float>(0, h, 0), thickness: 0.06, color: ParkLook.steelDark,
                          up: SIMD3<Float>(0, 0, 1))
                mesh.box(.onSlope(base), center: SIMD3<Float>(0, 0.02, 0), size: SIMD3<Float>(0.5, 0.05, 0.3),
                         color: ParkLook.steelDark)
            }
            // Coloured end caps so the start of the rail reads from a distance.
            if let k0 = knots.first {
                let p0 = top(k0) - SIMD3<Float>(0, t / 2, 0)
                mesh.box(.onSlope(p0), center: SIMD3<Float>(0, 0, -0.15), size: SIMD3<Float>(0.13, 0.13, 0.3),
                         color: ParkLook.lineColor(r.line))
            }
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
