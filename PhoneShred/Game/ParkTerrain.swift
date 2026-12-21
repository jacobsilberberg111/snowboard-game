import SceneKit
import simd

/// The snow: one flat-shaded height mesh over the run and its banks, shaped by
/// the course's terrain (table family mounds and every analytic shape: pipes,
/// quarters, bowls, spines, balls, cliffs, pillows, gullies, moguls...).
///
/// The mesh is built from 8 m tiles. Each tile is its own small tensor grid:
///  * coarse lines on open snow (2.7 m on the run, 4 m on the banks);
///  * adaptive lines where shapes curve: the tile probes the shapes' analytic
///    gradients on a 0.5 m lattice and spaces lines so each facet stays within
///    ~1 cm of the true surface and no facet spans more than ~0.5 m of arc
///    (so pipe walls look round, the coping is crisp, flat floors stay cheap);
///  * every key line (toe, coping, deck edge, knuckle, lip...) exactly, for
///    axis-aligned shapes, so dye lines and lips land on the physics.
/// Neighbouring tiles share their edge vertices (the union of both sides'
/// lines, cells on the border are fanned from their centre), so there are no
/// cracks between tiles or between chunks, even where resolutions differ.
enum ParkTerrain {
    /// A flattened bench cut into a bank (render only: physics never goes there).
    struct Pad {
        var minX: Double
        var maxX: Double
        var minZ: Double
        var maxZ: Double
        var y: Double
        var blend: Double = 4
    }

    /// Width of the banks drawn beyond the run on each side.
    static let bankWidth = 30.0
    static let tileZ = 8.0

    /// Half width of the mesh (the run plus its banks).
    static func meshHalfWidth(_ course: Course) -> Double { course.halfWidth + bankWidth }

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
            h = lerp(p.y + course.baseHeight(atZ: z), h, s)
        }
        return h
    }
}

/// Tile layout and per-tile meshing. Immutable after init: chunk builders on
/// background threads share one instance.
struct TerrainMesher {
    let course: Course
    let pads: [ParkTerrain.Pad]
    let hw: Double
    let W: Double
    /// Tile column edges (ascending x) and row edges (descending z).
    let xEdges: [Double]
    let zEdges: [Double]
    private let shapeGrid: SpatialGrid
    private let moundGrid: SpatialGrid
    private let shapeBoxes: [(minX: Double, maxX: Double, minZ: Double, maxZ: Double)]
    /// Key lines that aren't tied to one shape (run edge, dye strip, banks, pads,
    /// legacy mounds, kicker lips, finish line). Sorted ascending.
    /// A key line at `v` (x for globalX, z for globalZ), applying where the other
    /// coordinate is within lo...hi.
    struct KeyLine { var v: Double; var lo: Double; var hi: Double }
    private let globalX: [KeyLine]
    private let globalZ: [KeyLine]

    var tileCols: Int { xEdges.count - 1 }
    var tileRows: Int { zEdges.count - 1 }

    static let runCoarse = 8.0 / 3.0
    static let bankCoarse = 4.0
    static let probe = 0.5

