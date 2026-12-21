import Foundation
import simd

/// Baked lighting for the park's static meshes: the sun, sky fill and ground
/// bounce from `ArtGenerator.atmosphere`, evaluated per face at build time and
/// written into the vertex colours. The park materials are unlit (constant),
/// so this IS the final shading: free at runtime, identical in the headless
/// preview (Tools/preview), and fully under art control.
///
/// Look: stylised three-tone cel shading (sunlit / half / shadow) with the
/// transitions ordered-dithered per triangle, cool blue-violet shadow side,
/// per-vertex ambient occlusion (stored in the colour's alpha while building)
/// darkening creases, pipe bottoms, tree bases and the undersides of things.
struct ParkLight {
    /// Slope-frame direction toward the sun, and world up in the slope frame.
    let sun: SIMD3<Float>
    let up: SIMD3<Float>
    let sunColor: SIMD3<Float>
    let skyFill: SIMD3<Float>
    let bounceFill: SIMD3<Float>

    /// Cel thresholds on n·l, and the half-width of the dithered band at each.
    static let litEdge: Float = 0.30
    static let halfEdge: Float = 0.05
    static let band: Float = 0.035
    static let halfTone: Float = 0.52

    init(slope: Double) {
        let a = ArtGenerator.atmosphere
        let s = Float(slope)
        let w = SIMD3<Float>(Float(a.sunDirection.x), Float(a.sunDirection.y), Float(a.sunDirection.z))
        // world = Rx(-slope) * local  =>  local = Rx(slope) * world
        func toLocal(_ v: SIMD3<Float>) -> SIMD3<Float> {
            SIMD3<Float>(v.x, v.y * cos(s) - v.z * sin(s), v.y * sin(s) + v.z * cos(s))
        }
        sun = simd_normalize(toLocal(w))
        up = toLocal(SIMD3<Float>(0, 1, 0))
        func v(_ t: (Double, Double, Double)) -> SIMD3<Float> { SIMD3<Float>(Float(t.0), Float(t.1), Float(t.2)) }
        sunColor = v(a.sunBake)
        skyFill = v(a.skyFill)
        bounceFill = v(a.bounceFill)
    }

    /// How much sun a face gets (0, half tone or 1), dithered with `key` (0...1,
    /// a stable per-face hash) near the thresholds.
    @inline(__always) func tone(_ ndl: Float, key: Float) -> Float {
        let b = ParkLight.band
        let t2 = ParkLight.litEdge, t1 = ParkLight.halfEdge, mid = ParkLight.halfTone
        if ndl >= t2 + b { return 1 }
        if ndl >= t2 - b { return key < (ndl - (t2 - b)) / (2 * b) ? 1 : mid }
        if ndl >= t1 + b { return mid }
        if ndl >= t1 - b { return key < (ndl - (t1 - b)) / (2 * b) ? mid : 0 }
        return 0
    }

    /// Final colour of a surface with albedo `c`, unit normal `n` (slope frame)
    /// and ambient occlusion `ao` (1 = open sky).
    @inline(__always) func shade(_ c: SIMD3<Float>, normal n: SIMD3<Float>, ao: Float, key: Float) -> SIMD3<Float> {
        let ndl = simd_dot(n, sun)
        let s = tone(ndl, key: key)
        let u = simd_dot(n, up) * 0.5 + 0.5
        let fill: SIMD3<Float> = bounceFill + (skyFill - bounceFill) * u
        // Occlusion takes most of the fill and some of the sun (creases stay a bit lit).
        let sunAO: Float = 0.55 + 0.45 * ao
        var l: SIMD3<Float> = fill * ao
        l += sunColor * (s * sunAO)
        let r: SIMD3<Float> = c * l
        return SIMD3<Float>(min(r.x, 1), min(r.y, 1), min(r.z, 1))
    }

    /// Stable 0...1 hash of a face centroid (for the dither pattern).
    @inline(__always) static func key(_ p: SIMD3<Float>) -> Float {
        var h = UInt32(bitPattern: Int32(truncatingIfNeeded: Int((p.x * 7.3).rounded(.down))))
        h = h &* 0x9E3779B1 ^ UInt32(bitPattern: Int32(truncatingIfNeeded: Int((p.z * 7.3).rounded(.down))))
        h = h &* 0x85EBCA6B ^ UInt32(bitPattern: Int32(truncatingIfNeeded: Int((p.y * 5.1).rounded(.down))))
        h ^= h >> 13
        h = h &* 0xC2B2AE35
        h ^= h >> 16
        return Float(h & 0xFFFF) / 65536
    }
}

extension ParkMesh {
    /// Bakes the lighting into the vertex colours (albedo in, lit colour out).
    /// `gain` lifts the result for meshes drawn with a texture that darkens on
    /// average (the snow grain).
    mutating func bake(_ light: ParkLight, gain: Float = 1) {
        let n = vertexCount
        guard n >= 3 else { return }
        withRawBuffers { pos, nrm, col in
            var t = 0
            while t + 2 < n {
                let i = t * 3
                let nn = SIMD3<Float>(nrm[i], nrm[i + 1], nrm[i + 2])
                let cx = (pos[i] + pos[i + 3] + pos[i + 6]) / 3
                let cy = (pos[i + 1] + pos[i + 4] + pos[i + 7]) / 3
                let cz = (pos[i + 2] + pos[i + 5] + pos[i + 8]) / 3
                let key = ParkLight.key(SIMD3<Float>(cx, cy, cz))
                for v in 0..<3 {
                    let j = (t + v) * 4
                    let alb = SIMD3<Float>(col[j], col[j + 1], col[j + 2])
                    var c = light.shade(alb, normal: nn, ao: col[j + 3], key: key)
                    if gain != 1 { c = SIMD3<Float>(min(c.x * gain, 1), min(c.y * gain, 1), min(c.z * gain, 1)) }
                    col[j] = c.x; col[j + 1] = c.y; col[j + 2] = c.z; col[j + 3] = 1
                }
                t += 3
            }
        }
    }
}
