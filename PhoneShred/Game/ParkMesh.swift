import SceneKit
import simd
import UIKit

/// Flat-shaded triangle soup with per-face vertex colours: the chunky low-poly
/// look. All of the park's static geometry (terrain, features, props) is built
/// into a few of these, one per z chunk, so the whole park is a few dozen draw
/// calls and SceneKit can frustum-cull whole chunks.
struct ParkMesh {
    private(set) var positions: [SCNVector3] = []
    private(set) var normals: [SCNVector3] = []
    private(set) var colors: [Float] = []

    var isEmpty: Bool { positions.isEmpty }
    var triangleCount: Int { positions.count / 3 }

    /// Adds a triangle with an explicit face normal; winding is fixed up to match it
    /// (SceneKit front faces are counter-clockwise).
    mutating func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                      normal n: SIMD3<Float>, color: SIMD3<Float>) {
        var b = b
        var c = c
        if simd_dot(simd_cross(b - a, c - a), n) < 0 { swap(&b, &c) }
        for v in [a, b, c] {
            positions.append(SCNVector3(v.x, v.y, v.z))
            normals.append(SCNVector3(n.x, n.y, n.z))
            colors.append(contentsOf: [color.x, color.y, color.z, 1])
        }
    }

    /// Triangle whose normal is computed and flipped to face `outward`.
    mutating func faceTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                          outward: SIMD3<Float>, color: SIMD3<Float>) {
        let cr = simd_cross(b - a, c - a)
        let l = simd_length(cr)
        guard l > 1e-9 else { return }
        var n = cr / l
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
        // +x / -x
        faceQuad(p(1, -1, -1), p(1, 1, -1), p(1, 1, 1), p(1, -1, 1), outward: ax, color: color)
        faceQuad(p(-1, -1, -1), p(-1, -1, 1), p(-1, 1, 1), p(-1, 1, -1), outward: -ax, color: color)
        // +z / -z
        faceQuad(p(-1, -1, 1), p(1, -1, 1), p(1, 1, 1), p(-1, 1, 1), outward: az, color: color * 0.94)
        faceQuad(p(-1, -1, -1), p(-1, 1, -1), p(1, 1, -1), p(1, -1, -1), outward: -az, color: color * 0.94)
        // +y (and optionally -y)
        faceQuad(p(-1, 1, -1), p(-1, 1, 1), p(1, 1, 1), p(1, 1, -1), outward: ay, color: top ?? color)
        if bottom {
            faceQuad(p(-1, -1, -1), p(1, -1, -1), p(1, -1, 1), p(-1, -1, 1), outward: -ay, color: color * 0.8)
        }
    }

    /// A square-section beam from `a` to `b` (world/slope-frame points).
    mutating func beam(from a: SIMD3<Float>, to b: SIMD3<Float>, thickness t: Float, color: SIMD3<Float>,
                       up: SIMD3<Float> = SIMD3<Float>(0, 1, 0)) {
        let d = b - a
        let len = simd_length(d)
        guard len > 1e-5 else { return }
        let fwd = d / len
        var side = simd_cross(fwd, up)
        if simd_length(side) < 1e-4 { side = simd_cross(fwd, SIMD3<Float>(1, 0, 0)) }
        side = simd_normalize(side) * (t / 2)
        let upv = simd_normalize(simd_cross(side, fwd)) * (t / 2)
        let a0 = a - side - upv, a1 = a + side - upv, a2 = a + side + upv, a3 = a - side + upv
        let b0 = b - side - upv, b1 = b + side - upv, b2 = b + side + upv, b3 = b - side + upv
        faceQuad(a2, b2, b3, a3, outward: upv, color: color)
        faceQuad(a0, a1, b1, b0, outward: -upv, color: color * 0.8)
        faceQuad(a1, b1, b2, a2, outward: side, color: color * 0.92)
        faceQuad(a0, a3, b3, b0, outward: -side, color: color * 0.92)
    }

    /// Low-poly cone (no base) in a prop frame. `base` is the centre of its base.
    mutating func cone(_ f: PropFrame, base: SIMD3<Float>, radius r: Float, height h: Float, segments n: Int,
                       color: SIMD3<Float>, phase: Float = 0, shade: Bool = true) {
        let apex = f.point(base + SIMD3<Float>(0, h, 0))
        for i in 0..<n {
            let a0 = phase + Float(i) / Float(n) * 2 * .pi
            let a1 = phase + Float(i + 1) / Float(n) * 2 * .pi
            let p0 = f.point(base + SIMD3<Float>(cos(a0) * r, 0, sin(a0) * r))
            let p1 = f.point(base + SIMD3<Float>(cos(a1) * r, 0, sin(a1) * r))
            let mid = (a0 + a1) / 2
            let out = f.vector(SIMD3<Float>(cos(mid), 0.3, sin(mid)))
            // Alternate faces a touch darker: reads as facets even under flat light.
            let c = shade && i % 2 == 1 ? color * 0.9 : color
            faceTri(apex, p0, p1, outward: out, color: c)
        }
    }

    /// Low-poly cylinder (sides + top) in a prop frame.
    mutating func cylinder(_ f: PropFrame, base: SIMD3<Float>, radius r: Float, height h: Float, segments n: Int,
                           color: SIMD3<Float>, top: SIMD3<Float>? = nil) {
        let topC = f.point(base + SIMD3<Float>(0, h, 0))
        for i in 0..<n {
            let a0 = Float(i) / Float(n) * 2 * .pi
            let a1 = Float(i + 1) / Float(n) * 2 * .pi
            let d0 = SIMD3<Float>(cos(a0) * r, 0, sin(a0) * r)
            let d1 = SIMD3<Float>(cos(a1) * r, 0, sin(a1) * r)
            let b0 = f.point(base + d0), b1 = f.point(base + d1)
            let t0 = f.point(base + d0 + SIMD3<Float>(0, h, 0)), t1 = f.point(base + d1 + SIMD3<Float>(0, h, 0))
            let mid = (a0 + a1) / 2
            faceQuad(b0, b1, t1, t0, outward: f.vector(SIMD3<Float>(cos(mid), 0, sin(mid))),
                     color: i % 2 == 1 ? color * 0.9 : color)
            faceTri(topC, t0, t1, outward: f.vector(SIMD3<Float>(0, 1, 0)), color: top ?? color)
        }
    }

    mutating func append(_ o: ParkMesh) {
        positions.append(contentsOf: o.positions)
        normals.append(contentsOf: o.normals)
        colors.append(contentsOf: o.colors)
    }

    func geometry(material: SCNMaterial) -> SCNGeometry {
        let vertexSource = SCNGeometrySource(vertices: positions)
        let normalSource = SCNGeometrySource(normals: normals)
        let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSource = SCNGeometrySource(data: colorData,
                                            semantic: .color,
                                            vectorCount: positions.count,
                                            usesFloatComponents: true,
                                            componentsPerVector: 4,
                                            bytesPerComponent: MemoryLayout<Float>.size,
                                            dataOffset: 0,
                                            dataStride: MemoryLayout<Float>.size * 4)
        let indices = (0..<UInt32(positions.count)).map { $0 }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geo = SCNGeometry(sources: [vertexSource, normalSource, colorSource], elements: [element])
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

    /// Lying on the run (follows the slope frame), turned by `yaw` (radians, + = toward -x... same
    /// sense as SceneKit's y rotation).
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
}