    init(course: Course, pads: [ParkTerrain.Pad]) {
        self.course = course
        self.pads = pads
        hw = course.halfWidth
        W = ParkTerrain.meshHalfWidth(course)
        // Columns: equal ~8 m tiles across the run, widening tiles on the banks.
        var xe: [Double] = []
        let nRun = max(2, Int((2 * hw / 8).rounded()))
        for i in 0...nRun { xe.append(-hw + 2 * hw * Double(i) / Double(nRun)) }
        var bank: [Double] = []
        var o = 0.0
        for step in [6.0, 8.0, 8.0, 8.0] where o < ParkTerrain.bankWidth - 0.1 {
            o = min(ParkTerrain.bankWidth, o + step)
            bank.append(o)
        }
        let h0 = course.halfWidth
        xe = bank.reversed().map { -(h0 + $0) } + xe + bank.map { h0 + $0 }
        xEdges = xe
        var ze: [Double] = []
        let top = ParkTerrain.zTop(course), bottom = ParkTerrain.zBottom(course)
        var z = top
        while z > bottom + 0.5 {
            ze.append(z)
            z -= ParkTerrain.tileZ
        }
        ze.append(bottom)
        zEdges = ze

        let boxes = course.shapes.map { (minX: $0.minX, maxX: $0.maxX, minZ: $0.minZ, maxZ: $0.maxZ) }
        shapeBoxes = boxes
        shapeGrid = SpatialGrid(boxes: boxes, cell: 8)
        moundGrid = SpatialGrid(boxes: course.mounds.map { (minX: $0.minX, maxX: $0.maxX, minZ: $0.minZ, maxZ: $0.maxZ) },
                                cell: 8)

        // Key lines (breaks the surface must have a vertex row on), each with the
        // extent it applies to so a mound's edges don't add lines across the whole park.
        let all = (lo: -Double.infinity, hi: Double.infinity)
        var gx: [KeyLine] = [hw, -hw, hw - 1, -(hw - 1)].map { KeyLine(v: $0, lo: all.lo, hi: all.hi) }
        for off in [1.0, 3.0, 5.5, 8.5, 12.0, 16.0, 21.0, 27.0] where off < ParkTerrain.bankWidth - 1 {
            gx += [KeyLine(v: hw + off, lo: all.lo, hi: all.hi), KeyLine(v: -(hw + off), lo: all.lo, hi: all.hi)]
        }
        var gz: [KeyLine] = [KeyLine(v: course.finishZ, lo: all.lo, hi: all.hi),
                             KeyLine(v: course.finishZ - 2.5, lo: all.lo, hi: all.hi)]
        for p in pads {
            let zr = (lo: p.minZ - p.blend - 1, hi: p.maxZ + p.blend + 1)
            let xr = (lo: p.minX - p.blend - 1, hi: p.maxX + p.blend + 1)
            for v in [p.minX, p.maxX, p.minX - p.blend, p.maxX + p.blend, p.minX - p.blend / 2, p.maxX + p.blend / 2] {
                gx.append(KeyLine(v: v, lo: zr.lo, hi: zr.hi))
            }
            for v in [p.minZ, p.maxZ, p.minZ - p.blend, p.maxZ + p.blend] { gz.append(KeyLine(v: v, lo: xr.lo, hi: xr.hi)) }
        }
        for m in course.mounds {
            let zr = (lo: m.minZ - 1, hi: m.maxZ + 1), xr = (lo: m.minX - 1, hi: m.maxX + 1)
            func X(_ v: Double) { gx.append(KeyLine(v: v, lo: zr.lo, hi: zr.hi)) }
            func Z(_ v: Double) { gz.append(KeyLine(v: v, lo: xr.lo, hi: xr.hi)) }
            if abs(sin(m.yaw)) < 0.2 {
                let dir = cos(m.yaw) >= 0 ? 1.0 : -1.0
                for s in m.breakpoints { Z(m.z - dir * s) }
                if let k = m.knuckleS {
                    Z(m.z - dir * (k - 0.6))
                    Z(m.z - dir * (k + 0.6))
                }
                for e in [m.halfWidth, m.halfWidth + m.skirt] { X(m.x - e); X(m.x + e) }
                if m.knuckleS != nil { X(m.x - m.halfWidth + 0.6); X(m.x + m.halfWidth - 0.6) }
            } else if abs(cos(m.yaw)) < 0.2 {
                let dir = sin(m.yaw) >= 0 ? 1.0 : -1.0
                for s in m.breakpoints { X(m.x + dir * s) }
                for e in [m.halfWidth, m.halfWidth + m.skirt] { Z(m.z - e); Z(m.z + e) }
            }
        }
        for k in course.kickers where k.sculpted && abs(k.yaw) < 0.05 {
            let xr = (lo: k.x - k.width / 2 - 2, hi: k.x + k.width / 2 + 2)
            gz.append(KeyLine(v: k.zStart - (k.length - 0.4), lo: xr.lo, hi: xr.hi))
            gz.append(KeyLine(v: k.zStart - k.length, lo: xr.lo, hi: xr.hi))
        }
        globalX = gx.sorted { $0.v < $1.v }
        globalZ = gz.sorted { $0.v < $1.v }
    }

    func tileBounds(_ i: Int, _ j: Int) -> (x0: Double, x1: Double, zTop: Double, zBot: Double) {
        (xEdges[i], xEdges[i + 1], zEdges[j], zEdges[j + 1])
    }

    func shapes(minX: Double, maxX: Double, minZ: Double, maxZ: Double) -> [Int] {
        shapeGrid.items(minX: minX, maxX: maxX, minZ: minZ, maxZ: maxZ).filter { k in
            let b = shapeBoxes[k]
            return b.maxX >= minX && b.minX <= maxX && b.maxZ >= minZ && b.minZ <= maxZ
        }
    }

    func mounds(minX: Double, maxX: Double, minZ: Double, maxZ: Double) -> [Int] {
        moundGrid.items(minX: minX, maxX: maxX, minZ: minZ, maxZ: maxZ).filter { k in
            let m = course.mounds[k]
            return m.maxX >= minX && m.minX <= maxX && m.maxZ >= minZ && m.minZ <= maxZ
        }
    }

    // MARK: Lines

    struct Lines {
        var xs: [Double]    // ascending, first / last = tile edges
        var zs: [Double]    // descending, first / last = tile edges
    }

    /// Spacing (m, horizontal) the surface needs between two probes whose
    /// gradients along the axis are g0, g1, `p` apart. `.infinity` = flat enough.
    @inline(__always) static func need(_ g0: Double, _ g1: Double, _ p: Double, quality: Double) -> Double {
        let curv = abs(g1 - g0) / p
        if curv < 0.03 { return .infinity }
        let gm = max(abs(g0), abs(g1))
        let q = 1 + gm * gm
        let kappa = curv / (q * q.squareRoot())
        let arc = min(0.6 * quality, (8 * 0.018 * quality / max(kappa, 1e-6)).squareRoot())
        return max(0.06 * quality, arc / q.squareRoot())
    }

