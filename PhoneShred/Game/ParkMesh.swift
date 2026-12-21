import SceneKit
import simd
import UIKit

/// Flat-shaded triangle soup with per-face vertex colours: the chunky low-poly
/// look. The park's static geometry (terrain, features, props) is merged into a
/// few of these per chunk, so the whole park is a few hundred draw calls at most
/// and SceneKit frustum-culls whole chunks.
///
/// Storage is flat Float arrays (xyz / xyz / rgba) so meshes can be built on a
/// background queue and turned into an SCNGeometry with three memcpys.
struct ParkMesh {
    private(set) var pos: [Float] = []
    private(set) var nrm: [Float] = []
    /// rgba per vertex. While building, rgb is the albedo and a the ambient
    /// occlusion (1 = open); `bake` turns them into the lit colour (a = 1).
    private(set) var col: [Float] = []
    /// Texture coordinates (only meshes built with `triUV`, i.e. the snow).
    private(set) var uv: [Float] = []

    var isEmpty: Bool { pos.isEmpty }
    var vertexCount: Int { pos.count / 3 }
    var triangleCount: Int { pos.count / 9 }

    mutating func reserve(triangles n: Int) {
        pos.reserveCapacity(pos.count + n * 9)
        nrm.reserveCapacity(nrm.count + n * 9)
        col.reserveCapacity(col.count + n * 12)
    }

    @inline(__always) private mutating func push(_ v: SIMD3<Float>, _ n: SIMD3<Float>, _ c: SIMD3<Float>, _ ao: Float = 1) {
        pos.append(v.x); pos.append(v.y); pos.append(v.z)
        nrm.append(n.x); nrm.append(n.y); nrm.append(n.z)
        col.append(c.x); col.append(c.y); col.append(c.z); col.append(ao)
    }

    @inline(__always) private mutating func pushUV(_ t: SIMD2<Float>) {
        uv.append(t.x); uv.append(t.y)
    }

    /// Triangle with per-vertex colours and occlusion and texture coordinates
    /// (winding fixed up to face `n`, like `tri`).
    mutating func triUV(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, normal n: SIMD3<Float>,
                        colors ca: SIMD3<Float>, _ cb: SIMD3<Float>, _ cc: SIMD3<Float>,
                        ao oa: Float, _ ob: Float, _ oc: Float,
                        uv ta: SIMD2<Float>, _ tb: SIMD2<Float>, _ tc: SIMD2<Float>) {
        let e1: SIMD3<Float> = b - a
        let e2: SIMD3<Float> = c - a
        let cr = simd_cross(e1, e2)
        guard simd_length_squared(cr) > 1e-18 else { return }
        if simd_dot(cr, n) < 0 {
            push(a, n, ca, oa); push(c, n, cc, oc); push(b, n, cb, ob)
            pushUV(ta); pushUV(tc); pushUV(tb)
        } else {
            push(a, n, ca, oa); push(b, n, cb, ob); push(c, n, cc, oc)
            pushUV(ta); pushUV(tb); pushUV(tc)
        }
    }

