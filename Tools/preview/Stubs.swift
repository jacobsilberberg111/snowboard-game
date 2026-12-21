import Foundation
#if canImport(simd)
import simd
#endif

// Minimal stand-ins for the SceneKit / UIKit bits the park renderer touches, so
// the real mesh builders (PhoneShred/Game/Park*.swift) compile headless on
// Linux. Nothing here draws: the preview reads the builders' raw vertex arrays.

final class UIColor: NSObject {
    let r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
    init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { r = red; g = green; b = blue; a = alpha }
    init(white: CGFloat, alpha: CGFloat) { r = white; g = white; b = white; a = alpha }
    static var white: UIColor { UIColor(white: 1, alpha: 1) }
    static var black: UIColor { UIColor(white: 0, alpha: 1) }
}

final class UIImage: NSObject {}

extension PixelCanvas {
    func uiImage() -> UIImage { UIImage() }
}

enum SCNFilterMode: Int { case none = 0, nearest, linear }
enum SCNWrapMode: Int { case clamp = 1, `repeat`, clampToBorder, mirror }

final class SCNMaterialProperty: NSObject {
    var contents: Any?
    var intensity: CGFloat = 1
    var magnificationFilter: SCNFilterMode = .linear
    var minificationFilter: SCNFilterMode = .linear
    var mipFilter: SCNFilterMode = .none
    var wrapS: SCNWrapMode = .clamp
    var wrapT: SCNWrapMode = .clamp
}

final class SCNMaterial: NSObject {
    struct LightingModel: Equatable {
        let raw: String
        static let phong = LightingModel(raw: "p"), blinn = LightingModel(raw: "b"), lambert = LightingModel(raw: "l"),
                   constant = LightingModel(raw: "c"), physicallyBased = LightingModel(raw: "pb")
    }
    let diffuse = SCNMaterialProperty()
    let emission = SCNMaterialProperty()
    let ambient = SCNMaterialProperty()
    var lightingModel: LightingModel = .blinn
    var isDoubleSided = false
    var writesToDepthBuffer = true
    var readsFromDepthBuffer = true
    var transparency: CGFloat = 1
    var locksAmbientWithDiffuse = true
}

final class SCNGeometrySource: NSObject {
    struct Semantic: Equatable {
        let raw: String
        static let vertex = Semantic(raw: "v"), normal = Semantic(raw: "n"), color = Semantic(raw: "c"), texcoord = Semantic(raw: "t")
    }
    init(data: Data, semantic: SCNGeometrySource.Semantic, vectorCount: Int, usesFloatComponents floatComponents: Bool,
         componentsPerVector: Int, bytesPerComponent: Int, dataOffset offset: Int, dataStride stride: Int) {}
}

enum SCNGeometryPrimitiveType: Int { case triangles = 0, triangleStrip, line, point, polygon }

final class SCNGeometryElement: NSObject {
    init<IndexType: FixedWidthInteger>(indices: [IndexType], primitiveType: SCNGeometryPrimitiveType) {}
}

class SCNGeometry: NSObject {
    override init() {}
    convenience init(sources: [SCNGeometrySource], elements: [SCNGeometryElement]?) { self.init() }
    var materials: [SCNMaterial] = []
    var levelsOfDetail: [SCNLevelOfDetail]?
}

final class SCNLevelOfDetail: NSObject {
    init(geometry: SCNGeometry?, worldSpaceDistance distance: CGFloat) {}
}

class SCNNode: NSObject {
    override init() {}
    init(geometry: SCNGeometry?) { self.geometry = geometry }
    var name: String?
    var geometry: SCNGeometry?
    var castsShadow = true
    var renderingOrder = 0
    private(set) var childNodes: [SCNNode] = []
    func addChildNode(_ child: SCNNode) { childNodes.append(child) }
}

#if !canImport(simd)
typealias simd_float3 = SIMD3<Float>
func simd_dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
func simd_cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3<Float>(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
func simd_length(_ a: SIMD3<Float>) -> Float { simd_dot(a, a).squareRoot() }
func simd_length_squared(_ a: SIMD3<Float>) -> Float { simd_dot(a, a) }
func simd_normalize(_ a: SIMD3<Float>) -> SIMD3<Float> { a / simd_length(a) }
func simd_distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_length(a - b) }
func simd_mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: SIMD3<Float>) -> SIMD3<Float> { a + (b - a) * t }
struct simd_quatf: Equatable {
    var vector: SIMD4<Float>
    init(vector: SIMD4<Float>) { self.vector = vector }
    init(ix: Float, iy: Float, iz: Float, r: Float) { vector = SIMD4(ix, iy, iz, r) }
    init(angle: Float, axis: SIMD3<Float>) {
        let s = sin(angle / 2)
        vector = SIMD4(axis.x * s, axis.y * s, axis.z * s, cos(angle / 2))
    }
    init(from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let c = simd_cross(a, b)
        let d = simd_dot(a, b)
        if d < -0.999999 {
            // Opposite: any perpendicular axis, half a turn.
            var ax = simd_cross(SIMD3<Float>(1, 0, 0), a)
            if simd_length(ax) < 1e-4 { ax = simd_cross(SIMD3<Float>(0, 1, 0), a) }
            ax = simd_normalize(ax)
            vector = SIMD4(ax.x, ax.y, ax.z, 0)
            return
        }
        let q = SIMD4<Float>(c.x, c.y, c.z, 1 + d)
        vector = q / (q * q).sum().squareRoot()
    }
    var imag: SIMD3<Float> { SIMD3(vector.x, vector.y, vector.z) }
    var real: Float { vector.w }
    var inverse: simd_quatf { simd_quatf(vector: SIMD4(-vector.x, -vector.y, -vector.z, vector.w)) }
    func act(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let u = imag, s = real
        return 2 * simd_dot(u, p) * u + (s * s - simd_dot(u, u)) * p + 2 * s * simd_cross(u, p)
    }
    static func * (a: simd_quatf, b: simd_quatf) -> simd_quatf {
        let av = a.imag, bv = b.imag
        let w = a.real * b.real - simd_dot(av, bv)
        let xyz = a.real * bv + b.real * av + simd_cross(av, bv)
        return simd_quatf(vector: SIMD4<Float>(xyz.x, xyz.y, xyz.z, w))
    }
}
#endif