    /// Lines from `lo` to `hi` (ascending), each step no longer than `coarse` nor
    /// the need of any probe interval it spans.
    static func march(_ lo: Double, _ hi: Double, coarse: Double, need: [Double], p: Double) -> [Double] {
        let span = hi - lo
        if need.allSatisfy({ $0 >= coarse }) {
            let n = max(1, Int((span / coarse).rounded(.up)))
            return (0...n).map { lo + span * Double($0) / Double(n) }
        }
        var out: [Double] = [lo]
        var x = lo
        while true {
            var step = coarse
            var k = max(0, Int(((x - lo) / p).rounded(.down)))
            while k < need.count && lo + Double(k) * p < x + step {
                step = min(step, need[k])
                k += 1
            }
            if x + step >= hi - 0.3 * step { break }
            x += step
            out.append(x)
        }
        out.append(hi)
        return out
    }

    /// Union of `base` with `extra` (sorted ascending), dropping extras within
    /// `tol` of a kept value; `base`'s first and last are always kept.
    static func mergeLines(_ base: [Double], _ extra: [Double], lo: Double, hi: Double, tol: Double = 0.025) -> [Double] {
        var all = base
        for e in extra where e > lo + tol && e < hi - tol { all.append(e) }
        all.sort()
        var out: [Double] = []
        for v in all {
            if let last = out.last, v - last < tol {
                // Keep the exact extra (key) line over a marched one.
                if extra.contains(where: { abs($0 - v) < 1e-9 }) && last != lo { out[out.count - 1] = v }
                continue
            }
            out.append(v)
        }
        if out.last != hi {
            if let last = out.last, hi - last < tol, out.count > 1 { out[out.count - 1] = hi } else { out.append(hi) }
        }
        out[0] = lo
        return out
    }

    /// The lines of tile (i, j). Pure function of the course: neighbours computing
    /// each other's lines get identical results.
    func lines(_ i: Int, _ j: Int, quality: Double = 1) -> Lines {
        let b = tileBounds(i, j)
        let onRun = abs((b.x0 + b.x1) / 2) < hw
        let coarseX = (onRun ? TerrainMesher.runCoarse : TerrainMesher.bankCoarse) * (quality > 1 ? 1.5 : 1)
        let coarseZ = coarseX
        // (Shapes can sit out on the banks too: walls, cliffs, berms leaning on them.)
        let shp = shapes(minX: b.x0 - 0.5, maxX: b.x1 + 0.5, minZ: b.zBot - 0.5, maxZ: b.zTop + 0.5)
        let p = TerrainMesher.probe
        let nx = max(1, Int(((b.x1 - b.x0) / p).rounded(.up)))
        let nz = max(1, Int(((b.zTop - b.zBot) / p).rounded(.up)))
        let px = (b.x1 - b.x0) / Double(nx), pz = (b.zTop - b.zBot) / Double(nz)
        var needX = [Double](repeating: .infinity, count: nx)
        var needZ = [Double](repeating: .infinity, count: nz)
        if !shp.isEmpty {
            var gx = [Double](repeating: 0, count: (nx + 1) * (nz + 1))
            var gz = gx
            for r in 0...nz {
                let z = b.zTop - Double(r) * pz
                for k in 0...nx {
                    let x = b.x0 + Double(k) * px
                    var hx = 0.0, hz = 0.0
                    for si in shp {
                        let e = course.shapes[si].eval(x: x, z: z)
                        hx += e.hx
                        hz += e.hz
                    }
                    gx[r * (nx + 1) + k] = hx
                    gz[r * (nx + 1) + k] = hz
                }
            }
            for r in 0...nz {
                for k in 0..<nx {
                    let n = TerrainMesher.need(gx[r * (nx + 1) + k], gx[r * (nx + 1) + k + 1], px, quality: quality)
                    if n < needX[k] { needX[k] = n }
                }
            }
            for r in 0..<nz {
                for k in 0...nx {
                    let n = TerrainMesher.need(gz[r * (nx + 1) + k], gz[(r + 1) * (nx + 1) + k], pz, quality: quality)
                    if n < needZ[r] { needZ[r] = n }
                }
            }
        }
        let xsM = TerrainMesher.march(b.x0, b.x1, coarse: coarseX, need: needX, p: px)
        // z runs downward: march in "distance below the tile top".
        let dz = TerrainMesher.march(0, b.zTop - b.zBot, coarse: coarseZ, need: needZ, p: pz)
        let zsM = dz.map { b.zTop - $0 }.reversed().map { $0 }   // ascending

        var kx: [Double] = []
        var kz: [Double] = []
        for l in globalX where l.v > b.x0 && l.v < b.x1 && l.hi > b.zBot && l.lo < b.zTop { kx.append(l.v) }
        for l in globalZ where l.v > b.zBot && l.v < b.zTop && l.hi > b.x0 && l.lo < b.x1 { kz.append(l.v) }
        for si in shp {
            let sh = course.shapes[si]
            let c = abs(cos(sh.yaw)), sn = abs(sin(sh.yaw))
            guard c > 0.999 || sn > 0.999 else { continue }
            let k = sh.keyLines
            for s in k.s {
                let pt = sh.point(s: s, t: 0)
                if c > 0.999 { kz.append(pt.z) } else { kx.append(pt.x) }
            }
            for t in k.t {
                let pt = sh.point(s: 0, t: t)
                if c > 0.999 { kx.append(pt.x) } else { kz.append(pt.z) }
            }
        }
        let xs = TerrainMesher.mergeLines(xsM, kx.sorted(), lo: b.x0, hi: b.x1)
        let zsAsc = TerrainMesher.mergeLines(zsM, kz.sorted(), lo: b.zBot, hi: b.zTop)
        return Lines(xs: xs, zs: Array(zsAsc.reversed()))
    }

