import SceneKit
import simd
import UIKit

/// Builds the whole static park: terrain, features and props, chunked.
enum ParkScene {
    static let chunkSize = 60.0

    static func build(_ course: Course) -> SCNNode {
        let root = SCNNode()
        root.name = "park"
        let layout = ParkProps.layout(course)
        var chunks = ParkChunks(zTop: ParkTerrain.zTop(course), size: chunkSize)
        ParkTerrain.build(course, pads: layout.pads, into: &chunks)
        ParkFeatures.build(course, into: &chunks)
        var glow = ParkMesh()
        var signs: [SCNNode] = []
        ParkProps.build(course, layout: layout, chunks: &chunks, glow: &glow, signs: &signs)

        let lit = ParkLook.vertexLit()
        for n in chunks.nodes(material: lit, name: "park") {
            root.addChildNode(n)
        }
        if !glow.isEmpty {
            let g = SCNNode(geometry: glow.geometry(material: ParkLook.vertexGlow()))
            g.name = "parkGlow"
            g.castsShadow = false
            root.addChildNode(g)
        }
        for s in signs {
            root.addChildNode(s)
        }
        return root
    }
}

/// Scenery and landmarks: trees, edge poles, floodlights, start huts and gate,
/// line arches, the chairlift, the DJ stage, the finish corral and the lodge.
enum ParkProps {
    struct Layout {
        var liftX: Double
        var terraceY: Double
        var djX: Double
        var djZ: Double
        var djY: Double
        var pads: [ParkTerrain.Pad]
    }

    static func layout(_ course: Course) -> Layout {
        let hw = course.halfWidth
        let top = ParkTerrain.zTop(course) + 50, bottom = ParkTerrain.zBottom(course) - 50
        // A cat-track terrace along the right bank carries the chairlift.
        let terraceY = course.bankHeight(x: hw + 5)
        let terrace = ParkTerrain.Pad(minX: hw + 5, maxX: hw + 13, minZ: bottom, maxZ: top, y: terraceY)
        // DJ stage cut into the left bank beside the finale.
        let finale = course.kickers.first { $0.line == .finale } ?? course.kickers.last
        let djZ = finale.map { $0.zStart - 20 } ?? course.finishZ + 60
        let djY = course.bankHeight(x: hw + 4)
        let dj = ParkTerrain.Pad(minX: -(hw + 16), maxX: -(hw + 4), minZ: djZ - 13, maxZ: djZ + 13, y: djY)
        return Layout(liftX: hw + 9, terraceY: terraceY, djX: -(hw + 10), djZ: djZ, djY: djY, pads: [terrace, dj])
    }

    static func build(_ course: Course, layout: Layout, chunks: inout ParkChunks, glow: inout ParkMesh,
                      signs: inout [SCNNode]) {
        func ground(_ x: Double, _ z: Double) -> Double { ParkTerrain.height(course, pads: layout.pads, x: x, z: z) }

        addTrees(course, layout: layout, chunks: &chunks)
        addEdgePoles(course, chunks: &chunks)
        addFloodlights(course, chunks: &chunks, glow: &glow)
        addStart(course, chunks: &chunks, glow: &glow, signs: &signs)
        addLineArches(course, chunks: &chunks, signs: &signs)
        addLift(course, layout: layout, chunks: &chunks)
        addDJ(course, layout: layout, chunks: &chunks, glow: &glow, signs: &signs)
        addFinish(course, chunks: &chunks, glow: &glow, signs: &signs, ground: ground)
    }

    // MARK: Trees

    static func addTree(_ mesh: inout ParkMesh, at base: SIMD3<Float>, slope: Float, scale s: Float, yaw: Float,
                        snowy: Float) {
        let f = PropFrame.upright(base, slope: slope, yaw: yaw)
        mesh.box(f, center: SIMD3<Float>(0, 0.5 * s, 0), size: SIMD3<Float>(0.35 * s, 1.0 * s, 0.35 * s),
                 color: ParkLook.trunk)
        let snow = ParkLook.c(0.9, 0.93, 1.0)
        // (bottom radius, height, base y)
        let tiers: [(Float, Float, Float)] = [(1.5, 2.0, 1.0), (1.15, 1.7, 2.15), (0.8, 1.4, 3.2)]
        for (i, t) in tiers.enumerated() {
            let (r, h, y) = t
            let col = i % 2 == 0 ? ParkLook.pineDark : ParkLook.pine
            mesh.cone(f, base: SIMD3<Float>(0, y * s, 0), radius: r * s, height: h * s, segments: 6, color: col,
                      phase: Float(i) * 0.5)
            let cap = 0.4 + 0.2 * snowy
            mesh.cone(f, base: SIMD3<Float>(0, (y + h * (1 - cap)) * s + 0.02, 0), radius: r * cap * 1.08 * s,
                      height: h * cap * s, segments: 6, color: snow, phase: Float(i) * 0.5)
        }
    }