    /// Scales the occlusion of every vertex by `f(vertex)` (e.g. contact
    /// darkening near the ground in a prop template).
    mutating func occlude(_ f: (SIMD3<Float>) -> Float) {
        let n = vertexCount
        for i in 0..<n {
            let p = SIMD3<Float>(pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2])
            col[i * 4 + 3] *= f(p)
        }
    }

    /// Raw access for in-place passes (`bake`).
    mutating func withRawBuffers(_ body: (UnsafeBufferPointer<Float>, UnsafeBufferPointer<Float>,
                                          UnsafeMutableBufferPointer<Float>) -> Void) {
        pos.withUnsafeBufferPointer { p in
            nrm.withUnsafeBufferPointer { n in
                col.withUnsafeMutableBufferPointer { c in body(p, n, c) }
            }
        }
    }

    /// Adds a triangle with an explicit face normal; winding is fixed up to match it
    /// (SceneKit front faces are counter-clockwise).
    mutating func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                      normal n: SIMD3<Float>, color: SIMD3<Float>) {
        let e1: SIMD3<Float> = b - a
        let e2: SIMD3<Float> = c - a
        let cr = simd_cross(e1, e2)
        guard simd_length_squared(cr) > 1e-18 else { return }   // zero area: nothing to draw
        if simd_dot(cr, n) < 0 {
            push(a, n, color); push(c, n, color); push(b, n, color)
        } else {
            push(a, n, color); push(b, n, color); push(c, n, color)
        }
    }

    /// Triangle whose normal is computed and flipped to face `outward`.
    mutating func faceTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                          outward: SIMD3<Float>, color: SIMD3<Float>) {
        let e1: SIMD3<Float> = b - a
        let e2: SIMD3<Float> = c - a
        let cr = simd_cross(e1, e2)
        let l = simd_length(cr)
        guard l > 1e-9 else { return }
        var n: SIMD3<Float> = cr / l
        if simd_dot(n, outward) < 0 { n = -n }
        tri(a, b, c, normal: n, color: color)
    }

    /// Triangle facing up (y > 0).
    mutating func upTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, color: SIMD3<Float>) {
        faceTri(a, b, c, outward: SIMD3<Float>(0, 1, 0), color: color)
    }

    /// Quad a-b-c-d (a loop, either winding) facing `outward`.
    mutating func faceQuad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                           outward: SIMD3<Float>, color: SIMD3<Float>) {
        faceTri(a, b, c, outward: outward, color: color)
        faceTri(a, c, d, outward: outward, color: color)
    }

    /// Box in a prop frame: `center` and `size` in the frame's local axes.
    /// `top` overrides the colour of the +y face (snow caps, deck tops).
    mutating func box(_ f: PropFrame, center: SIMD3<Float>, size: SIMD3<Float>, color: SIMD3<Float>,
                      top: SIMD3<Float>? = nil, bottom: Bool = false) {
        let h = size / 2
        func p(_ sx: Float, _ sy: Float, _ sz: Float) -> SIMD3<Float> {
            f.point(center + SIMD3<Float>(sx * h.x, sy * h.y, sz * h.z))
        }
        let ax = f.vector(SIMD3<Float>(1, 0, 0)), ay = f.vector(SIMD3<Float>(0, 1, 0)), az = f.vector(SIMD3<Float>(0, 0, 1))
        let side: SIMD3<Float> = color * 0.94
        faceQuad(p(1, -1, -1), p(1, 1, -1), p(1, 1, 1), p(1, -1, 1), outward: ax, color: color)
        faceQuad(p(-1, -1, -1), p(-1, -1, 1), p(-1, 1, 1), p(-1, 1, -1), outward: -ax, color: color)
        faceQuad(p(-1, -1, 1), p(1, -1, 1), p(1, 1, 1), p(-1, 1, 1), outward: az, color: side)
        faceQuad(p(-1, -1, -1), p(-1, 1, -1), p(1, 1, -1), p(1, -1, -1), outward: -az, color: side)
        faceQuad(p(-1, 1, -1), p(-1, 1, 1), p(1, 1, 1), p(1, 1, -1), outward: ay, color: top ?? color)
        if bottom {
            faceQuad(p(-1, -1, -1), p(1, -1, -1), p(1, -1, 1), p(-1, -1, 1), outward: -ay, color: color * 0.8)
        }
    }

    /// A square-section beam from `a` to `b` (slope-frame points).
    mutating func beam(from a: SIMD3<Float>, to b: SIMD3<Float>, thickness t: Float, color: SIMD3<Float>,
                       up: SIMD3<Float> = SIMD3<Float>(0, 1, 0)) {
        let d: SIMD3<Float> = b - a
        let len = simd_length(d)
        guard len > 1e-5 else { return }
        let fwd: SIMD3<Float> = d / len
        var side = simd_cross(fwd, up)
        if simd_length(side) < 1e-4 { side = simd_cross(fwd, SIMD3<Float>(1, 0, 0)) }
        side = simd_normalize(side) * (t / 2)
        let upv: SIMD3<Float> = simd_normalize(simd_cross(side, fwd)) * (t / 2)
        let a0 = a - side - upv, a1 = a + side - upv, a2 = a + side + upv, a3 = a - side + upv
        let b0 = b - side - upv, b1 = b + side - upv, b2 = b + side + upv, b3 = b - side + upv
        faceQuad(a2, b2, b3, a3, outward: upv, color: color)
        faceQuad(a0, a1, b1, b0, outward: -upv, color: color * 0.8)
        faceQuad(a1, b1, b2, a2, outward: side, color: color * 0.92)
        faceQuad(a0, a3, b3, b0, outward: -side, color: color * 0.92)
    }

    /// Low-poly cone (no base) in a prop frame. `base` is the centre of its base.
    mutating func cone(_ f: PropFrame, base: SIMD3<Float>, radius r: Float, height h: Float, segments n: Int,
                       color: SIMD3<Float>, phase: Float = 0, shade: Bool = true, tip: Float = 0) {
        let apex = f.point(base + SIMD3<Float>(0, h, 0))
        for i in 0..<n {
            let a0 = phase + Float(i) / Float(n) * 2 * .pi
            let a1 = phase + Float(i + 1) / Float(n) * 2 * .pi
            let p0 = f.point(base + SIMD3<Float>(cos(a0) * r, 0, sin(a0) * r))
            let p1 = f.point(base + SIMD3<Float>(cos(a1) * r, 0, sin(a1) * r))
            let mid = (a0 + a1) / 2
            let out = f.vector(SIMD3<Float>(cos(mid), 0.3, sin(mid)))
            // Alternate faces a touch darker: reads as facets even under flat light.
            let c: SIMD3<Float> = shade && i % 2 == 1 ? color * 0.9 : color
            if tip > 0 {
                let q0 = f.point(base + SIMD3<Float>(cos(a0) * tip, h, sin(a0) * tip))
                let q1 = f.point(base + SIMD3<Float>(cos(a1) * tip, h, sin(a1) * tip))
                faceQuad(p0, p1, q1, q0, outward: out, color: c)
            } else {
                faceTri(apex, p0, p1, outward: out, color: c)
            }
        }
    }

    /// Low-poly cylinder (sides + top) in a prop frame.
    mutating func cylinder(_ f: PropFrame, base: SIMD3<Float>, radius r: Float, height h: Float, segments n: Int,
                           color: SIMD3<Float>, top: SIMD3<Float>? = nil, topRadius: Float? = nil) {
        let rt = topRadius ?? r
        let topC = f.point(base + SIMD3<Float>(0, h, 0))
        for i in 0..<n {
            let a0 = Float(i) / Float(n) * 2 * .pi
            let a1 = Float(i + 1) / Float(n) * 2 * .pi
            let c0 = cos(a0), s0 = sin(a0), c1 = cos(a1), s1 = sin(a1)
            let b0 = f.point(base + SIMD3<Float>(c0 * r, 0, s0 * r))
            let b1 = f.point(base + SIMD3<Float>(c1 * r, 0, s1 * r))
            let t0 = f.point(base + SIMD3<Float>(c0 * rt, h, s0 * rt))
            let t1 = f.point(base + SIMD3<Float>(c1 * rt, h, s1 * rt))
            let mid = (a0 + a1) / 2
            let sideC: SIMD3<Float> = i % 2 == 1 ? color * 0.9 : color
            faceQuad(b0, b1, t1, t0, outward: f.vector(SIMD3<Float>(cos(mid), 0, sin(mid))), color: sideC)
            faceTri(topC, t0, t1, outward: f.vector(SIMD3<Float>(0, 1, 0)), color: top ?? color)
        }
    }

    /// Low-poly UV sphere (or the top part of one) in a prop frame.
    /// `from` / `to` are latitudes in -1 (bottom) ... 1 (top).
    mutating func sphere(_ f: PropFrame, center: SIMD3<Float>, radius r: SIMD3<Float>, rings: Int, segments n: Int,
                         from: Float = -1, to: Float = 1, color: (Int, Int, SIMD3<Float>) -> SIMD3<Float>) {
        func p(_ ring: Int, _ seg: Int) -> SIMD3<Float> {
            let lat = (from + (to - from) * Float(ring) / Float(rings)) * .pi / 2
            let lon = Float(seg) / Float(n) * 2 * .pi
            let v = SIMD3<Float>(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))
            return v * r
        }
        for ring in 0..<rings {
            for seg in 0..<n {
                let a = p(ring, seg), b = p(ring, seg + 1), c = p(ring + 1, seg + 1), d = p(ring + 1, seg)
                let mid: SIMD3<Float> = (a + b + c + d) / 4
                let out = f.vector(mid / (r * r))
                let col = color(ring, seg, simd_normalize(mid / r))
                let wa = f.point(center + a), wb = f.point(center + b), wc = f.point(center + c), wd = f.point(center + d)
                if simd_length(a - d) < 1e-5 || simd_length(b - c) < 1e-5 {
                    // Pole: the quad collapses to a triangle.
                    if simd_length(a - b) < 1e-5 { faceTri(wa, wc, wd, outward: out, color: col) }
                    else { faceTri(wa, wb, wc, outward: out, color: col) }
                } else if simd_length(c - d) < 1e-5 {
                    faceTri(wa, wb, wc, outward: out, color: col)
                } else {
                    faceQuad(wa, wb, wc, wd, outward: out, color: col)
                }
            }
        }
    }

    /// A tube swept along a polyline (slope-frame points): mitred rings, so curves
    /// and kinks stay closed. `color(segment, side)` colours each facet.
    /// Caps are drawn when their colour is given.
    mutating func sweep(_ pts: [SIMD3<Float>], radius r: Float, sides n: Int, phase: Float = 0,
                        capStart: SIMD3<Float>? = nil, capEnd: SIMD3<Float>? = nil,
                        color: (Int, Int) -> SIMD3<Float>) {
        guard pts.count >= 2 else { return }
        let worldUp = SIMD3<Float>(0, 1, 0)
        var rings: [[SIMD3<Float>]] = []
        var prevSide: SIMD3<Float>?
        for i in pts.indices {
            let a = pts[max(0, i - 1)], b = pts[min(pts.count - 1, i + 1)]
            var t: SIMD3<Float> = b - a
            if simd_length(t) < 1e-6 { t = SIMD3<Float>(0, 0, -1) }
            t = simd_normalize(t)
            var side = simd_cross(t, worldUp)
            if simd_length(side) < 1e-3 { side = prevSide ?? SIMD3<Float>(1, 0, 0) }
            side = simd_normalize(side)
            prevSide = side
            let up = simd_normalize(simd_cross(side, t))
            // Mitre: widen the ring at a bend so the joint doesn't pinch.
            var scale: Float = 1
            if i > 0 && i < pts.count - 1 {
                let d0 = simd_normalize(pts[i] - pts[i - 1]), d1 = simd_normalize(pts[i + 1] - pts[i])
                let c = max(0.5, simd_dot(d0, d1))
                scale = 1 / sqrt((1 + c) / 2)
            }
            var ring: [SIMD3<Float>] = []
            for k in 0..<n {
                let a = phase + Float(k) / Float(n) * 2 * .pi
                let o: SIMD3<Float> = side * (cos(a) * r) + up * (sin(a) * r * scale)
                ring.append(pts[i] + o)
            }
            rings.append(ring)
        }
        for i in 0..<(rings.count - 1) {
            let axisMid: SIMD3<Float> = (pts[i] + pts[i + 1]) / 2
            for k in 0..<n {
                let k1 = (k + 1) % n
                let a = rings[i][k], b = rings[i][k1], c = rings[i + 1][k1], d = rings[i + 1][k]
                let mid: SIMD3<Float> = (a + b + c + d) / 4
                faceQuad(a, b, c, d, outward: mid - axisMid, color: color(i, k))
            }
        }
        if let cs = capStart {
            let out = simd_normalize(pts[0] - pts[1])
            for k in 0..<n { faceTri(pts[0], rings[0][k], rings[0][(k + 1) % n], outward: out, color: cs) }
        }
        if let ce = capEnd {
            let m = pts.count - 1
            let out = simd_normalize(pts[m] - pts[m - 1])
            for k in 0..<n { faceTri(pts[m], rings[m][k], rings[m][(k + 1) % n], outward: out, color: ce) }
        }
    }

    mutating func append(_ o: ParkMesh) {
        pos.append(contentsOf: o.pos)
        nrm.append(contentsOf: o.nrm)
        col.append(contentsOf: o.col)
        uv.append(contentsOf: o.uv)
    }

    /// Appends a template placed by `f`, uniformly scaled. `tintA` / `tintB`
    /// replace the template's marker colours (`ParkLook.markerA` / `markerB`,
    /// keeping their shading factor).
    mutating func append(_ t: ParkMesh, frame f: PropFrame, scale s: Float = 1,
                         tintA: SIMD3<Float>? = nil, tintB: SIMD3<Float>? = nil) {
        let n = t.vertexCount
        guard n > 0 else { return }
        reserve(triangles: n / 3)
        let q = f.rotation
        for i in 0..<n {
            let p = SIMD3<Float>(t.pos[i * 3], t.pos[i * 3 + 1], t.pos[i * 3 + 2])
            let nn = SIMD3<Float>(t.nrm[i * 3], t.nrm[i * 3 + 1], t.nrm[i * 3 + 2])
            let w: SIMD3<Float> = f.origin + q.act(p * s)
            let wn = q.act(nn)
            pos.append(w.x); pos.append(w.y); pos.append(w.z)
            nrm.append(wn.x); nrm.append(wn.y); nrm.append(wn.z)
            var r = t.col[i * 4], g = t.col[i * 4 + 1], b = t.col[i * 4 + 2]
            if g == 0 && r > 0 {
                if let ta = tintA, b == r { r = ta.x * b; g = ta.y * b; b = ta.z * b }
                else if let tb = tintB, abs(b - r * 0.5) < 1e-5 { let k = r; r = tb.x * k; g = tb.y * k; b = tb.z * k }
            }
            col.append(r); col.append(g); col.append(b); col.append(t.col[i * 4 + 3])
        }
    }

    func geometry(material: SCNMaterial) -> SCNGeometry {
        let n = vertexCount
        let vData = pos.withUnsafeBufferPointer { Data(buffer: $0) }
        let nData = nrm.withUnsafeBufferPointer { Data(buffer: $0) }
        let cData = col.withUnsafeBufferPointer { Data(buffer: $0) }
        let fs = MemoryLayout<Float>.size
        let vSrc = SCNGeometrySource(data: vData, semantic: .vertex, vectorCount: n, usesFloatComponents: true,
                                     componentsPerVector: 3, bytesPerComponent: fs, dataOffset: 0, dataStride: fs * 3)
        let nSrc = SCNGeometrySource(data: nData, semantic: .normal, vectorCount: n, usesFloatComponents: true,
                                     componentsPerVector: 3, bytesPerComponent: fs, dataOffset: 0, dataStride: fs * 3)
        let cSrc = SCNGeometrySource(data: cData, semantic: .color, vectorCount: n, usesFloatComponents: true,
                                     componentsPerVector: 4, bytesPerComponent: fs, dataOffset: 0, dataStride: fs * 4)
        var sources = [vSrc, nSrc, cSrc]
        if uv.count == n * 2 {
            let tData = uv.withUnsafeBufferPointer { Data(buffer: $0) }
            sources.append(SCNGeometrySource(data: tData, semantic: .texcoord, vectorCount: n, usesFloatComponents: true,
                                             componentsPerVector: 2, bytesPerComponent: fs, dataOffset: 0,
                                             dataStride: fs * 2))
        }
        let element: SCNGeometryElement
        if n <= Int(UInt16.max) {
            element = SCNGeometryElement(indices: (0..<UInt16(n)).map { $0 }, primitiveType: .triangles)
        } else {
            element = SCNGeometryElement(indices: (0..<UInt32(n)).map { $0 }, primitiveType: .triangles)
        }
        let geo = SCNGeometry(sources: sources, elements: [element])
        geo.materials = [material]
        return geo
    }
}

