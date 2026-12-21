import Foundation

/// A tiny software rasterizer for previews: z-buffered triangles with
/// per-vertex colours (perspective-correct), optional nearest-sampled texture
/// (the sign text atlas), linear fog like SceneKit's, an equirectangular sky
/// background, perspective or top-down orthographic cameras.
struct Texture {
    var width: Int
    var height: Int
    var rgba: [UInt8]

    @inline(__always) func sample(_ u: Float, _ v: Float) -> SIMD3<Float> {
        let x = min(width - 1, max(0, Int(u * Float(width))))
        let y = min(height - 1, max(0, Int(v * Float(height))))
        let i = (y * width + x) * 4
        return SIMD3<Float>(Float(rgba[i]), Float(rgba[i + 1]), Float(rgba[i + 2])) / 255
    }

    /// Equirectangular lookup for a world-space direction. Convention (matches
    /// how the preview assumes SceneKit maps `scene.background`): the image
    /// centre (u = 0.5) is straight ahead along world -z, u grows toward +x.
    func sky(_ d: SIMD3<Float>) -> SIMD3<Float> {
        let u = 0.5 + atan2(d.x, -d.z) / (2 * .pi)
        let v = 0.5 - asin(max(-1, min(1, d.y))) / .pi
        return sample(u, v)
    }
}

/// One draw call's worth of geometry (slope-frame coordinates).
struct Batch {
    enum Shading { case baked, lambert, textured }
    var pos: [Float]
    var col: [Float]          // rgba per vertex (empty for textured)
    var nrm: [Float]
    var uv: [Float]           // per vertex (textured only)
    var shading: Shading
    var doubleSided = true
    /// Multiply by the snow grain texture (uv = tile units, repeating).
    var grain = false
    /// Far version, used beyond `lodDistance` (nil = keep this one; `hideBeyond` drops it).
    var lo: [Batch] = []
    var lodDistance: Float = .infinity
    var hideBeyond: Float = .infinity
    var center = SIMD3<Float>(0, 0, 0)
    var radius: Float = 0

    mutating func computeBounds() {
        guard pos.count >= 3 else { return }
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        var i = 0
        while i + 2 < pos.count {
            let p = SIMD3<Float>(pos[i], pos[i + 1], pos[i + 2])
            lo = SIMD3<Float>(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = SIMD3<Float>(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            i += 3
        }
        center = (lo + hi) / 2
        let d = hi - lo
        radius = (d * d).sum().squareRoot() / 2
        for k in self.lo.indices { self.lo[k].computeBounds() }
    }
}

struct Lighting {
    /// Legacy lambert (only for `.lambert` batches): world-space direction the
    /// light travels, its colour, and the ambient colour.
    var lightDir = SIMD3<Float>(-0.351, -0.783, -0.513)
    var lightColor = SIMD3<Float>(0.68, 0.72, 0.8)
    var ambient = SIMD3<Float>(0.45, 0.5, 0.75)
    var fogStart: Float = 60
    var fogEnd: Float = 280
    var fogColor = SIMD3<Float>(84, 108, 176) / 255
    var zFar: Float = 340
}

/// Camera in the slope frame (the park's own coordinates). `worldFromSlope`
/// rotates slope-frame vectors into the real world (the park is tilted).
struct PreviewCamera {
    var eye: SIMD3<Float>
    var target: SIMD3<Float>
    var up: SIMD3<Float>          // slope frame
    var fovY: Float = 75          // degrees (SceneKit fieldOfView, vertical)
    var ortho: (x0: Float, z0: Float, metersPerPixel: Float)? = nil
}

final class Raster {
    let w: Int
    let h: Int
    var color: [SIMD3<Float>]
    var depth: [Float]
    var lighting = Lighting()
    var atlas: Texture?
    /// Snow grain mip chain (level 0 = full res).
    var grainMips: [Texture] = []
    var grainGain: Float = 1
    var slope: Float = 0
    var triangles = 0

    init(width: Int, height: Int) {
        w = width
        h = height
        color = Array(repeating: SIMD3<Float>(0, 0, 0), count: w * h)
        depth = Array(repeating: .infinity, count: w * h)
    }

    /// Slope frame -> world (rotation about x by -slope, like `worldRoot`).
    func toWorld(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let c = cos(-slope), s = sin(-slope)
        return SIMD3<Float>(v.x, v.y * c - v.z * s, v.y * s + v.z * c)
    }

    // Camera basis (slope frame).
    private var eye = SIMD3<Float>(0, 0, 0)
    private var right = SIMD3<Float>(1, 0, 0)
    private var camUp = SIMD3<Float>(0, 1, 0)
    private var fwd = SIMD3<Float>(0, 0, -1)
    private var f: Float = 1
    private var aspect: Float = 1
    private var ortho: (x0: Float, z0: Float, mpp: Float)?

    func setCamera(_ c: PreviewCamera) {
        eye = c.eye
        fwd = pnorm(c.target - c.eye)
        right = pnorm(pcross(fwd, c.up))
        camUp = pcross(right, fwd)
        f = 1 / tan(c.fovY * .pi / 360)
        aspect = Float(w) / Float(h)
        ortho = c.ortho.map { ($0.x0, $0.z0, $0.metersPerPixel) }
    }

    func clearSky(_ sky: Texture?) {
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                depth[i] = .infinity
                guard let s = sky, ortho == nil else { color[i] = lighting.fogColor; continue }
                let sx = ((Float(x) + 0.5) / Float(w) * 2 - 1) * aspect / f
                let sy = (1 - (Float(y) + 0.5) / Float(h) * 2) / f
                let d = toWorld(pnorm(fwd + right * sx + camUp * sy))
                color[i] = s.sky(d)
            }
        }
    }