    static func addTrees(_ course: Course, layout: Layout, chunks: inout ParkChunks) {
        let hw = course.halfWidth
        let slope = Float(course.slopeAngle)
        var rng = SeededRandom(seed: 0x7EE5)
        let w = ParkTerrain.meshHalfWidth - 2
        var z = ParkTerrain.zTop(course) - 2
        let zEnd = ParkTerrain.zBottom(course) + 4
        while z > zEnd {
            for side in [-1.0, 1.0] {
                // Clumps: a slow wave decides how dense the forest is here.
                let density = 0.55 + 0.35 * sin(z * 0.045 + side * 1.7)
                let count = rng.unit() < density ? (rng.unit() < 0.45 ? 2 : 1) : 0
                for _ in 0..<count {
                    let inner = side > 0 ? layout.liftX + 7 : hw + 3.5
                    let x = side * rng.range(inner, w)
                    let tz = z + rng.range(-2.5, 2.5)
                    // Keep the DJ stage clear.
                    if side < 0 && abs(tz - layout.djZ) < 22 && x > -(hw + 22) { continue }
                    let base = ParkTerrain.height(course, pads: layout.pads, x: x, z: tz) - 0.3
                    let s = Float(rng.range(0.75, 1.6))
                    let yaw = Float(rng.range(0, 2 * Double.pi))
                    let snowy = Float(rng.unit())
                    chunks.add(atZ: tz) { m in
                        addTree(&m, at: SIMD3<Float>(Float(x), Float(base), Float(tz)), slope: slope, scale: s,
                                yaw: yaw, snowy: snowy)
                    }
                }
            }
            z -= 4.5
        }
        // A few trees uphill of the start and around the lodge frame the ends.
        for i in 0..<14 {
            let x = (i % 2 == 0 ? -1.0 : 1.0) * rng.range(12, hw + 2)
            let tz = course.startZ + rng.range(26, 38)
            let s = Float(rng.range(0.9, 1.7))
            let yaw = Float(rng.range(0, 6.28))
            chunks.add(atZ: tz) { m in
                addTree(&m, at: SIMD3<Float>(Float(x), -0.3, Float(tz)), slope: slope, scale: s, yaw: yaw, snowy: 0.5)
            }
        }
    }

    // MARK: Poles and lights

    /// World-up expressed in the slope frame.
    static func worldUp(_ course: Course) -> SIMD3<Float> {
        let a = Float(course.slopeAngle)
        return SIMD3<Float>(0, cos(a), sin(a))
    }

    static func addEdgePoles(_ course: Course, chunks: inout ParkChunks) {
        let up = worldUp(course)
        let x = course.halfWidth + 0.6
        var z = course.startZ
        while z >= course.finishZ {
            for sx in [-x, x] {
                let base = SIMD3<Float>(Float(sx), Float(course.bankHeight(x: sx)) - 0.1, Float(z))
                chunks.add(atZ: z) { m in
                    m.beam(from: base, to: base + up * 1.2, thickness: 0.12, color: ParkLook.fenceOrange,
                           up: SIMD3<Float>(0, 0, 1))
                    m.beam(from: base + up * 1.2, to: base + up * 1.8, thickness: 0.12, color: ParkLook.c(0.1, 0.1, 0.15),
                           up: SIMD3<Float>(0, 0, 1))
                }
            }
            z -= 25
        }
    }