    // MARK: Meshing

    /// Meshes tiles [i0, i1) x [j0, j1) into `mesh`. `memo` caches tile lines
    /// (neighbours' lines are needed for the shared edges).
    func build(cols i0: Int, _ i1: Int, rows j0: Int, _ j1: Int, quality: Double = 1, into mesh: inout ParkMesh) {
        var memo: [Int: Lines] = [:]
        func L(_ i: Int, _ j: Int) -> Lines {
            let key = j * 10_000 + i
            if let l = memo[key] { return l }
            let l = lines(i, j, quality: quality)
            memo[key] = l
            return l
        }
        for j in j0..<j1 {
            for i in i0..<i1 {
                let own = L(i, j)
                let top = j > 0 ? union(own.xs, L(i, j - 1).xs) : own.xs
                let bot = j < tileRows - 1 ? union(own.xs, L(i, j + 1).xs) : own.xs
                let left = i > 0 ? union(own.zs.reversed(), L(i - 1, j).zs.reversed()) : own.zs.reversed()
                let right = i < tileCols - 1 ? union(own.zs.reversed(), L(i + 1, j).zs.reversed()) : own.zs.reversed()
                meshTile(i, j, own, top: top, bottom: bot, left: left, right: right, into: &mesh)
            }
        }
    }

    private func union(_ a: [Double], _ b: [Double]) -> [Double] {
        var out = a
        for v in b where !a.contains(where: { abs($0 - v) < 1e-7 }) { out.append(v) }
        return out.sorted()
    }

    private func h(_ x: Double, _ z: Double) -> Double { ParkTerrain.height(course, pads: pads, x: x, z: z) }

    /// Points of `edge` strictly between a and b (ascending a < b).
    @inline(__always) private func between(_ edge: [Double], _ a: Double, _ b: Double) -> [Double] {
        edge.filter { $0 > a + 1e-7 && $0 < b - 1e-7 }
    }

    /// Ambient occlusion per grid vertex from the local curvature of the snow:
    /// concave spots (pipe and bowl transitions, toes of walls and landings,
    /// gully floors, the bottom of every dip) darken, open snow stays at 1.
    /// The stencil reaches >= 0.7 m either side (grid lines where available,
    /// direct samples past the tile edge) so fine tessellation doesn't make it noisy.
    private func occlusion(_ xs: [Double], _ zs: [Double], _ hh: [Double]) -> [Float] {
        let nx = xs.count, nz = zs.count
        let reach = 0.7
        var out = [Float](repeating: 1, count: nx * nz)
        // Base pitch is concave / convex at pitch changes: measure relative to it.
        for r in 0..<nz {
            let z = zs[r]
            var up = r - 1
            while up >= 0 && zs[up] - z < reach { up -= 1 }
            var dn = r + 1
            while dn < nz && z - zs[dn] < reach { dn += 1 }
            for k in 0..<nx {
                let x = xs[k]
                let h0 = hh[r * nx + k]
                var lf = k - 1
                while lf >= 0 && x - xs[lf] < reach { lf -= 1 }
                var rt = k + 1
                while rt < nx && xs[rt] - x < reach { rt += 1 }
                let (xl, hl) = lf >= 0 ? (xs[lf], hh[r * nx + lf]) : (x - reach, h(x - reach, z))
                let (xr, hr) = rt < nx ? (xs[rt], hh[r * nx + rt]) : (x + reach, h(x + reach, z))
                let (zu, hu) = up >= 0 ? (zs[up], hh[up * nx + k]) : (z + reach, h(x, z + reach))
                let (zd, hd) = dn < nz ? (zs[dn], hh[dn * nx + k]) : (z - reach, h(x, z - reach))
                let d0 = x - xl, d1 = xr - x
                let cxx = 2 * ((hr - h0) / d1 - (h0 - hl) / d0) / (d0 + d1)
                let e0 = zu - z, e1 = z - zd
                var czz = 2 * ((hu - h0) / e0 - (h0 - hd) / e1) / (e0 + e1)
                // Remove the base pitch's own bend.
                let b0 = course.baseHeight(atZ: zu), b1 = course.baseHeight(atZ: z), b2 = course.baseHeight(atZ: zd)
                czz -= 2 * ((b0 - b1) / e0 - (b1 - b2) / e1) / (e0 + e1)
                let curv = max(0, cxx) + max(0, czz)
                out[r * nx + k] = Float(1 - min(0.5, curv * 0.9))
            }
        }
        return out
    }