    @inline(__always) private func view(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let d = p - eye
        if ortho != nil { return SIMD3<Float>(d.x, -d.z, d.y) }   // x right, y "up" = uphill, z = height
        return SIMD3<Float>(pdot(d, right), pdot(d, camUp), pdot(d, fwd))   // z = depth (> 0 in front)
    }

    /// Draws a batch (and picks its LOD by distance like SceneKit).
    func draw(_ b: Batch) {
        guard !b.pos.isEmpty else { return }
        if ortho == nil {
            let dist = plen(b.center - eye)
            if dist > b.hideBeyond { return }
            if dist > b.lodDistance {
                for l in b.lo { draw(l) }
                return
            }
            // Frustum-ish cull: behind the camera or beyond the far plane.
            let v = view(b.center)
            if v.z < -b.radius || v.z - b.radius > lighting.zFar { return }
            let lim = (abs(v.x) * f / aspect - b.radius * 1.5 * f / aspect)
            if lim > v.z + b.radius * 2 && v.z > 0 { return }
        }
        let n = b.pos.count / 3
        var vs = [SIMD3<Float>](repeating: .zero, count: n)
        for i in 0..<n { vs[i] = view(SIMD3<Float>(b.pos[i * 3], b.pos[i * 3 + 1], b.pos[i * 3 + 2])) }
        var t = 0
        while t + 2 < n {
            var c0 = SIMD3<Float>(1, 1, 1), c1 = c0, c2 = c0
            var uv0 = SIMD2<Float>(0, 0), uv1 = uv0, uv2 = uv0
            if b.shading == .textured || b.grain {
                uv0 = SIMD2<Float>(b.uv[t * 2], b.uv[t * 2 + 1])
                uv1 = SIMD2<Float>(b.uv[t * 2 + 2], b.uv[t * 2 + 3])
                uv2 = SIMD2<Float>(b.uv[t * 2 + 4], b.uv[t * 2 + 5])
            }
            if b.shading != .textured {
                c0 = SIMD3<Float>(b.col[t * 4], b.col[t * 4 + 1], b.col[t * 4 + 2])
                c1 = SIMD3<Float>(b.col[t * 4 + 4], b.col[t * 4 + 5], b.col[t * 4 + 6])
                c2 = SIMD3<Float>(b.col[t * 4 + 8], b.col[t * 4 + 9], b.col[t * 4 + 10])
                if b.shading == .lambert {
                    let nn = toWorld(SIMD3<Float>(b.nrm[t * 3], b.nrm[t * 3 + 1], b.nrm[t * 3 + 2]))
                    let l = lighting.ambient + lighting.lightColor * max(0, pdot(nn, -lighting.lightDir))
                    c0 *= l; c1 *= l; c2 *= l
                }
            }
            triangle(vs[t], vs[t + 1], vs[t + 2], c0, c1, c2, uv0, uv1, uv2, textured: b.shading == .textured,
                     cull: !b.doubleSided, grain: b.grain && !grainMips.isEmpty)
            t += 3
        }
    }