    static func addFloodlights(_ course: Course, chunks: inout ParkChunks, glow: inout ParkMesh) {
        let up = worldUp(course)
        let slope = Float(course.slopeAngle)
        var z = course.startZ - 30
        var side = -1.0
        while z > course.finishZ + 20 {
            let x = side * (course.halfWidth + 2.5)
            let base = SIMD3<Float>(Float(x), Float(course.bankHeight(x: x)) - 0.2, Float(z))
            let topP = base + up * 10
            chunks.add(atZ: z) { m in
                m.beam(from: base, to: topP, thickness: 0.25, color: ParkLook.postDark, up: SIMD3<Float>(0, 0, 1))
                let f = PropFrame.upright(topP, slope: slope)
                m.box(f, center: SIMD3<Float>(Float(-side) * 0.6, 0.1, 0), size: SIMD3<Float>(1.6, 0.2, 0.2),
                      color: ParkLook.postDark)
            }
            // Lamp heads aimed at the run.
            let f = PropFrame.upright(topP, slope: slope, yaw: 0)
            for dz: Float in [-0.45, 0.45] {
                glow.box(f, center: SIMD3<Float>(Float(-side) * 1.1, 0.35, dz), size: SIMD3<Float>(0.5, 0.45, 0.4),
                         color: ParkLook.c(1.0, 0.95, 0.75), bottom: true)
            }
            side = -side
            z -= 140
        }
    }

    // MARK: Start

    /// Simple gabled hut: walls, snowy roof, door, glowing window, chimney.
    static func addHut(_ m: inout ParkMesh, glow: inout ParkMesh, frame f: PropFrame, size: SIMD3<Float>,
                       wall: SIMD3<Float>) {
        let (w, h, d) = (size.x, size.y, size.z)
        m.box(f, center: SIMD3<Float>(0, h / 2, 0), size: size, color: wall)
        // Gable roof: ridge along z, overhanging.
        let o: Float = 0.5
        let rise = w * 0.42
        let l0 = f.point(SIMD3<Float>(-w / 2 - o, h, d / 2 + o)), l1 = f.point(SIMD3<Float>(-w / 2 - o, h, -d / 2 - o))
        let r0 = f.point(SIMD3<Float>(w / 2 + o, h, d / 2 + o)), r1 = f.point(SIMD3<Float>(w / 2 + o, h, -d / 2 - o))
        let t0 = f.point(SIMD3<Float>(0, h + rise, d / 2 + o)), t1 = f.point(SIMD3<Float>(0, h + rise, -d / 2 - o))
        m.faceQuad(l0, l1, t1, t0, outward: f.vector(SIMD3<Float>(-1, 1, 0)), color: ParkLook.roofSnow)
        m.faceQuad(r0, r1, t1, t0, outward: f.vector(SIMD3<Float>(1, 1, 0)), color: ParkLook.roofSnow * 0.93)
        // Gable ends.
        for sz: Float in [-1, 1] {
            let a = f.point(SIMD3<Float>(-w / 2, h, sz * d / 2)), b = f.point(SIMD3<Float>(w / 2, h, sz * d / 2))
            let c = f.point(SIMD3<Float>(0, h + rise * (w / 2) / (w / 2 + o), sz * d / 2))
            m.faceTri(a, b, c, outward: f.vector(SIMD3<Float>(0, 0, sz)), color: wall * 0.9)
        }
        // Door on the +x side, window glow beside it.
        m.box(f, center: SIMD3<Float>(w / 2 + 0.02, 0.95, -d * 0.2), size: SIMD3<Float>(0.06, 1.9, 0.9),
              color: ParkLook.woodDark)
        glow.box(f, center: SIMD3<Float>(w / 2 + 0.03, h * 0.55, d * 0.22), size: SIMD3<Float>(0.05, 0.7, 0.9),
                 color: ParkLook.glowWarm)
        // Chimney.
        m.box(f, center: SIMD3<Float>(-w * 0.2, h + rise * 0.8, -d * 0.25), size: SIMD3<Float>(0.5, 1.4, 0.5),
              color: ParkLook.c(0.45, 0.42, 0.48), top: ParkLook.roofSnow)
    }