    private func meshTile(_ i: Int, _ j: Int, _ l: Lines, top: [Double], bottom: [Double], left: [Double],
                          right: [Double], into mesh: inout ParkMesh) {
        let xs = l.xs, zs = l.zs
        let nx = xs.count, nz = zs.count
        guard nx >= 2, nz >= 2 else { return }
        let b = tileBounds(i, j)
        let dress = TerrainDress(mesher: self, minX: b.x0 - 1, maxX: b.x1 + 1, minZ: b.zBot - 1, maxZ: b.zTop + 1)
        var hh = [Double](repeating: 0, count: nx * nz)
        for r in 0..<nz { for k in 0..<nx { hh[r * nx + k] = h(xs[k], zs[r]) } }
        let ao = occlusion(xs, zs, hh)
        @inline(__always) func P(_ k: Int, _ r: Int) -> SIMD3<Float> {
            SIMD3<Float>(Float(xs[k]), Float(hh[r * nx + k]), Float(zs[r]))
        }
        func Q(_ x: Double, _ z: Double) -> SIMD3<Float> { SIMD3<Float>(Float(x), Float(h(x, z)), Float(z)) }
        @inline(__always) func A(_ k: Int, _ r: Int) -> Float { ao[r * nx + k] }
        /// Occlusion anywhere in cell (k, r) (bilinear from its corners).
        func AQ(_ k: Int, _ r: Int, _ x: Double, _ z: Double) -> Float {
            let u = Float((x - xs[k]) / max(xs[k + 1] - xs[k], 1e-9))
            let v = Float((zs[r] - z) / max(zs[r] - zs[r + 1], 1e-9))
            let top = A(k, r) + (A(k + 1, r) - A(k, r)) * u
            let bot = A(k, r + 1) + (A(k + 1, r + 1) - A(k, r + 1)) * u
            return top + (bot - top) * v
        }
        mesh.reserve(triangles: (nx - 1) * (nz - 1) * 2)

        for r in 0..<(nz - 1) {
            for k in 0..<(nx - 1) {
                let x0 = xs[k], x1 = xs[k + 1], zt = zs[r], zb = zs[r + 1]
                // Extra points on tile-border edges (neighbour lines).
                let eTop = r == 0 ? between(top, x0, x1) : []
                let eBot = r == nz - 2 ? between(bottom, x0, x1) : []
                let eLeft = k == 0 ? between(left, zb, zt) : []
                let eRight = k == nx - 2 ? between(right, zb, zt) : []
                let cx = (x0 + x1) / 2, cz = (zt + zb) / 2
                if eTop.isEmpty && eBot.isEmpty && eLeft.isEmpty && eRight.isEmpty {
                    let p00 = P(k, r), p10 = P(k + 1, r), p01 = P(k, r + 1), p11 = P(k + 1, r + 1)
                    let warp = abs(Double(p00.y + p11.y - p10.y - p01.y))
                    var diagA = (i * 7 + j * 3 + k + r) % 2 == 0
                    if warp > 0.01 {
                        // Split along the diagonal that best matches the true centre.
                        let hc = Float(h(cx, cz))
                        diagA = abs((p00.y + p11.y) / 2 - hc) <= abs((p10.y + p01.y) / 2 - hc)
                    }
                    let a00 = A(k, r), a10 = A(k + 1, r), a01 = A(k, r + 1), a11 = A(k + 1, r + 1)
                    if diagA {
                        dress.face(&mesh, p00, p10, p11, a00, a10, a11, k: k, r: r, sub: 0)
                        dress.face(&mesh, p00, p11, p01, a00, a11, a01, k: k, r: r, sub: 1)
                    } else {
                        dress.face(&mesh, p00, p10, p01, a00, a10, a01, k: k, r: r, sub: 0)
                        dress.face(&mesh, p10, p11, p01, a10, a11, a01, k: k, r: r, sub: 1)
                    }
                } else {
                    // Fan from the centre around the full boundary (corners + extras).
                    var loop: [SIMD3<Float>] = [P(k, r)]
                    var occ: [Float] = [A(k, r)]
                    for x in eTop { loop.append(Q(x, zt)); occ.append(AQ(k, r, x, zt)) }
                    loop.append(P(k + 1, r)); occ.append(A(k + 1, r))
                    for z in eRight.reversed() { loop.append(Q(x1, z)); occ.append(AQ(k, r, x1, z)) }
                    loop.append(P(k + 1, r + 1)); occ.append(A(k + 1, r + 1))
                    for x in eBot.reversed() { loop.append(Q(x, zb)); occ.append(AQ(k, r, x, zb)) }
                    loop.append(P(k, r + 1)); occ.append(A(k, r + 1))
                    for z in eLeft { loop.append(Q(x0, z)); occ.append(AQ(k, r, x0, z)) }
                    let c = Q(cx, cz)
                    let oc = AQ(k, r, cx, cz)
                    for q in 0..<loop.count {
                        let q1 = (q + 1) % loop.count
                        dress.face(&mesh, c, loop[q], loop[q1], oc, occ[q], occ[q1], k: k, r: r, sub: q)
                    }
                }
            }
        }
    }
}

/// Colours for terrain faces: run / banks / dye strips, the table family's
/// lip, knuckle and deck lines, and per-shape dressing (pipe copings and decks,
/// corduroy floors, wood wallride panels, beach-ball inflatables, rock faces on
/// cliffs, mogul shading...).
struct TerrainDress {
    let course: Course
    let hw: Double
    let shapes: [Int]
    let mounds: [Int]
    let kickers: [Int]

    init(mesher m: TerrainMesher, minX: Double, maxX: Double, minZ: Double, maxZ: Double) {
        course = m.course
        hw = m.hw
        shapes = m.shapes(minX: minX, maxX: maxX, minZ: minZ, maxZ: maxZ)
        mounds = m.mounds(minX: minX, maxX: maxX, minZ: minZ, maxZ: maxZ)
        kickers = m.course.kickers.indices.filter { i in
            let k = m.course.kickers[i]
            guard k.sculpted else { return false }
            let bb = k.bounds
            return bb.maxX >= minX && bb.minX <= maxX && bb.maxZ >= minZ && bb.minZ <= maxZ
        }
    }