/// Collects geometry into z chunks (frustum culling) and turns them into nodes.
struct ParkChunks {
    let zTop: Double
    let size: Double
    private(set) var meshes: [Int: ParkMesh] = [:]

    init(zTop: Double, size: Double) {
        self.zTop = zTop
        self.size = size
    }

    func index(forZ z: Double) -> Int { max(0, Int(((zTop - z) / size).rounded(.down))) }

    /// z range [bottom, top] of chunk `i`.
    func range(_ i: Int) -> (bottom: Double, top: Double) {
        (zTop - Double(i + 1) * size, zTop - Double(i) * size)
    }

    mutating func add(atZ z: Double, _ body: (inout ParkMesh) -> Void) {
        body(&meshes[index(forZ: z), default: ParkMesh()])
    }

    mutating func add(chunk i: Int, _ body: (inout ParkMesh) -> Void) {
        body(&meshes[i, default: ParkMesh()])
    }

    var triangleCount: Int { meshes.values.reduce(0) { $0 + $1.triangleCount } }

    func nodes(material: SCNMaterial, name: String) -> [SCNNode] {
        meshes.keys.sorted().compactMap { i in
            guard let m = meshes[i], !m.isEmpty else { return nil }
            let node = SCNNode(geometry: m.geometry(material: material))
            node.name = "\(name)-\(i)"
            node.castsShadow = false
            return node
        }
    }
}