    static func addFence(_ m: inout ParkMesh, from a: (x: Double, z: Double), to b: (x: Double, z: Double),
                         course: Course, height: Float = 1.1, color: SIMD3<Float> = ParkLook.fenceOrange,
                         ground: (Double, Double) -> Double) {
        let up = worldUp(course)
        let len = hypot(b.x - a.x, b.z - a.z)
        let n = max(1, Int((len / 2.5).rounded(.up)))
        var prev: SIMD3<Float>?
        for i in 0...n {
            let t = Double(i) / Double(n)
            let x = lerp(a.x, b.x, t), z = lerp(a.z, b.z, t)
            let p = SIMD3<Float>(Float(x), Float(ground(x, z)) - 0.1, Float(z))
            m.beam(from: p, to: p + up * (height + 0.15), thickness: 0.08, color: ParkLook.postDark,
                   up: SIMD3<Float>(0, 0, 1))
            if let q = prev {
                let lo: Float = 0.2
                let side = simd_cross(p - q, up)
                m.faceQuad(q + up * lo, p + up * lo, p + up * height, q + up * height, outward: side, color: color)
            }
            prev = p
        }
    }

    static func addStart(_ course: Course, chunks: inout ParkChunks, glow: inout ParkMesh, signs: inout [SCNNode]) {
        let slope = Float(course.slopeAngle)
        let z0 = course.startZ
        let flat: (Double, Double) -> Double = { _, _ in 0 }
        chunks.add(atZ: z0) { m in
            // Start hut (left) and park HQ (right), both facing the start.
            addHut(&m, glow: &glow, frame: .upright(SIMD3<Float>(-12, 0, Float(z0 + 14)), slope: slope),
                   size: SIMD3<Float>(4.5, 3.0, 5.5), wall: ParkLook.wood)
            addHut(&m, glow: &glow, frame: .upright(SIMD3<Float>(13, 0, Float(z0 + 16)), slope: slope, yaw: .pi),
                   size: SIMD3<Float>(5.5, 3.4, 7.0), wall: ParkLook.c(0.62, 0.16, 0.18))
            // Start chute fences.
            for sx in [-6.5, 6.5] {
                addFence(&m, from: (sx, z0 + 24), to: (sx, z0 - 3), course: course, ground: flat)
            }
            // Start gate posts.
            let up = worldUp(course)
            for sx: Float in [-9, 9] {
                let p = SIMD3<Float>(sx, -0.1, Float(z0 - 8))
                m.beam(from: p, to: p + up * 6.6, thickness: 0.45, color: ParkLook.postDark, up: SIMD3<Float>(0, 0, 1))
            }
        }
        signs.append(sign(course.name.uppercased(), course: course, at: SIMD3<Float>(0, 0, Float(z0 - 8)),
                          width: 18.6, height: 1.9, centerY: 5.6, bg: RGB(28, 34, 96), fg: RGB(255, 226, 120)))
    }

    // MARK: Line arches

    /// An arch over every line where it starts a new stretch (start, after each crossover).
    static func addLineArches(_ course: Course, chunks: inout ParkChunks, signs: inout [SCNNode]) {
        let up = worldUp(course)
        for line in ParkLine.allCases {
            let feats = course.features(on: line)
            let g = course.guide(line)
            var prevX: Double?
            for f in feats {
                let z = f.zStart + 12
                let x = g?.x(atZ: z) ?? f.x
                defer { prevX = g?.x(atZ: f.zStart) ?? f.x }
                if let px = prevX, abs(px - (g?.x(atZ: f.zStart) ?? f.x)) < 5 { continue }
                let half: Float = 6.5
                chunks.add(atZ: z) { m in
                    for sx in [-half, half] {
                        let bx = Double(Float(x) + sx)
                        let p = SIMD3<Float>(Float(bx), Float(course.terrainHeight(x: bx, z: z)) - 0.1, Float(z))
                        m.beam(from: p, to: p + up * 6.5, thickness: 0.3, color: ParkLook.postDark,
                               up: SIMD3<Float>(0, 0, 1))
                    }
                }
                let text = line.title
                signs.append(sign(text, course: course, at: SIMD3<Float>(Float(x), 0, Float(z)), width: 13.6,
                                  height: 1.8, centerY: 5.6, bg: ParkLook.lineRGB(line), fg: RGB(255, 255, 255)))
            }
        }
    }

    // MARK: Chairlift