    private struct V { var p: SIMD3<Float>; var c: SIMD3<Float>; var uv: SIMD2<Float> }

    private func triangle(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                          _ ca: SIMD3<Float>, _ cb: SIMD3<Float>, _ cc: SIMD3<Float>,
                          _ ua: SIMD2<Float>, _ ub: SIMD2<Float>, _ uc: SIMD2<Float>, textured: Bool, cull: Bool,
                          grain: Bool) {
        let near: Float = 0.1
        var poly = [V(p: a, c: ca, uv: ua), V(p: b, c: cb, uv: ub), V(p: c, c: cc, uv: uc)]
        if ortho == nil {
            if a.z < near && b.z < near && c.z < near { return }
            if a.z > lighting.zFar && b.z > lighting.zFar && c.z > lighting.zFar { return }
            if a.z < near || b.z < near || c.z < near {
                var out: [V] = []
                for i in 0..<3 {
                    let p = poly[i], q = poly[(i + 1) % 3]
                    if p.p.z >= near { out.append(p) }
                    if (p.p.z >= near) != (q.p.z >= near) {
                        let t = (near - p.p.z) / (q.p.z - p.p.z)
                        out.append(V(p: p.p + (q.p - p.p) * t, c: p.c + (q.c - p.c) * t, uv: p.uv + (q.uv - p.uv) * t))
                    }
                }
                poly = out
            }
        }
        guard poly.count >= 3 else { return }
        for i in 1..<(poly.count - 1) { raster(poly[0], poly[i], poly[i + 1], textured: textured, cull: cull, grain: grain) }
    }