    /// World size of one repeat of the snow grain texture (m).
    static let grainTile: Float = 1.2

    func face(_ mesh: inout ParkMesh, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
              _ oa: Float, _ ob: Float, _ oc: Float, k: Int, r: Int, sub: Int) {
        let e1: SIMD3<Float> = b - a
        let e2: SIMD3<Float> = c - a
        var n = simd_cross(e1, e2)
        let l = simd_length(n)
        guard l > 1e-9 else { return }
        n = n / l
        if n.y < 0 { n = -n }
        let ctr: SIMD3<Float> = (a + b + c) / 3
        let cx = Double(ctr.x), cz = Double(ctr.z)
        let col = color(x: cx, z: cz, y: Double(ctr.y), n: n, k: k, r: r, sub: sub)
        // Grain texture: projected along the face's dominant axis; groomed
        // corduroy runs down the fall line on the run, off-piste it turns and
        // stretches into wind ripples.
        let S = TerrainDress.grainTile
        let offPiste = abs(cx) > hw + 0.5
        func uv(_ p: SIMD3<Float>) -> SIMD2<Float> {
            if abs(n.y) >= 0.55 {
                return offPiste ? SIMD2<Float>(p.z / (S * 1.7), p.x / (S * 0.9)) : SIMD2<Float>(p.x / S, p.z / S)
            }
            return abs(n.x) >= abs(n.z) ? SIMD2<Float>(p.z / S, p.y / S) : SIMD2<Float>(p.x / S, p.y / S)
        }
        mesh.triUV(a, b, c, normal: n, colors: col, col, col, ao: oa, ob, oc, uv: uv(a), uv(b), uv(c))
    }

    private func steepShade(_ base: SIMD3<Float>, cosRel: Float, k: Float = 2.5) -> SIMD3<Float> {
        // The baked sun does the real shading; this only cools steep faces a touch.
        let steep = clampf((1 - cosRel) * k, 0, 0.55) * 0.25
        return base + (ParkLook.shadeSnow - base) * steep
    }

    /// Albedo of a terrain face (the lighting is baked on top, see `ParkLight`).
    func color(x cx: Double, z cz: Double, y: Double, n: SIMD3<Float>, k: Int, r: Int, sub: Int) -> SIMD3<Float> {
        let v = Float(ParkLook.hash(cx, cz, UInt64(sub + 1))) * 0.02
        let jitter = SIMD3<Float>(v, v, v * 0.5)
        let slope = course.baseSlope(atZ: cz)
        let bn = simd_normalize(SIMD3<Float>(0, 1, Float(-slope)))
        let cosRel = simd_dot(n, bn)

        if abs(cx) > hw + 0.05 {
            // Banks (and any wall leaning on them): wind-packed, a bit duller,
            // with cut snow layers showing where it's steep.
            if let c = shapeColor(cx, cz, y: y, cosRel: cosRel, jitter: jitter) { return c }
            let bv = Float(ParkLook.hash((cx / 3).rounded(), (cz / 5).rounded(), 11)) * 0.035
            let base: SIMD3<Float> = ParkLook.bankSnow + SIMD3<Float>(bv, bv, bv * 0.4)
            if cosRel < 0.8 { return TerrainDress.layered(base, y: y) }
            return base
        }
        if let c = shapeColor(cx, cz, y: y, cosRel: cosRel, jitter: jitter) { return c }
        if abs(cx) > hw - 1.0 { return ParkLook.dyeBlue + jitter }
        if cz < course.finishZ && cz > course.finishZ - 2.5 { return ParkLook.finishRed + jitter }

        // Sculpted kicker ramps: bright groomed snow, orange stripe at the lip,
        // blue dye down the ramp's edges.
        for ki in kickers {
            let kk = course.kickers[ki]
            let l = kk.local(x: cx, z: cz)
            guard abs(l.t) <= kk.width / 2, l.s >= 0, l.s <= kk.length else { continue }
            if l.s > kk.length - 0.4 { return ParkLook.lipOrange }
            if abs(l.t) > kk.width / 2 - 0.35 { return ParkLook.knuckleDye * 1.05 }
            return ParkLook.rampSnow + jitter * 0.5
        }
        var raised = false
        for mi in mounds {
            let m = course.mounds[mi]
            guard cx >= m.minX, cx <= m.maxX, cz >= m.minZ, cz <= m.maxZ else { continue }
            let mh = m.height(x: cx, z: cz)
            guard abs(mh) > 0.01 else { continue }
            raised = true
            let l = m.local(x: cx, z: cz)
            if let kn = m.knuckleS, abs(l.t) <= m.halfWidth {
                if abs(l.s - kn) < 0.6 { return ParkLook.knuckleDye }
                if abs(l.t) > m.halfWidth - 0.6, let ds = m.deckStartS, l.s > ds, l.s < kn {
                    return ParkLook.knuckleDye * 1.1
                }
                // Landing: faint dashes down the sides mark the sweet spot.
                if let end = m.landingEndS, l.s > kn + 2, l.s < end, abs(l.t) > m.halfWidth - 0.9,
                   abs(l.t) < m.halfWidth - 0.45, Int(((l.s - kn) / 2.5).rounded(.down)) % 2 == 0 {
                    return ParkLook.lipOrange * 0.95
                }
            }
        }
        if raised {
            // Packed park snow, a touch brighter than the run so features read;
            // cut side walls show their layers; landings wear icy patches.
            if cosRel < 0.72 { return TerrainDress.layered(ParkLook.parkSnow, y: y) }
            for mi in mounds {
                let m = course.mounds[mi]
                guard let kn = m.knuckleS, let end = m.landingEndS else { continue }
                let l = m.local(x: cx, z: cz)
                guard l.s > kn + 1.5, l.s < end, abs(l.t) < m.halfWidth * 0.7 else { continue }
                if ParkLook.hash((cx / 1.6).rounded(), (cz / 2.4).rounded(), 41) > 0.35 { return ParkLook.iceSnow + jitter * 0.5 }
            }
            return ParkLook.parkSnow + jitter
        }
        // The groomed run: faint broad grooming passes (machine widths), the
        // texture adds the corduroy itself.
        let pass = Int(((cx + 1000) / 4.6).rounded(.down)) % 2 == 0 ? Float(1) : 0.975
        return ParkLook.runSnow * pass + jitter
    }