    static func addLift(_ course: Course, layout: Layout, chunks: inout ParkChunks) {
        let slope = Float(course.slopeAngle)
        let up = worldUp(course)
        let x = Float(layout.liftX), y = Float(layout.terraceY)
        let zTop = course.startZ + 22, zBot = ParkTerrain.zBottom(course) + 28
        let towerH: Float = 11
        var towers: [Double] = []
        let n = max(1, Int(((zTop - zBot) / 115).rounded()))
        for i in 0...n { towers.append(zTop - (zTop - zBot) * Double(i) / Double(n)) }

        func cablePoint(_ z: Double, _ side: Float) -> SIMD3<Float> {
            PropFrame.upright(SIMD3<Float>(x, y, Float(z)), slope: slope).point(SIMD3<Float>(side * 1.9, towerH - 0.5, 0))
        }
        for (i, tz) in towers.enumerated() {
            let f = PropFrame.upright(SIMD3<Float>(x, y, Float(tz)), slope: slope)
            chunks.add(atZ: tz) { m in
                if i == 0 || i == towers.count - 1 {
                    // Terminal: station house plus the bull wheel.
                    let off: Float = i == 0 ? 6 : -6
                    let sf = PropFrame.upright(SIMD3<Float>(x, y, Float(tz) + off), slope: slope)
                    m.box(sf, center: SIMD3<Float>(0, 2.4, 0), size: SIMD3<Float>(7, 4.8, 9),
                          color: ParkLook.c(0.55, 0.18, 0.2), top: ParkLook.roofSnow)
                    m.cylinder(f, base: SIMD3<Float>(0, towerH - 0.8, 0), radius: 2.1, height: 0.3, segments: 10,
                               color: ParkLook.steelDark)
                }
                m.box(f, center: SIMD3<Float>(0, towerH / 2, 0), size: SIMD3<Float>(0.7, towerH, 0.7),
                      color: ParkLook.c(0.36, 0.42, 0.58))
                m.box(f, center: SIMD3<Float>(0, towerH - 0.2, 0), size: SIMD3<Float>(4.6, 0.35, 0.35),
                      color: ParkLook.c(0.36, 0.42, 0.58), top: ParkLook.roofSnow)
                for s: Float in [-1.9, 1.9] {
                    m.box(f, center: SIMD3<Float>(s, towerH - 0.55, 0), size: SIMD3<Float>(0.25, 0.5, 0.9),
                          color: ParkLook.steelDark)
                }
            }
        }
        // Cables and chairs, segment by segment.
        var chairIndex = 0
        for i in 0..<(towers.count - 1) {
            let za = towers[i], zb = towers[i + 1]
            for side: Float in [-1, 1] {
                let a = cablePoint(za, side), b = cablePoint(zb, side)
                chunks.add(atZ: (za + zb) / 2) { m in
                    m.beam(from: a, to: b, thickness: 0.07, color: ParkLook.c(0.12, 0.12, 0.18))
                }
                var d = side > 0 ? 6.0 : 17.0
                let segLen = za - zb
                while d < segLen - 3 {
                    let t = Float(d / segLen)
                    let p = a + (b - a) * t
                    let cz = za - d
                    let color = chairIndex % 2 == 0 ? ParkLook.c(0.85, 0.2, 0.22) : ParkLook.c(0.2, 0.35, 0.85)
                    chairIndex += 1
                    chunks.add(atZ: cz) { m in
                        m.beam(from: p, to: p - up * 2.0, thickness: 0.06, color: ParkLook.steelDark,
                               up: SIMD3<Float>(0, 0, 1))
                        let cf = PropFrame.upright(p - up * 2.1, slope: slope)
                        m.box(cf, center: .zero, size: SIMD3<Float>(1.4, 0.12, 0.6), color: color)
                        m.box(cf, center: SIMD3<Float>(0, 0.35, 0.3), size: SIMD3<Float>(1.4, 0.6, 0.08), color: color)
                    }
                    d += 22
                }
            }
        }
    }

    // MARK: DJ stage