/// Shared colours and materials for the park.
enum ParkLook {
    static func c(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> { SIMD3<Float>(r, g, b) }
    static func c(_ rgb: RGB) -> SIMD3<Float> {
        SIMD3<Float>(Float(rgb.r) / 255, Float(rgb.g) / 255, Float(rgb.b) / 255)
    }

    static let runSnow = c(0.86, 0.90, 1.0)
    static let parkSnow = c(0.93, 0.95, 1.0)
    static let rampSnow = c(0.98, 0.98, 1.0)
    static let bankSnow = c(0.74, 0.81, 0.97)
    static let shadeSnow = c(ArtGenerator.snowShade)
    static let dyeBlue = c(0.45, 0.62, 1.0)
    static let knuckleDye = c(0.30, 0.48, 0.98)
    static let lipOrange = c(1.0, 0.5, 0.1)
    static let finishRed = c(0.85, 0.16, 0.2)
    static let steel = c(0.72, 0.76, 0.86)
    static let steelDark = c(0.32, 0.35, 0.48)
    static let boxTop = c(0.98, 0.95, 0.78)
    static let boxBody = c(0.12, 0.16, 0.42)
    static let wood = c(0.50, 0.33, 0.22)
    static let woodDark = c(0.34, 0.22, 0.16)
    static let roofSnow = c(0.92, 0.95, 1.0)
    static let fenceOrange = c(1.0, 0.46, 0.08)
    static let postDark = c(0.2, 0.22, 0.35)
    static let pine = c(ArtGenerator.pine)
    static let pineDark = c(ArtGenerator.pineDark)
    static let trunk = c(ArtGenerator.trunk)
    static let glowWarm = c(1.0, 0.86, 0.5)

    static func lineColor(_ line: ParkLine?) -> SIMD3<Float> {
        switch line {
        case .jump?: return c(1.0, 0.52, 0.12)
        case .jib?: return c(0.70, 0.36, 1.0)
        case .freeride?: return c(0.22, 0.86, 0.48)
        case .finale?: return c(1.0, 0.82, 0.2)
        case nil: return c(0.9, 0.9, 1.0)
        }
    }

    static func lineRGB(_ line: ParkLine?) -> RGB {
        let v = lineColor(line)
        return RGB(UInt8(v.x * 255), UInt8(v.y * 255), UInt8(v.z * 255))
    }

    /// Lit, vertex-coloured (the colour comes from the mesh).
    static func vertexLit() -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = UIColor.white
        m.lightingModel = .lambert
        m.isDoubleSided = true
        return m
    }

    /// Unlit, vertex-coloured: lamps, lit windows, signs at night.
    static func vertexGlow() -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = UIColor.white
        m.lightingModel = .constant
        m.isDoubleSided = true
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
}