    /// Stratified snow on a cut wall: thin bands by height.
    static func layered(_ base: SIMD3<Float>, y: Double) -> SIMD3<Float> {
        let band = ((y + 1000) / 0.42).rounded(.down)
        let k = Int(band) % 3
        let f: Float = k == 0 ? 0.9 : (k == 1 ? 1.0 : 0.95)
        return SIMD3<Float>(base.x * f, base.y * f, min(1, base.z * (f + 0.03)))
    }

    /// Dressing of the shape that dominates (cx, cz), nil = not on a shape.
    private func shapeColor(_ cx: Double, _ cz: Double, y: Double, cosRel: Float, jitter: SIMD3<Float>) -> SIMD3<Float>? {
        var best: Int?
        var bestMag = 0.0
        for si in shapes {
            let sh = course.shapes[si]
            guard cx > sh.minX - 0.8, cx < sh.maxX + 0.8, cz > sh.minZ - 0.8, cz < sh.maxZ + 0.8 else { continue }
            let e = sh.eval(x: cx, z: cz)
            var mag = abs(e.h) + 0.3 * (abs(e.hx) + abs(e.hz))
            if mag < 1e-4 {
                // Just outside the footprint: decks / lip lines still belong to it.
                mag = 1e-5
            }
            if best == nil || mag > bestMag {
                best = si
                bestMag = mag
            }
        }
        guard let si = best else { return nil }
        let sh = course.shapes[si]
        let l = sh.local(x: cx, z: cz)
        return dress(sh, index: si, s: l.s, t: l.t, cosRel: cosRel, jitter: jitter, onShape: bestMag > 1e-4)
    }