    static func addDJ(_ course: Course, layout: Layout, chunks: inout ParkChunks, glow: inout ParkMesh,
                      signs: inout [SCNNode]) {
        let slope = Float(course.slopeAngle)
        // Local +x faces the run (the stage is on the left bank).
        let f = PropFrame.upright(SIMD3<Float>(Float(layout.djX), Float(layout.djY), Float(layout.djZ)), slope: slope)
        chunks.add(atZ: layout.djZ) { m in
            m.box(f, center: SIMD3<Float>(0, 0.3, 0), size: SIMD3<Float>(8, 0.6, 11), color: ParkLook.woodDark,
                  top: ParkLook.wood)
            // Tent: posts + a striped pyramid roof.
            for px: Float in [-3.4, 3.4] {
                for pz: Float in [-4.6, 4.6] {
                    m.box(f, center: SIMD3<Float>(px, 2.2, pz), size: SIMD3<Float>(0.18, 3.2, 0.18),
                          color: ParkLook.steelDark)
                }
            }
            let apex = f.point(SIMD3<Float>(0, 6.4, 0))
            let corners: [SIMD3<Float>] = [SIMD3(-4, 3.8, -5.4), SIMD3(4, 3.8, -5.4), SIMD3(4, 3.8, 5.4),
                                           SIMD3(-4, 3.8, 5.4)]
            for i in 0..<4 {
                let a = corners[i], b = corners[(i + 1) % 4]
                // Two stripes per side.
                let mid = (a + b) / 2
                let outward = f.vector(simd_normalize(SIMD3<Float>(mid.x, 1.2, mid.z)))
                m.faceTri(apex, f.point(a), f.point(mid), outward: outward, color: ParkLook.c(0.92, 0.16, 0.24))
                m.faceTri(apex, f.point(mid), f.point(b), outward: outward, color: ParkLook.c(0.97, 0.97, 1.0))
            }
            // DJ desk and speaker stacks.
            m.box(f, center: SIMD3<Float>(1.6, 1.1, 0), size: SIMD3<Float>(1.2, 1.0, 3.2), color: ParkLook.c(0.1, 0.1, 0.14))
            for sz: Float in [-3.8, 3.8] {
                m.box(f, center: SIMD3<Float>(2.6, 1.8, sz), size: SIMD3<Float>(1.1, 2.4, 1.1), color: ParkLook.c(0.08, 0.08, 0.1))
                for cy: Float in [1.2, 2.3] {
                    m.box(f, center: SIMD3<Float>(3.16, cy, sz), size: SIMD3<Float>(0.04, 0.6, 0.6),
                          color: ParkLook.c(0.35, 0.35, 0.42))
                }
            }
            // The DJ.
            m.box(f, center: SIMD3<Float>(0.6, 1.4, 0), size: SIMD3<Float>(0.45, 1.0, 0.6), color: ParkLook.c(0.2, 0.75, 0.6))
            m.box(f, center: SIMD3<Float>(0.6, 2.15, 0), size: SIMD3<Float>(0.32, 0.34, 0.32), color: ParkLook.c(0.95, 0.78, 0.62))
            m.box(f, center: SIMD3<Float>(0.6, 2.36, 0), size: SIMD3<Float>(0.36, 0.12, 0.36), color: ParkLook.c(0.95, 0.85, 0.2))
            // Light truss over the front of the stage.
            for pz: Float in [-5.4, 5.4] {
                m.box(f, center: SIMD3<Float>(3.8, 3.4, pz), size: SIMD3<Float>(0.3, 6.8, 0.3), color: ParkLook.steelDark)
            }
            m.box(f, center: SIMD3<Float>(3.8, 6.9, 0), size: SIMD3<Float>(0.4, 0.4, 11.2), color: ParkLook.steelDark)
        }
        // Coloured lamps on the truss + a glowing desk front.
        let lamps: [SIMD3<Float>] = [ParkLook.c(1, 0.3, 0.8), ParkLook.c(0.3, 0.9, 1), ParkLook.c(1, 0.9, 0.3),
                                     ParkLook.c(0.4, 1, 0.5)]
        for i in 0..<8 {
            let z = -4.4 + Float(i) * 1.25
            glow.box(f, center: SIMD3<Float>(3.95, 6.55, z), size: SIMD3<Float>(0.35, 0.35, 0.35), color: lamps[i % 4],
                     bottom: true)
        }
        glow.box(f, center: SIMD3<Float>(2.22, 1.1, 0), size: SIMD3<Float>(0.04, 0.5, 3.0), color: ParkLook.c(0.3, 0.9, 1))
        // Sign on the truss, facing the run.
        let s = sign("LIVE DJ", course: course, at: f.origin, width: 8, height: 1.3, centerY: 7.9,
                     bg: RGB(40, 20, 80), fg: RGB(120, 255, 220))
        s.childNodes.first?.simdPosition = SIMD3<Float>(3.8, 7.9, 0)
        s.childNodes.first?.simdEulerAngles = SIMD3<Float>(0, .pi / 2, 0)
        signs.append(s)
    }