/// Textured (unlit) quads for sign / banner text, all sampling the park's text
/// atlas (`ParkText`). One per chunk, so every sign in a chunk is one draw call.
struct TextMesh {
    private(set) var pos: [Float] = []
    private(set) var nrm: [Float] = []
    private(set) var uv: [Float] = []

    var isEmpty: Bool { pos.isEmpty }
    var vertexCount: Int { pos.count / 3 }
    var triangleCount: Int { pos.count / 9 }

    @inline(__always) private mutating func push(_ v: SIMD3<Float>, _ n: SIMD3<Float>, _ t: SIMD2<Float>) {
        pos.append(v.x); pos.append(v.y); pos.append(v.z)
        nrm.append(n.x); nrm.append(n.y); nrm.append(n.z)
        uv.append(t.x); uv.append(t.y)
    }

    /// Quad tl-tr-br-bl with texture rect `r` (u0, v0, u1, v1; v0 = top row of
    /// the image), facing `normal`.
    mutating func quad(_ tl: SIMD3<Float>, _ tr: SIMD3<Float>, _ br: SIMD3<Float>, _ bl: SIMD3<Float>,
                       normal n: SIMD3<Float>, uv r: SIMD4<Float>) {
        let ttl = SIMD2<Float>(r.x, r.y), ttr = SIMD2<Float>(r.z, r.y)
        let tbr = SIMD2<Float>(r.z, r.w), tbl = SIMD2<Float>(r.x, r.w)
        let e1: SIMD3<Float> = tr - tl
        let e2: SIMD3<Float> = br - tl
        if simd_dot(simd_cross(e1, e2), n) >= 0 {
            push(tl, n, ttl); push(tr, n, ttr); push(br, n, tbr)
            push(tl, n, ttl); push(br, n, tbr); push(bl, n, tbl)
        } else {
            push(tl, n, ttl); push(br, n, tbr); push(tr, n, ttr)
            push(tl, n, ttl); push(bl, n, tbl); push(br, n, tbr)
        }
    }