    private func dress(_ sh: TerrainShape, index: Int, s: Double, t: Double, cosRel: Float, jitter: SIMD3<Float>,
                       onShape: Bool) -> SIMD3<Float>? {
        let snow = steepShade(ParkLook.parkSnow, cosRel: cosRel) + jitter
        switch sh.geometry {
        case .halfpipe(let g):
            let f = g.floorWidth / 2, run = g.wall.run, H = g.wall.height
            let d = abs(t) - f
            let inLen = s > g.entry * 0.4 && s < g.length - g.exit * 0.4
            if d >= run && d < run + 0.45 && inLen { return ParkLook.deckLine }
            guard onShape else { return nil }
            if d < 0 {
                if s > 0.6 && s < 1.4 { return ParkLook.lipOrange }      // drop-in line
                // Polished, icy floor down the middle; groomed bands either side.
                if abs(t) < f * 0.45 { return ParkLook.iceSnow * 1.04 + jitter * 0.5 }
                let band = Int(((t + 1000) / 0.75).rounded(.down)) % 2
                return ParkLook.parkSnow * (band == 0 ? 0.955 : 1.0) + jitter * 0.5
            }
            let hw = g.wall.eval(d).h
            if hw > H - 0.4 && d < run + 0.01 && inLen { return ParkLook.copingDye }
            let rib: Float = Int((hw / 0.75).rounded(.down)) % 2 == 0 ? 1 : 0.965
            return snow * rib
        case .wall(let g):
            let half = g.length / 2
            guard s > -0.01, s < g.depth + 0.01, abs(t) < half else { return nil }
            let fade = smoothstep(0, g.endFade, half - abs(t))
            let run = g.wall.run, H = g.wall.height
            let hwall = g.profile(s).h * fade
            if s >= run && s < run + 0.3 && fade > 0.5 { return ParkLook.deckLine }
            guard onShape else { return nil }
            if s < run {
                let lipBand = hwall > H * fade - 0.3 && fade > 0.4 && H > 1
                switch sh.kind {
                case .wallride:
                    if cosRel < 0.72 && fade > 0.55 {
                        // Painted wooden panel: planks with dark seams.
                        let plank = Int((hwall / 0.32).rounded(.down)) % 2
                        let seamT = (t + 1000).truncatingRemainder(dividingBy: 1.8) < 0.09
                        if seamT { return ParkLook.woodDark }
                        return (plank == 0 ? ParkLook.woodLight : ParkLook.wood) + jitter * 0.5
                    }
                    if lipBand { return ParkLook.copingDye }
                case .berm:
                    if lipBand {
                        let dash = Int(((t + 1000) / 2).rounded(.down)) % 2
                        return dash == 0 ? ParkLook.copingDye : ParkLook.rampSnow
                    }
                    let band = Int(((t + 1000) / 0.8).rounded(.down)) % 2
                    return snow * (band == 0 ? 0.96 : 1.0)
                case .bank, .sideHit:
                    if lipBand { return ParkLook.lipOrange }
                default:
                    if lipBand { return ParkLook.copingDye }
                }
                let rib: Float = Int((hwall / 0.7).rounded(.down)) % 2 == 0 ? 1 : 0.965
                return snow * rib
            }
            if s < run + g.deck { return ParkLook.rampSnow + jitter * 0.5 }
            return snow
        case .spine(let g):
            guard onShape else { return nil }
            if abs(s) < g.wall.vertRun + 0.3 && smoothstep(0, g.endFade, g.length / 2 - abs(t)) > 0.5 {
                return ParkLook.copingDye
            }
            return snow
        case .bowl(let g):
            let d = TerrainDress.bowlDistance(g, s, t)
            let run = g.wall.run, H = g.wall.height
            let inBowl = g.exitLength <= 0 || s < g.length / 2
            if d >= run && d < run + 0.45 && inBowl { return ParkLook.deckLine }
            guard onShape else { return nil }
            if d < 0 {
                let band = Int(((s + 1000) / 0.75).rounded(.down)) % 2
                return ParkLook.parkSnow * (band == 0 ? 0.955 : 1.0) + jitter * 0.5
            }
            let hw = g.wall.eval(d).h
            if hw > H - 0.4 && d < run + 0.01 && inBowl { return ParkLook.copingDye }
            let rib: Float = Int((hw / 0.75).rounded(.down)) % 2 == 0 ? 1 : 0.965
            return snow * rib
        case .ball(let g):
            let rr = hypot(s, t)
            if rr > g.rt && rr < g.rt + 0.4 { return ParkLook.deckLine }
            guard onShape else { return nil }
            if rr < g.rt {
                // Inflatable: eight panels round the dome, a white cap on top.
                if rr < g.rt * 0.16 { return ParkLook.rampSnow }
                let sector = Int(((atan2(t, s) + .pi) / (2 * .pi) * 8).rounded(.down)) % 8
                if sector % 2 == 1 { return SIMD3<Float>(0.97, 0.97, 1.0) }
                let off = Int(ParkLook.hash(sh.id) % 4)
                let pal = [ParkLook.party[0], ParkLook.party[1], ParkLook.party[2], ParkLook.party[3]]
                return pal[(sector / 2 + off) % 4]
            }
            return snow
        case .profile:
            guard onShape else { return nil }
            let rocky = sh.kind == .cliff || sh.kind == .drop
            if (rocky && cosRel < 0.72) || (sh.kind == .pillows && cosRel < 0.6) {
                // Exposed rock where it's steep.
                let hv = ParkLook.hash(Double(s * 3).rounded(), Double(t * 3).rounded(), 31)
                let base = hv > 0.45 ? ParkLook.rockBrown : (hv < -0.4 ? ParkLook.rockDark : ParkLook.rock)
                return base * Float(0.92 + 0.08 * ParkLook.hash(s, t, 5))
            }
            if rocky && cosRel < 0.86 {
                return ParkLook.shadeSnow * 0.92 + ParkLook.rock * 0.08
            }
            if sh.kind == .pillows {
                return steepShade(ParkLook.rampSnow, cosRel: cosRel, k: 3.5) + jitter
            }
            return snow
        case .gully(let g):
            guard onShape else { return nil }
            let k = g.meanderLength > 0 ? 2 * Double.pi / g.meanderLength : 0
            let u = (t - g.meanderAmplitude * sin(k * s)) / (g.width / 2)
            if abs(u) < 0.22 { return ParkLook.iceSnow + jitter }
            return steepShade(ParkLook.parkSnow, cosRel: cosRel, k: 3) + jitter
        case .moguls(let g):
            guard onShape else { return nil }
            let e = sh.evalLocal(s, t)
            let u = Float(clamp(e.h / max(g.amplitude, 0.05), 0, 1))
            let lo: SIMD3<Float> = ParkLook.shadeSnow * 0.95
            return lo + (ParkLook.rampSnow - lo) * u
        }
    }

    /// Signed distance into a bowl's wall (< 0 on the floor), as `BowlGeom.eval`.
    static func bowlDistance(_ g: BowlGeom, _ s: Double, _ t: Double) -> Double {
        let hl = g.length / 2, hw = g.width / 2
        let rc = clamp(g.cornerRadius, 0.01, min(hl, hw))
        let qx = abs(t) - (hw - rc)
        let qy = g.exitLength > 0 ? -s - (hl - rc) : abs(s) - (hl - rc)
        let ax = max(qx, 0), ay = max(qy, 0)
        return (ax * ax + ay * ay).squareRoot() + min(max(qx, qy), 0) - rc
    }
}