    // MARK: Finish

    static func addFinish(_ course: Course, chunks: inout ParkChunks, glow: inout ParkMesh, signs: inout [SCNNode],
                          ground: @escaping (Double, Double) -> Double) {
        let hw = course.halfWidth
        let slope = Float(course.slopeAngle)
        let up = worldUp(course)
        let fz = course.finishZ
        let postX = Float(hw + 1.2)
        chunks.add(atZ: fz) { m in
            for sx in [-postX, postX] {
                let p = SIMD3<Float>(sx, Float(course.bankHeight(x: Double(sx))) - 0.1, Float(fz))
                m.beam(from: p, to: p + up * 7.2, thickness: 0.6, color: ParkLook.postDark, up: SIMD3<Float>(0, 0, 1))
            }
        }
        signs.append(sign("FINISH", course: course, at: SIMD3<Float>(0, 0, Float(fz)), width: CGFloat(postX * 2 + 0.6),
                          height: 1.6, centerY: 6.4, bg: RGB(214, 36, 50), fg: RGB(255, 255, 255)))

        // Corral: fences down both edges and across the bottom.
        let fenceX = hw + 0.4
        let back = fz - 80
        var z = fz + 30
        while z > back {
            let z1 = max(back, z - 15)
            for sx in [-fenceX, fenceX] {
                chunks.add(atZ: (z + z1) / 2) { m in
                    addFence(&m, from: (sx, z), to: (sx, z1), course: course, ground: ground)
                }
            }
            z = z1
        }
        var x = -fenceX
        while x < fenceX {
            let x1 = min(fenceX, x + 15)
            chunks.add(atZ: back) { m in
                addFence(&m, from: (x, back), to: (x1, back), course: course, ground: ground)
            }
            x = x1
        }

        // Spectators along the fences near the line.
        var rng = SeededRandom(seed: 0xF1_4157)
        let jackets: [SIMD3<Float>] = [ParkLook.c(0.9, 0.2, 0.25), ParkLook.c(0.2, 0.45, 0.95), ParkLook.c(0.95, 0.75, 0.15),
                                       ParkLook.c(0.25, 0.8, 0.5), ParkLook.c(0.7, 0.3, 0.9), ParkLook.c(0.95, 0.5, 0.15)]
        for i in 0..<56 {
            let side = i % 2 == 0 ? -1.0 : 1.0
            let px = side * rng.range(hw + 1.4, hw + 5)
            let pz = fz + rng.range(-25, 22)
            let base = SIMD3<Float>(Float(px), Float(ground(px, pz)), Float(pz))
            let f = PropFrame.upright(base, slope: slope, yaw: Float(side > 0 ? Double.pi / 2 : -Double.pi / 2)
                                        + Float(rng.range(-0.5, 0.5)))
            let jacket = jackets[Int(rng.unit() * Double(jackets.count)) % jackets.count]
            let hat = jackets[Int(rng.unit() * Double(jackets.count)) % jackets.count]
            let s = Float(rng.range(0.9, 1.08))
            chunks.add(atZ: pz) { m in
                m.box(f, center: SIMD3<Float>(0, 0.4 * s, 0), size: SIMD3<Float>(0.4, 0.8, 0.3) * s,
                      color: ParkLook.c(0.15, 0.15, 0.25))
                m.box(f, center: SIMD3<Float>(0, 1.15 * s, 0), size: SIMD3<Float>(0.52, 0.7, 0.36) * s, color: jacket)
                m.box(f, center: SIMD3<Float>(0, 1.68 * s, 0), size: SIMD3<Float>(0.3, 0.32, 0.3) * s,
                      color: ParkLook.c(0.95, 0.78, 0.62))
                m.box(f, center: SIMD3<Float>(0, 1.88 * s, 0), size: SIMD3<Float>(0.34, 0.14, 0.34) * s, color: hat)
            }
        }

        // The lodge at the bottom.
        let lz = fz - 96
        let lf = PropFrame.upright(SIMD3<Float>(0, 0, Float(lz)), slope: slope, yaw: -.pi / 2)
        chunks.add(atZ: lz) { m in
            addHut(&m, glow: &glow, frame: lf, size: SIMD3<Float>(10, 6, 24), wall: ParkLook.wood)
        }
        for i in 0..<6 {
            glow.box(lf, center: SIMD3<Float>(5.03, 3.6, -9 + Float(i) * 3.6), size: SIMD3<Float>(0.05, 1.2, 1.6),
                     color: ParkLook.glowWarm)
        }
        signs.append(sign("AURORA LODGE", course: course, at: SIMD3<Float>(0, 0, Float(lz + 5.4)), width: 11, height: 1.4,
                          centerY: 7.4, bg: RGB(60, 36, 28), fg: RGB(255, 214, 140)))
    }

