import SceneKit
import simd

/// The snow: one low-poly height mesh shaped by the course's terrain (tables,
/// gap ditch, step-up deck, landings, rollers, berms) plus the banks on either
/// side, split into z chunks.
///
/// The grid is non-uniform: besides a coarse base grid, every row and column
/// where a terrain shape changes slope (profile breakpoints, deck / skirt edges)
/// is added, so the flat-shaded faces match the physics surface exactly (sculpted
/// kicker ramps are drawn by this mesh, not by separate geometry).
///
/// Chunks never crack against each other: a shape that touches a chunk boundary
/// adds its columns to both chunks, bank columns are global, and noise only lives
/// on the banks (on global columns).
enum ParkTerrain {
    /// Half width of the mesh (the run plus its banks).
    static let meshHalfWidth = 64.0
    static let runStep = 4.0
    static let rowStep = 3.0

    /// A flattened bench cut into a bank (render only: physics never goes there).
    struct Pad {
        var minX: Double
        var maxX: Double
        var minZ: Double
        var maxZ: Double
        var y: Double
        var blend: Double = 4
    }

    /// Terrain mesh extent along z.
    static func zTop(_ course: Course) -> Double { course.startZ + 40 }
    static func zBottom(_ course: Course) -> Double { course.finishZ - 110 }

    /// Rendered snow height at (x, z): the physics terrain on the run, banks and
    /// pads outside it.
    static func height(_ course: Course, pads: [Pad], x: Double, z: Double) -> Double {
        let hw = course.halfWidth
        let terr = course.terrainHeight(x: x, z: z)
        guard abs(x) > hw else { return terr }
        var h = course.bankHeight(x: x) + terr
        if abs(x) > hw + 0.75 {
            h += ParkLook.hash(x, z, 7) * 0.3
        }
        for p in pads {
            let dx = max(p.minX - x, 0, x - p.maxX)
            let dz = max(p.minZ - z, 0, z - p.maxZ)
            let d = hypot(dx, dz)
            guard d < p.blend else { continue }
            let t = d / p.blend
            let s = t * t * (3 - 2 * t)
            h = lerp(p.y, h, s)
        }
        return h
    }

    // MARK: Grid lines

    private static func isStraight(_ m: Mound) -> Bool { abs(sin(m.yaw)) < 0.2 }
    private static func isSideways(_ m: Mound) -> Bool { abs(cos(m.yaw)) < 0.2 }

    /// Columns every chunk shares: the run's base grid, the run edge dye strip,
    /// bank columns, pad edges and sideways shapes (berms).
    static func globalColumns(_ course: Course, pads: [Pad]) -> [Double] {
        let hw = course.halfWidth
        let w = meshHalfWidth
        var xs: [Double] = []
        let n = max(1, Int((2 * hw / runStep).rounded(.up)))
        for i in 0...n { xs.append(-hw + 2 * hw * Double(i) / Double(n)) }
        for o in [1.0, 3.0, 5.5, 8.5, 12.0, 16.0, 21.0, 27.0, 34.0, 42.0] where hw + o < w - 1 {
            xs.append(hw + o)
            xs.append(-(hw + o))
        }
        xs += [w, -w, hw - 1.0, -(hw - 1.0)]
        for p in pads {
            xs += [p.minX, p.maxX, p.minX - p.blend, p.maxX + p.blend, p.minX - p.blend / 2, p.maxX + p.blend / 2]
        }
        for m in course.mounds where isSideways(m) {
            let dir = sin(m.yaw) >= 0 ? 1.0 : -1.0
            for s in m.breakpoints { xs.append(m.x + dir * s) }
        }
        return dedupe(xs.filter { abs($0) <= w })
    }