    /// Text on both faces of an upright board in a prop frame: centred at
    /// `center`, `w` x `h`, front face toward local +z, `depth` apart.
    mutating func board(_ f: PropFrame, center c: SIMD3<Float>, width w: Float, height h: Float, depth d: Float,
                        uv r: SIMD4<Float>) {
        let x = w / 2, y = h / 2, z = d / 2 + 0.03
        let fz = f.vector(SIMD3<Float>(0, 0, 1))
        quad(f.point(c + SIMD3<Float>(-x, y, z)), f.point(c + SIMD3<Float>(x, y, z)),
             f.point(c + SIMD3<Float>(x, -y, z)), f.point(c + SIMD3<Float>(-x, -y, z)), normal: fz, uv: r)
        quad(f.point(c + SIMD3<Float>(x, y, -z)), f.point(c + SIMD3<Float>(-x, y, -z)),
             f.point(c + SIMD3<Float>(-x, -y, -z)), f.point(c + SIMD3<Float>(x, -y, -z)), normal: -fz, uv: r)
    }

    func geometry(material: SCNMaterial) -> SCNGeometry {
        let n = vertexCount
        let fs = MemoryLayout<Float>.size
        let vSrc = SCNGeometrySource(data: pos.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .vertex,
                                     vectorCount: n, usesFloatComponents: true, componentsPerVector: 3,
                                     bytesPerComponent: fs, dataOffset: 0, dataStride: fs * 3)
        let nSrc = SCNGeometrySource(data: nrm.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .normal,
                                     vectorCount: n, usesFloatComponents: true, componentsPerVector: 3,
                                     bytesPerComponent: fs, dataOffset: 0, dataStride: fs * 3)
        let tSrc = SCNGeometrySource(data: uv.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .texcoord,
                                     vectorCount: n, usesFloatComponents: true, componentsPerVector: 2,
                                     bytesPerComponent: fs, dataOffset: 0, dataStride: fs * 2)
        let element = SCNGeometryElement(indices: (0..<UInt32(n)).map { $0 }, primitiveType: .triangles)
        let geo = SCNGeometry(sources: [vSrc, nSrc, tSrc], elements: [element])
        geo.materials = [material]
        return geo
    }
}