    // MARK: Signs

    /// A banner board standing upright at `at` (slope frame, on the snow), its
    /// centre `centerY` metres up, text on both faces.
    static func sign(_ text: String, course: Course, at: SIMD3<Float>, width: CGFloat, height: CGFloat, centerY: Float,
                     bg: RGB, fg: RGB) -> SCNNode {
        let holder = SCNNode()
        holder.name = "sign"
        holder.simdPosition = at
        holder.simdEulerAngles = SIMD3<Float>(Float(course.slopeAngle), 0, 0)

        let board = SCNBox(width: width, height: height, length: 0.25, chamferRadius: 0)
        let face = SCNMaterial()
        face.diffuse.contents = bannerImage(text, bg: bg, fg: fg, aspect: Double(width / height))
        face.diffuse.magnificationFilter = .nearest
        face.diffuse.minificationFilter = .linear
        face.diffuse.mipFilter = .linear
        face.lightingModel = .constant
        let trim = SCNMaterial()
        trim.diffuse.contents = UIColor(red: 0.12, green: 0.13, blue: 0.22, alpha: 1)
        trim.lightingModel = .lambert
        // SCNBox material order: front, right, back, left, top, bottom.
        board.materials = [face, trim, face, trim, trim, trim]
        let node = SCNNode(geometry: board)
        node.simdPosition = SIMD3<Float>(0, centerY, 0)
        node.castsShadow = false
        holder.addChildNode(node)
        return holder
    }

    /// Chunky pixel banner: `text` repeated across, outlined, with a trim stripe.
    static func bannerImage(_ text: String, bg: RGB, fg: RGB, aspect: Double) -> UIImage {
        let h = 13
        let textW = PixelFont.lineWidth(Substring(text))
        let w = max(textW + 8, Int((Double(h) * aspect).rounded()))
        let c = PixelCanvas(width: w, height: h, fill: bg)
        let dark = bg.mix(RGB(0, 0, 0), 0.55)
        let light = bg.mix(RGB(255, 255, 255), 0.35)
        c.fillRect(0, 0, w, 1, dark)
        c.fillRect(0, h - 1, w, 1, dark)
        for x in 0..<w where (x / 3) % 2 == 0 {
            c.set(x, 1, light)
            c.set(x, h - 2, light)
        }
        let gap = 12
        let unit = textW + gap
        let copies = max(1, (w - 4 + gap) / unit)
        let total = copies * unit - gap
        var x0 = (w - total) / 2
        for i in 0..<copies {
            drawText(c, text, x: x0, y: 3, color: fg, outline: dark)
            if i < copies - 1 {
                // Little diamond between copies.
                let cx = x0 + textW + gap / 2
                for (dx, dy) in [(0, -1), (-1, 0), (0, 0), (1, 0), (0, 1)] {
                    c.set(cx + dx, 6 + dy, fg)
                }
            }
            x0 += unit
        }
        return c.uiImage()
    }

    static func drawText(_ c: PixelCanvas, _ text: String, x: Int, y: Int, color: RGB, outline: RGB) {
        var lit: [(Int, Int)] = []
        var cx = x
        for ch in text {
            for (px, py) in PixelFont.pixels(for: ch) {
                lit.append((cx + px, y + py))
            }
            cx += PixelFont.glyphWidth + PixelFont.spacing
        }
        for (px, py) in lit {
            for dy in -1...1 {
                for dx in -1...1 {
                    c.set(px + dx, py + dy, outline)
                }
            }
        }
        for (px, py) in lit {
            c.set(px, py, color)
        }
    }
}