    private func raster(_ a: V, _ b: V, _ c: V, textured: Bool, cull: Bool, grain: Bool) {
        // Screen positions.
        func scr(_ p: SIMD3<Float>) -> SIMD2<Float> {
            if let o = ortho {
                return SIMD2<Float>(p.x / o.mpp + (eye.x - o.x0) / o.mpp, p.y / o.mpp + (o.z0 - eye.z) / o.mpp)
            }
            let sx = p.x / p.z * f / aspect, sy = p.y / p.z * f
            return SIMD2<Float>((sx * 0.5 + 0.5) * Float(w), (0.5 - sy * 0.5) * Float(h))
        }
        let pa = scr(a.p), pb = scr(b.p), pc = scr(c.p)
        let area = (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
        if abs(area) < 1e-9 { return }
        // Screen y points down: counter-clockwise in view (front) = negative area here.
        if cull && area > 0 { return }
        triangles += 1
        let minX = max(0, Int(min(pa.x, pb.x, pc.x).rounded(.down)))
        let maxX = min(w - 1, Int(max(pa.x, pb.x, pc.x).rounded(.up)))
        let minY = max(0, Int(min(pa.y, pb.y, pc.y).rounded(.down)))
        let maxY = min(h - 1, Int(max(pa.y, pb.y, pc.y).rounded(.up)))
        guard minX <= maxX, minY <= maxY else { return }
        var mip: Texture?
        if grain {
            let n0 = Float(grainMips[0].width)
            let d1 = (b.uv - a.uv) * n0, d2 = (c.uv - a.uv) * n0
            let uvArea = abs(d1.x * d2.y - d1.y * d2.x)
            let lod = max(0, 0.5 * log2(max(uvArea / abs(area), 1e-6)))
            mip = grainMips[min(grainMips.count - 1, Int(lod.rounded()))]
        }
        let persp = ortho == nil
        // Perspective-correct attributes: interpolate attr / z and 1 / z.
        let iza: Float = persp ? 1 / a.p.z : 1, izb: Float = persp ? 1 / b.p.z : 1, izc: Float = persp ? 1 / c.p.z : 1
        let inv = 1 / area
        let fs = lighting.fogStart, fe = lighting.fogEnd
        for y in minY...maxY {
            let py = Float(y) + 0.5
            for x in minX...maxX {
                let px = Float(x) + 0.5
                var w0 = ((pb.x - px) * (pc.y - py) - (pb.y - py) * (pc.x - px)) * inv
                var w1 = ((pc.x - px) * (pa.y - py) - (pc.y - py) * (pa.x - px)) * inv
                var w2 = 1 - w0 - w1
                if w0 < -1e-5 || w1 < -1e-5 || w2 < -1e-5 { continue }
                let iz = w0 * iza + w1 * izb + w2 * izc
                let i = y * w + x
                let z: Float
                if persp { z = 1 / iz } else { z = -(w0 * a.p.z + w1 * b.p.z + w2 * c.p.z) }
                if z >= depth[i] { continue }
                depth[i] = z
                if persp { w0 *= iza / iz; w1 *= izb / iz; w2 *= izc / iz }
                var col: SIMD3<Float>
                if textured {
                    let uv = a.uv * w0 + b.uv * w1 + c.uv * w2
                    col = atlas?.sample(uv.x, uv.y) ?? SIMD3<Float>(1, 0, 1)
                } else {
                    col = a.c * w0 + b.c * w1 + c.c * w2
                    if let m = mip {
                        let uv = a.uv * w0 + b.uv * w1 + c.uv * w2
                        let u = uv.x - uv.x.rounded(.down), v = uv.y - uv.y.rounded(.down)
                        col = col * m.sample(u, v) * grainGain
                        col = SIMD3<Float>(min(col.x, 1), min(col.y, 1), min(col.z, 1))
                    }
                }
                if persp && z > fs {
                    let t = min(1, (z - fs) / (fe - fs))
                    col = col + (lighting.fogColor - col) * t
                }
                color[i] = col
            }
        }
    }

    // MARK: Overlays (map annotations)

    func dot2(_ x: Int, _ y: Int, _ c: SIMD3<Float>, r: Int = 1) {
        for dy in -r...r { for dx in -r...r {
            let xx = x + dx, yy = y + dy
            if xx >= 0, yy >= 0, xx < w, yy < h { color[yy * w + xx] = c }
        } }
    }

    func line(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, _ c: SIMD3<Float>, r: Int = 0) {
        let n = max(1, Int(max(abs(x1 - x0), abs(y1 - y0)).rounded(.up)))
        for k in 0...n {
            let t = Float(k) / Float(n)
            dot2(Int(x0 + (x1 - x0) * t), Int(y0 + (y1 - y0) * t), c, r: r)
        }
    }

    /// RGB bytes, upscaled `k` times with nearest-neighbour.
    func bytes(scale k: Int = 1) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: w * h * 3 * k * k)
        let ow = w * k
        for y in 0..<(h * k) {
            for x in 0..<ow {
                let c = color[(y / k) * w + x / k]
                let o = (y * ow + x) * 3
                out[o] = UInt8(max(0, min(255, c.x * 255 + 0.5)))
                out[o + 1] = UInt8(max(0, min(255, c.y * 255 + 0.5)))
                out[o + 2] = UInt8(max(0, min(255, c.z * 255 + 0.5)))
            }
        }
        return out
    }
}

/// Box-filtered mip chain of a small square texture.
func mipChain(_ t: Texture) -> [Texture] {
    var out = [t]
    var cur = t
    while cur.width > 1 && cur.height > 1 {
        let w = cur.width / 2, h = cur.height / 2
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { for ch in 0..<3 {
            var sum = 0
            for dy in 0..<2 { for dx in 0..<2 { sum += Int(cur.rgba[((y * 2 + dy) * cur.width + x * 2 + dx) * 4 + ch]) } }
            px[(y * w + x) * 4 + ch] = UInt8(sum / 4)
        } } }
        cur = Texture(width: w, height: h, rgba: px)
        out.append(cur)
    }
    return out
}

@inline(__always) func pdot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
@inline(__always) func pcross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3<Float>(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
@inline(__always) func plen(_ a: SIMD3<Float>) -> Float { pdot(a, a).squareRoot() }
@inline(__always) func pnorm(_ a: SIMD3<Float>) -> SIMD3<Float> { a / max(plen(a), 1e-12) }