/// Placement for a prop: local coordinates -> slope-frame coordinates.
struct PropFrame {
    var origin: SIMD3<Float>
    var rotation: simd_quatf

    func point(_ p: SIMD3<Float>) -> SIMD3<Float> { origin + rotation.act(p) }
    func vector(_ v: SIMD3<Float>) -> SIMD3<Float> { rotation.act(v) }

    static let identity = PropFrame(origin: .zero, rotation: simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0)))

    /// Lying on the run (follows the slope frame), turned by `yaw` (SceneKit's y
    /// rotation sense: local -z ends up pointing at (-sin yaw, 0, -cos yaw)).
    static func onSlope(_ origin: SIMD3<Float>, yaw: Float = 0) -> PropFrame {
        PropFrame(origin: origin, rotation: simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)))
    }

    /// Standing straight up in the real world even though the park is tilted by
    /// `slope` (cancels the world root's tilt), turned by `yaw` around world up.
    static func upright(_ origin: SIMD3<Float>, slope: Float, yaw: Float = 0) -> PropFrame {
        PropFrame(origin: origin,
                  rotation: simd_quatf(angle: slope, axis: SIMD3<Float>(1, 0, 0))
                    * simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)))
    }

    /// Upright, with local -z pointing along the park heading `h` (radians,
    /// 0 = downhill, + = toward +x): the frame a prop "facing h" uses.
    static func facing(_ origin: SIMD3<Float>, slope: Float, heading h: Double) -> PropFrame {
        upright(origin, slope: slope, yaw: Float(-h))
    }
}