    /// Extra columns for straight shapes overlapping [bottom, top].
    static func chunkColumns(_ course: Course, bottom: Double, top: Double) -> [Double] {
        var xs: [Double] = []
        for m in course.mounds where isStraight(m) && m.minZ <= top && m.maxZ >= bottom {
            for e in [m.halfWidth, m.halfWidth + m.skirt] {
                xs.append(m.x - e)
                xs.append(m.x + e)
            }
            if m.knuckleS != nil {
                // Dye lines along the deck edges.
                xs.append(m.x - m.halfWidth + 0.6)
                xs.append(m.x + m.halfWidth - 0.6)
            }
        }
        // Terrain shapes (pipes, quarterpipes, spines, bowls, cliffs...): their
        // key lines plus fine sampling across curvy parts.
        let shapeXs = course.meshLines(minX: -meshHalfWidth, maxX: meshHalfWidth, minZ: bottom, maxZ: top, coarse: 1e9).xs
        xs += shapeXs.filter { abs($0) < meshHalfWidth - 1e-6 }
        return xs
    }

    /// Rows for chunk [bottom, top]: base grid + every z where a shape changes.
    static func chunkRows(_ course: Course, pads: [Pad], bottom: Double, top: Double) -> [Double] {
        var zs: [Double] = []
        var z = top
        while z > bottom + 0.5 {
            zs.append(z)
            z -= rowStep
        }
        zs.append(bottom)
        for m in course.mounds where m.minZ <= top + 1 && m.maxZ >= bottom - 1 {
            if isStraight(m) {
                let dir = cos(m.yaw) >= 0 ? 1.0 : -1.0
                for s in m.breakpoints { zs.append(m.z - dir * s) }
                if let k = m.knuckleS {
                    zs.append(m.z - dir * (k - 0.6))
                    zs.append(m.z - dir * (k + 0.6))
                }
            } else if isSideways(m) {
                for e in [m.halfWidth, m.halfWidth + m.skirt] {
                    zs.append(m.z - e)
                    zs.append(m.z + e)
                }
            }
        }
        // Terrain shapes: key lines and fine rows across their curvy parts.
        zs += course.meshLines(minX: -meshHalfWidth, maxX: meshHalfWidth, minZ: bottom, maxZ: top, coarse: 1e9).zs
        // Sculpted kickers: a row just below the lip for the orange lip stripe.
        for k in course.kickers where k.sculpted && abs(k.yaw) < 0.05 {
            zs.append(k.zStart - (k.length - 0.4))
        }
        zs += [course.finishZ, course.finishZ - 2.5]
        for p in pads {
            zs += [p.minZ, p.maxZ, p.minZ - p.blend, p.maxZ + p.blend]
        }
        // The chunk's edge rows are shared with its neighbours: always keep them exact.
        let inside = zs.filter { $0 < top - 1e-6 && $0 > bottom + 1e-6 }
        return Array(merge(pinned: [top, bottom], extra: inside).reversed())
    }

    private static func dedupe(_ v: [Double]) -> [Double] {
        var out: [Double] = []
        for x in v.sorted() where out.last.map({ x - $0 > 0.01 }) ?? true {
            out.append(x)
        }
        return out
    }

    /// `pinned` values are kept exactly; `extra` values are added unless they sit
    /// within 1 cm of something already there. Sorted ascending.
    static func merge(pinned: [Double], extra: [Double]) -> [Double] {
        var out = dedupe(pinned)
        for x in dedupe(extra) where !out.contains(where: { abs($0 - x) <= 0.01 }) {
            out.append(x)
        }
        return out.sorted()
    }

    // MARK: Build

    static func build(_ course: Course, pads: [Pad], into chunks: inout ParkChunks) {
        let gCols = globalColumns(course, pads: pads)
        let top = zTop(course), bottom = zBottom(course)
        var i = 0
        while true {
            let r = chunks.range(i)
            if r.top <= bottom { break }
            let cBottom = max(r.bottom, bottom)
            let xs = merge(pinned: gCols, extra: chunkColumns(course, bottom: cBottom, top: r.top).filter {
                abs($0) <= meshHalfWidth
            })
            let zs = chunkRows(course, pads: pads, bottom: cBottom, top: min(r.top, top))
            chunks.add(chunk: i) { mesh in
                buildGrid(course, pads: pads, xs: xs, zs: zs, into: &mesh)
            }
            i += 1
        }
    }