/// Shared colours and materials for the park.
enum ParkLook {
    static func c(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> { SIMD3<Float>(r, g, b) }
    static func c(_ rgb: RGB) -> SIMD3<Float> {
        SIMD3<Float>(Float(rgb.r) / 255, Float(rgb.g) / 255, Float(rgb.b) / 255)
    }
    static func c(_ rgb: RGBColor) -> SIMD3<Float> { SIMD3<Float>(Float(rgb.r), Float(rgb.g), Float(rgb.b)) }
    static func rgb(_ v: SIMD3<Float>) -> RGB {
        func b(_ x: Float) -> UInt8 { UInt8(max(0, min(255, (x * 255).rounded()))) }
        return RGB(b(v.x), b(v.y), b(v.z))
    }

    /// Template marker colours, replaced per placement (see `ParkMesh.append`).
    static let markerA = c(1, 0, 1)
    static let markerB = c(1, 0, 0.5)

    /// The park's static meshes carry baked lighting (`ParkLight`) and are drawn unlit.
    static let bakedLighting = true

    // Snow albedos: the groomed run a shade under the park features (so jumps,
    // pipes and boxes read brighter), off-piste a touch duller, ice bluer.
    static let runSnow = c(0.93, 0.94, 0.96)
    static let parkSnow = c(0.98, 0.98, 0.99)
    static let rampSnow = c(1.0, 1.0, 1.0)
    static let bankSnow = c(0.91, 0.92, 0.96)
    static let shadeSnow = c(ArtGenerator.snowShade)
    static let iceSnow = c(0.80, 0.87, 0.98)
    static let dyeBlue = c(0.45, 0.62, 1.0)
    static let knuckleDye = c(0.30, 0.48, 0.98)
    static let copingDye = c(0.22, 0.42, 1.0)
    static let deckLine = c(0.16, 0.20, 0.50)
    static let lipOrange = c(1.0, 0.5, 0.1)
    static let finishRed = c(0.85, 0.16, 0.2)
    static let steel = c(0.72, 0.76, 0.86)
    static let steelLight = c(0.86, 0.89, 0.96)
    static let steelDark = c(0.32, 0.35, 0.48)
    static let boxTop = c(0.98, 0.95, 0.78)
    static let boxBody = c(0.12, 0.16, 0.42)
    static let concrete = c(0.62, 0.63, 0.68)
    static let concreteDark = c(0.44, 0.45, 0.52)
    static let wood = c(0.50, 0.33, 0.22)
    static let woodLight = c(0.62, 0.43, 0.28)
    static let woodDark = c(0.34, 0.22, 0.16)
    static let bark = c(0.36, 0.25, 0.18)
    static let barkDark = c(0.24, 0.16, 0.12)
    static let logEnd = c(0.86, 0.70, 0.46)
    static let rock = c(0.36, 0.36, 0.44)
    static let rockDark = c(0.25, 0.25, 0.32)
    static let rockBrown = c(0.40, 0.34, 0.32)
    static let roofSnow = c(0.92, 0.95, 1.0)
    static let fenceOrange = c(1.0, 0.46, 0.08)
    static let postDark = c(0.2, 0.22, 0.35)
    static let pine = c(ArtGenerator.pine)
    static let pineDark = c(ArtGenerator.pineDark)
    static let pineLight = c(0.16, 0.42, 0.36)
    static let trunk = c(ArtGenerator.trunk)
    static let glowWarm = c(1.0, 0.86, 0.5)
    static let skin = c(0.95, 0.78, 0.62)

    /// Bright palette for inflatables, jackets, flags.
    static let party: [SIMD3<Float>] = [c(0.92, 0.18, 0.24), c(0.18, 0.45, 0.95), c(1.0, 0.78, 0.12),
                                        c(0.22, 0.80, 0.46), c(0.72, 0.30, 0.92), c(1.0, 0.50, 0.12),
                                        c(0.12, 0.80, 0.86), c(0.98, 0.40, 0.68)]

    static func lineColor(_ line: ParkLine?) -> SIMD3<Float> {
        switch line {
        case .jump?: return c(1.0, 0.52, 0.12)
        case .jib?: return c(0.70, 0.36, 1.0)
        case .freeride?: return c(0.22, 0.86, 0.48)
        case .finale?: return c(1.0, 0.82, 0.2)
        case nil: return c(0.9, 0.9, 1.0)
        }
    }

    static func lineRGB(_ line: ParkLine?) -> RGB { rgb(lineColor(line)) }

    /// Vertex-coloured with the lighting already baked in (unlit at runtime).
    static func vertexLit() -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = UIColor.white
        m.lightingModel = bakedLighting ? .constant : .lambert
        m.isDoubleSided = true
        return m
    }

    /// The snow: baked vertex colours times a tiny tiling grain texture
    /// (corduroy, wind ripples, glints). Nearest when close for crisp pixels,
    /// mipmapped with distance so it settles instead of shimmering.
    static func snowMaterial(_ grain: UIImage) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = grain
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.magnificationFilter = .nearest
        m.diffuse.minificationFilter = .linear
        m.diffuse.mipFilter = .linear
        m.lightingModel = .constant
        m.isDoubleSided = true
        return m
    }

    /// Unlit, vertex-coloured: lamps, lit windows, glowing signs at night.
    static func vertexGlow() -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = UIColor.white
        m.lightingModel = .constant
        m.isDoubleSided = true
        return m
    }

    /// Unlit, textured with the text atlas (nearest filtering: crisp pixels).
    static func textMaterial(_ image: UIImage) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = image
        m.diffuse.magnificationFilter = .nearest
        m.diffuse.minificationFilter = .nearest
        m.diffuse.mipFilter = .none
        m.lightingModel = .constant
        m.isDoubleSided = false
        return m
    }

    /// Deterministic hash noise in [-1, 1] for a point (stable across chunks).
    static func hash(_ x: Double, _ z: Double, _ salt: UInt64 = 0) -> Double {
        var h = UInt64(bitPattern: Int64((x * 100).rounded())) &* 0x9E3779B97F4A7C15
        h ^= UInt64(bitPattern: Int64((z * 100).rounded())) &* 0xC2B2AE3D27D4EB4F
        h ^= salt &* 0x165667B19E3779F9
        h = (h ^ (h >> 31)) &* 0xBF58476D1CE4E5B9
        h = (h ^ (h >> 29)) &* 0x94D049BB133111EB
        h ^= h >> 32
        return Double(h & 0xFFFF) / 32767.5 - 1
    }

    /// Stable hash of a string (FNV-1a), for per-feature variation.
    static func hash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }
}

@inline(__always) func clampf(_ v: Float, _ lo: Float, _ hi: Float) -> Float { min(max(v, lo), hi) }