    private static func buildGrid(_ course: Course, pads: [Pad], xs: [Double], zs: [Double], into mesh: inout ParkMesh) {
        guard xs.count >= 2, zs.count >= 2 else { return }
        var h = [[Double]](repeating: [Double](repeating: 0, count: xs.count), count: zs.count)
        for j in zs.indices {
            for i in xs.indices {
                h[j][i] = height(course, pads: pads, x: xs[i], z: zs[j])
            }
        }
        for j in 0..<(zs.count - 1) {
            for i in 0..<(xs.count - 1) {
                let x0 = Float(xs[i]), x1 = Float(xs[i + 1])
                let z0 = Float(zs[j]), z1 = Float(zs[j + 1])
                let p00 = SIMD3<Float>(x0, Float(h[j][i]), z0)
                let p10 = SIMD3<Float>(x1, Float(h[j][i + 1]), z0)
                let p01 = SIMD3<Float>(x0, Float(h[j + 1][i]), z1)
                let p11 = SIMD3<Float>(x1, Float(h[j + 1][i + 1]), z1)
                let cx = (xs[i] + xs[i + 1]) / 2
                let cz = (zs[j] + zs[j + 1]) / 2
                let raised = max(abs(h[j][i]), abs(h[j][i + 1]), abs(h[j + 1][i]), abs(h[j + 1][i + 1])) > 0.02
                // Alternate the diagonal for a less regular low-poly look (on flat
                // snow); shapes keep one diagonal so their faces stay true.
                let tris: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)]
                if (i + j) % 2 == 0 || raised {
                    tris = [(p00, p10, p11), (p00, p11, p01)]
                } else {
                    tris = [(p00, p10, p01), (p10, p11, p01)]
                }
                for (k, t) in tris.enumerated() {
                    let n = simd_normalize(simd_cross(t.1 - t.0, t.2 - t.0))
                    let ny = abs(n.y)
                    let color = faceColor(course, cx: cx, cz: cz, raised: raised, ny: ny, i: i, j: j, k: k)
                    mesh.upTri(t.0, t.1, t.2, color: color)
                }
            }
        }
    }

    private static func faceColor(_ course: Course, cx: Double, cz: Double, raised: Bool, ny: Float,
                                  i: Int, j: Int, k: Int) -> SIMD3<Float> {
        let hw = course.halfWidth
        let v = Float(ParkLook.hash(cx, cz, UInt64(k + 1))) * 0.03
        let checker: Float = (i + j) % 2 == 0 ? 0.975 : 1.0
        let jitter = SIMD3<Float>(v, v, 0)

        if abs(cx) > hw {
            let bv = Float(ParkLook.hash(cx, cz, 11)) * 0.05
            return (ParkLook.bankSnow + SIMD3<Float>(bv, bv, bv * 0.5)) * checker
        }
        if abs(cx) > hw - 1.0 { return ParkLook.dyeBlue + jitter }
        if cz < course.finishZ && cz > course.finishZ - 2.5 { return ParkLook.finishRed + jitter }

        // Sculpted kicker ramps: bright groomed snow, orange stripe at the lip.
        for kk in course.kickers where kk.sculpted {
            let l = kk.local(x: cx, z: cz)
            guard abs(l.t) <= kk.width / 2, l.s >= 0, l.s <= kk.length else { continue }
            if l.s > kk.length - 0.4 { return ParkLook.lipOrange }
            return ParkLook.rampSnow + jitter * 0.5
        }
        if raised {
            for m in course.mounds {
                guard cx >= m.minX, cx <= m.maxX, cz >= m.minZ, cz <= m.maxZ else { continue }
                let l = m.local(x: cx, z: cz)
                if let kn = m.knuckleS, abs(l.t) <= m.halfWidth {
                    if abs(l.s - kn) < 0.6 { return ParkLook.knuckleDye }
                    // Deck edge dye lines.
                    if abs(l.t) > m.halfWidth - 0.6, let ds = m.deckStartS, l.s > ds, l.s < kn {
                        return ParkLook.knuckleDye * 1.1
                    }
                }
            }
            // Steeper faces pick up a cold shade (reads as form at night).
            let steep = clamp(Double(1 - ny) * 4, 0, 0.6)
            let base = ParkLook.parkSnow + (ParkLook.shadeSnow - ParkLook.parkSnow) * Float(steep)
            return base + jitter
        }
        return ParkLook.runSnow * checker + jitter
    }
}
