import SceneKit
import simd
import UIKit

// MARK: - Templates

/// One mesh per prop type (and variant), built once in a local frame (y up,
/// origin at the base, front = local -z) and merged into chunk meshes with a
/// transform per placement: thousands of props cost a few draw calls.
final class PropTemplates {
    struct T {
        var hi = ParkMesh()
        /// Far version (nil-equivalent when empty: dropped beyond the LOD distance).
        var lo = ParkMesh()
        var glow = ParkMesh()
    }

    let pines: [T]
    let dead: T
    let rocks: [T]
    let snowman: T
    let cone: T
    let lantern: T
    let speaker: T
    let crowds: [T]
    let totem: T
    let tent: T
    let flag: T
    let lightTower: T
    let huts: [T]
    let inflatable: T
    let marker: T

    init() {
        pines = [PropTemplates.pine(style: 0), PropTemplates.pine(style: 1), PropTemplates.pine(style: 2)]
        dead = PropTemplates.deadTree()
        rocks = [PropTemplates.rock(seed: 1), PropTemplates.rock(seed: 2), PropTemplates.rock(seed: 3)]
        snowman = PropTemplates.makeSnowman()
        cone = PropTemplates.makeCone()
        lantern = PropTemplates.makeLantern()
        speaker = PropTemplates.makeSpeaker()
        crowds = (0..<4).map { PropTemplates.crowd(seed: UInt64($0 + 1)) }
        totem = PropTemplates.makeTotem()
        tent = PropTemplates.makeTent()
        flag = PropTemplates.makeFlag()
        lightTower = PropTemplates.makeLightTower()
        huts = PropTemplates.hutSizes.enumerated().map { i, sz in
            PropTemplates.hut(size: sz, wall: [ParkLook.wood, ParkLook.c(0.62, 0.16, 0.18), ParkLook.c(0.22, 0.36, 0.58)][i])
        }
        inflatable = PropTemplates.makeInflatableArch()
        marker = PropTemplates.makeMarker()
    }

    private static let I = PropFrame.identity
    static let hutSizes: [SIMD3<Float>] = [SIMD3(4.5, 3.0, 5.5), SIMD3(5.5, 3.4, 7.0), SIMD3(4.0, 2.8, 4.0)]

    // Trees

    static func pine(style: Int) -> T {
        var t = T()
        let snow = ParkLook.c(0.9, 0.93, 1.0)
        let tiers: [(Float, Float, Float)]
        let segs: Int
        let cap: Float
        switch style {
        case 1:
            tiers = [(1.2, 1.8, 0.8), (1.0, 1.6, 1.9), (0.8, 1.4, 2.95), (0.55, 1.3, 3.9)]
            segs = 5
            cap = 0.35
        case 2:
            tiers = [(1.7, 1.9, 0.7), (1.3, 1.7, 1.85), (0.9, 1.5, 2.9)]
            segs = 6
            cap = 0.62
        default:
            tiers = [(1.5, 2.0, 1.0), (1.15, 1.7, 2.15), (0.8, 1.4, 3.2)]
            segs = 6
            cap = 0.45
        }
        t.hi.box(I, center: SIMD3<Float>(0, 0.5, 0), size: SIMD3<Float>(0.35, 1.0, 0.35), color: ParkLook.trunk)
        for (i, tier) in tiers.enumerated() {
            let (r, h, y) = tier
            let col = style == 1 ? (i % 2 == 0 ? ParkLook.pineDark : ParkLook.pine)
                : (i % 2 == 0 ? ParkLook.pineDark : ParkLook.pineLight)
            t.hi.cone(I, base: SIMD3<Float>(0, y, 0), radius: r, height: h, segments: segs, color: col, phase: Float(i) * 0.5)
            t.hi.cone(I, base: SIMD3<Float>(0, y + h * (1 - cap) + 0.02, 0), radius: r * cap * 1.08, height: h * cap,
                      segments: segs, color: snow, phase: Float(i) * 0.5)
        }
        let top = tiers.last.map { $0.2 + $0.1 } ?? 4.6
        t.lo.cone(I, base: SIMD3<Float>(0, 0.5, 0), radius: tiers[0].0, height: top - 0.5, segments: 4, color: ParkLook.pineDark)
        t.lo.cone(I, base: SIMD3<Float>(0, 0.5 + (top - 0.5) * 0.62, 0), radius: tiers[0].0 * 0.4, height: (top - 0.5) * 0.38,
                  segments: 4, color: snow)
        return t
    }

    static func deadTree() -> T {
        var t = T()
        let bark = ParkLook.c(0.30, 0.27, 0.27)
        t.hi.cylinder(I, base: .zero, radius: 0.24, height: 4.6, segments: 5, color: bark, top: bark, topRadius: 0.07)
        let branches: [(Float, Float, Float, Float)] = [(1.9, 0.4, 1.3, 0.6), (2.6, 2.6, 1.1, 0.7), (3.2, 4.4, 0.9, 0.5),
                                                        (3.7, 1.2, 0.8, 0.8), (2.2, 5.3, 1.0, 0.5)]
        for (y, a, len, rise) in branches {
            let dir = SIMD3<Float>(cos(a), rise, sin(a))
            let p0 = SIMD3<Float>(0, y, 0)
            let p1: SIMD3<Float> = p0 + simd_normalize(dir) * len
            t.hi.beam(from: p0, to: p1, thickness: 0.09, color: bark)
            t.hi.box(.onSlope(p1 - SIMD3<Float>(0, 0.02, 0)), center: SIMD3<Float>(0, 0.06, 0),
                     size: SIMD3<Float>(0.22, 0.06, 0.16), color: ParkLook.roofSnow)
        }
        t.lo.beam(from: .zero, to: SIMD3<Float>(0, 4.4, 0), thickness: 0.3, color: bark)
        return t
    }

    /// Lumpy low-poly rock with snow on its upward faces.
    static func rock(seed: UInt64) -> T {
        var t = T()
        func build(_ m: inout ParkMesh, segs: Int, rings: Int) {
            var v: [[SIMD3<Float>]] = []
            for ring in 0...rings {
                let lat = -0.35 + 1.35 * Float(ring) / Float(rings)
                var row: [SIMD3<Float>] = []
                for s in 0..<segs {
                    let lon = Float(s) / Float(segs) * 2 * .pi + Float(seed) * 0.7
                    let j = Float(ParkLook.hash(Double(ring), Double(s), seed)) * 0.22
                    let rr: Float = 1 + j
                    let cl = cos(lat * .pi / 2), sl = sin(lat * .pi / 2)
                    row.append(SIMD3<Float>(cos(lon) * cl * rr * 1.1, sl * rr * 0.72 + 0.12, sin(lon) * cl * rr * 0.9))
                }
                v.append(row)
            }
            let apex = SIMD3<Float>(0, 0.86, 0)
            for ring in 0..<rings {
                for s in 0..<segs {
                    let a = v[ring][s], b = v[ring][(s + 1) % segs], c = v[ring + 1][(s + 1) % segs], d = v[ring + 1][s]
                    let mid: SIMD3<Float> = (a + b + c + d) / 4
                    let n = simd_normalize(simd_cross(b - a, d - a))
                    let up = abs(n.y) > 0.62 && mid.y > 0.3
                    let hv = ParkLook.hash(Double(ring), Double(s), seed + 9)
                    let col = up ? ParkLook.roofSnow : (hv > 0.3 ? ParkLook.rockBrown : (hv < -0.3 ? ParkLook.rockDark : ParkLook.rock))
                    m.faceQuad(a, b, c, d, outward: mid - SIMD3<Float>(0, 0.2, 0), color: col)
                }
            }
            for s in 0..<segs {
                m.faceTri(apex, v[rings][s], v[rings][(s + 1) % segs], outward: SIMD3<Float>(0, 1, 0), color: ParkLook.roofSnow)
            }
        }
        build(&t.hi, segs: 7, rings: 3)
        build(&t.lo, segs: 4, rings: 1)
        return t
    }

    // Small props

    static func makeSnowman() -> T {
        var t = T()
        let white = ParkLook.c(0.96, 0.97, 1.0)
        for (y, r) in [(Float(0.55), Float(0.6)), (1.35, 0.44), (1.95, 0.32)] {
            t.hi.sphere(I, center: SIMD3<Float>(0, y, 0), radius: SIMD3<Float>(r, r, r), rings: 4, segments: 7) { ring, _, _ in
                ring % 2 == 0 ? white : white * 0.94
            }
        }
        let nose = PropFrame(origin: SIMD3<Float>(0, 1.95, -0.3), rotation: simd_quatf(from: SIMD3<Float>(0, 1, 0), to: SIMD3<Float>(0, 0, -1)))
        t.hi.cone(nose, base: .zero, radius: 0.07, height: 0.35, segments: 4, color: ParkLook.lipOrange)
        for ex: Float in [-0.11, 0.11] {
            t.hi.box(I, center: SIMD3<Float>(ex, 2.04, -0.28), size: SIMD3<Float>(0.07, 0.07, 0.04), color: ParkLook.c(0.05, 0.05, 0.08))
        }
        for by: Float in [1.2, 1.4, 1.6] {
            t.hi.box(I, center: SIMD3<Float>(0, by, -0.43), size: SIMD3<Float>(0.08, 0.08, 0.04), color: ParkLook.c(0.05, 0.05, 0.08))
        }
        t.hi.cylinder(I, base: SIMD3<Float>(0, 2.18, 0), radius: 0.34, height: 0.05, segments: 7, color: ParkLook.c(0.1, 0.1, 0.14))
        t.hi.cylinder(I, base: SIMD3<Float>(0, 2.2, 0), radius: 0.22, height: 0.38, segments: 7, color: ParkLook.c(0.1, 0.1, 0.14))
        t.hi.box(I, center: SIMD3<Float>(0, 1.68, 0), size: SIMD3<Float>(0.66, 0.12, 0.66), color: ParkLook.markerA)
        for sx: Float in [-1, 1] {
            t.hi.beam(from: SIMD3<Float>(sx * 0.38, 1.4, 0), to: SIMD3<Float>(sx * 1.0, 1.85, 0), thickness: 0.06, color: ParkLook.woodDark)
        }
        t.lo.box(I, center: SIMD3<Float>(0, 1.0, 0), size: SIMD3<Float>(0.9, 2.0, 0.9), color: white)
        return t
    }

    static func makeCone() -> T {
        var t = T()
        t.hi.box(I, center: SIMD3<Float>(0, 0.025, 0), size: SIMD3<Float>(0.5, 0.05, 0.5), color: ParkLook.c(0.15, 0.15, 0.2))
        t.hi.cone(I, base: SIMD3<Float>(0, 0.05, 0), radius: 0.22, height: 0.7, segments: 7, color: ParkLook.fenceOrange)
        t.hi.cone(I, base: SIMD3<Float>(0, 0.32, 0), radius: 0.145, height: 0.13, segments: 7, color: ParkLook.rampSnow, tip: 0.12)
        return t
    }

    static func makeLantern() -> T {
        var t = T()
        t.hi.box(I, center: SIMD3<Float>(0, 0.75, 0), size: SIMD3<Float>(0.14, 1.5, 0.14), color: ParkLook.woodDark)
        t.hi.cone(I, base: SIMD3<Float>(0, 1.86, 0), radius: 0.34, height: 0.26, segments: 4, color: ParkLook.woodDark,
                  phase: .pi / 4)
        t.hi.box(I, center: SIMD3<Float>(0, 1.88, 0), size: SIMD3<Float>(0.5, 0.05, 0.5), color: ParkLook.roofSnow)
        t.glow.box(I, center: SIMD3<Float>(0, 1.66, 0), size: SIMD3<Float>(0.32, 0.36, 0.32), color: ParkLook.glowWarm, bottom: true)
        return t
    }

    static func makeSpeaker() -> T {
        var t = T()
        let black = ParkLook.c(0.08, 0.08, 0.1)
        let grill = ParkLook.c(0.32, 0.32, 0.4)
        for (y, h) in [(Float(0.6), Float(1.2)), (1.75, 1.1)] {
            t.hi.box(I, center: SIMD3<Float>(0, y, 0), size: SIMD3<Float>(1.0, h, 0.8), color: black, top: black * 1.4)
            for (cy, r) in [(y - h * 0.18, Float(0.3)), (y + h * 0.26, 0.16)] {
                t.hi.box(I, center: SIMD3<Float>(0, cy, -0.41), size: SIMD3<Float>(r * 2, r * 2, 0.03), color: grill)
            }
        }
        t.lo.box(I, center: SIMD3<Float>(0, 1.15, 0), size: SIMD3<Float>(1.0, 2.3, 0.8), color: black)
        return t
    }

    static func person(_ m: inout ParkMesh, at p: SIMD3<Float>, yaw: Float, jacket: SIMD3<Float>, hat: SIMD3<Float>,
                       scale s: Float, cheer: Bool) {
        let f = PropFrame.onSlope(p, yaw: yaw)
        m.box(f, center: SIMD3<Float>(0, 0.4 * s, 0), size: SIMD3<Float>(0.4, 0.8, 0.3) * s, color: ParkLook.c(0.15, 0.15, 0.25))
        m.box(f, center: SIMD3<Float>(0, 1.15 * s, 0), size: SIMD3<Float>(0.52, 0.7, 0.36) * s, color: jacket)
        m.box(f, center: SIMD3<Float>(0, 1.68 * s, 0), size: SIMD3<Float>(0.3, 0.32, 0.3) * s, color: ParkLook.skin)
        m.box(f, center: SIMD3<Float>(0, 1.88 * s, 0), size: SIMD3<Float>(0.34, 0.14, 0.34) * s, color: hat)
        if cheer {
            for sx: Float in [-1, 1] {
                m.beam(from: f.point(SIMD3<Float>(sx * 0.3, 1.4, 0) * s), to: f.point(SIMD3<Float>(sx * 0.45, 2.05, 0) * s),
                       thickness: 0.12 * s, color: jacket)
            }
        }
    }

    static func crowd(seed: UInt64) -> T {
        var t = T()
        var rng = SeededRandom(seed: 0xC20D + seed)
        let n = 9 + Int(rng.unit() * 6)
        for i in 0..<n {
            let row = i % 3
            let x = Float(rng.range(-2.6, 2.6))
            let z = Float(row) * 0.75 + Float(rng.range(-0.2, 0.2))
            let j = ParkLook.party[Int(rng.unit() * Double(ParkLook.party.count)) % ParkLook.party.count]
            let h = ParkLook.party[Int(rng.unit() * Double(ParkLook.party.count)) % ParkLook.party.count]
            let s = Float(rng.range(0.9, 1.08))
            let p = SIMD3<Float>(x, Float(row) * 0.18, z)
            person(&t.hi, at: p, yaw: Float(rng.range(-0.4, 0.4)), jacket: j, hat: h, scale: s, cheer: rng.unit() < 0.35)
            t.lo.box(.onSlope(p), center: SIMD3<Float>(0, 0.95 * s, 0), size: SIMD3<Float>(0.5, 1.9, 0.35) * s, color: j)
        }
        return t
    }

    static func makeTotem() -> T {
        var t = T()
        let cols: [SIMD3<Float>] = [ParkLook.c(0.85, 0.22, 0.2), ParkLook.c(0.2, 0.55, 0.85), ParkLook.c(0.95, 0.75, 0.2),
                                    ParkLook.c(0.25, 0.7, 0.45)]
        var y: Float = 0
        for (i, c) in cols.enumerated() {
            let h: Float = 1.0 - Float(i) * 0.06
            t.hi.box(I, center: SIMD3<Float>(0, y + h / 2, 0), size: SIMD3<Float>(0.8, h, 0.8), color: c, top: c * 0.8)
            // Face on the front (-z): eyes, pupils and a nose / beak.
            for ex: Float in [-0.2, 0.2] {
                t.hi.box(I, center: SIMD3<Float>(ex, y + h * 0.62, -0.41), size: SIMD3<Float>(0.2, 0.16, 0.03), color: ParkLook.rampSnow)
                t.hi.box(I, center: SIMD3<Float>(ex, y + h * 0.62, -0.43), size: SIMD3<Float>(0.08, 0.08, 0.03), color: ParkLook.c(0.05, 0.05, 0.1))
            }
            t.hi.box(I, center: SIMD3<Float>(0, y + h * 0.32, -0.48), size: SIMD3<Float>(0.16, 0.14, i == 2 ? 0.4 : 0.16),
                     color: c * 0.7)
            y += h
        }
        // Wings at the top.
        t.hi.box(I, center: SIMD3<Float>(0, y - 0.45, 0), size: SIMD3<Float>(2.6, 0.22, 0.3), color: ParkLook.c(0.9, 0.5, 0.15),
                 top: ParkLook.roofSnow)
        t.hi.box(I, center: SIMD3<Float>(0, y + 0.05, 0), size: SIMD3<Float>(0.9, 0.1, 0.9), color: ParkLook.roofSnow)
        t.lo.box(I, center: SIMD3<Float>(0, y / 2, 0), size: SIMD3<Float>(0.8, y, 0.8), color: cols[1])
        return t
    }

    static func makeTent() -> T {
        var t = T()
        for px: Float in [-1.8, 1.8] {
            for pz: Float in [-1.8, 1.8] {
                t.hi.box(I, center: SIMD3<Float>(px, 1.15, pz), size: SIMD3<Float>(0.1, 2.3, 0.1), color: ParkLook.steelDark)
            }
        }
        let apex = SIMD3<Float>(0, 3.4, 0)
        let corners: [SIMD3<Float>] = [SIMD3(-2, 2.3, -2), SIMD3(2, 2.3, -2), SIMD3(2, 2.3, 2), SIMD3(-2, 2.3, 2)]
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            let mid: SIMD3<Float> = (a + b) / 2
            let outward = simd_normalize(SIMD3<Float>(mid.x, 1.2, mid.z))
            t.hi.faceTri(apex, a, mid, outward: outward, color: ParkLook.markerA)
            t.hi.faceTri(apex, mid, b, outward: outward, color: ParkLook.c(0.97, 0.97, 1.0))
            // Valance.
            t.hi.faceQuad(a, b, b - SIMD3<Float>(0, 0.35, 0), a - SIMD3<Float>(0, 0.35, 0),
                          outward: SIMD3<Float>(mid.x, 0, mid.z), color: ParkLook.markerA)
        }
        t.hi.box(I, center: SIMD3<Float>(0, 0.45, -1.2), size: SIMD3<Float>(2.6, 0.9, 0.6), color: ParkLook.c(0.15, 0.16, 0.25),
                 top: ParkLook.markerA)
        t.lo.cone(I, base: SIMD3<Float>(0, 0, 0), radius: 2.6, height: 3.4, segments: 4, color: ParkLook.markerA, phase: .pi / 4)
        return t
    }

    /// Feather flag: a tall curved banner on a bent pole.
    static func makeFlag() -> T {
        var t = T()
        t.hi.box(I, center: SIMD3<Float>(0, 0.02, 0), size: SIMD3<Float>(0.4, 0.04, 0.4), color: ParkLook.postDark)
        var prev: (SIMD3<Float>, SIMD3<Float>)?
        for i in 0...6 {
            let u = Float(i) / 6
            let y: Float = 0.6 + 2.8 * u
            let bend: Float = u * u * 0.5
            let pole = SIMD3<Float>(bend, y, 0)
            let width: Float = 0.62 * (1 - 0.25 * u * u)
            let cloth = SIMD3<Float>(bend + width, y - 0.15 * u, sin(u * 3) * 0.08)
            if let (p0, c0) = prev {
                t.hi.faceQuad(p0, pole, cloth, c0, outward: SIMD3<Float>(0, 0, 1), color: i % 2 == 0 ? ParkLook.markerA : ParkLook.markerA * 0.85)
                t.hi.beam(from: p0, to: pole, thickness: 0.05, color: ParkLook.steelDark)
            }
            prev = (pole, cloth)
        }
        t.hi.beam(from: SIMD3<Float>(0, 0, 0), to: SIMD3<Float>(0, 0.6, 0), thickness: 0.05, color: ParkLook.steelDark)
        t.lo.faceQuad(SIMD3<Float>(0, 0.6, 0), SIMD3<Float>(0.5, 3.4, 0), SIMD3<Float>(0.9, 3.2, 0), SIMD3<Float>(0.62, 0.6, 0),
                      outward: SIMD3<Float>(0, 0, 1), color: ParkLook.markerA)
        return t
    }

    static func makeLightTower() -> T {
        var t = T()
        t.hi.box(I, center: SIMD3<Float>(0, 0.3, 0), size: SIMD3<Float>(1.0, 0.6, 1.0), color: ParkLook.concreteDark)
        t.hi.box(I, center: SIMD3<Float>(0, 5.5, 0), size: SIMD3<Float>(0.28, 10.4, 0.28), color: ParkLook.postDark)
        for y: Float in [2.5, 5, 7.5] {
            t.hi.box(I, center: SIMD3<Float>(0, y, 0), size: SIMD3<Float>(0.5, 0.08, 0.5), color: ParkLook.steelDark)
        }
        t.hi.box(I, center: SIMD3<Float>(0, 10.6, 0), size: SIMD3<Float>(2.6, 0.2, 0.2), color: ParkLook.postDark)
        for x: Float in [-0.95, -0.32, 0.32, 0.95] {
            t.hi.box(I, center: SIMD3<Float>(x, 11.0, 0.05), size: SIMD3<Float>(0.5, 0.5, 0.3), color: ParkLook.steelDark)
            t.glow.box(I, center: SIMD3<Float>(x, 11.0, -0.12), size: SIMD3<Float>(0.4, 0.4, 0.05), color: ParkLook.c(1.0, 0.95, 0.75))
        }
        return t
    }

    /// Gabled hut: walls, snowy roof, door + glowing window on the front (-z), chimney.
    static func hut(size: SIMD3<Float>, wall: SIMD3<Float>) -> T {
        var t = T()
        addHut(&t.hi, glow: &t.glow, frame: I, size: size, wall: wall)
        return t
    }

    static func addHut(_ m: inout ParkMesh, glow: inout ParkMesh, frame f: PropFrame, size: SIMD3<Float>, wall: SIMD3<Float>,
                       windows: Int = 1) {
        let (w, h, d) = (size.x, size.y, size.z)
        m.box(f, center: SIMD3<Float>(0, h / 2, 0), size: size, color: wall)
        // Gable roof: ridge along x, overhanging.
        let o: Float = 0.5
        let rise = d * 0.38
        let l0 = f.point(SIMD3<Float>(w / 2 + o, h, -d / 2 - o)), l1 = f.point(SIMD3<Float>(-w / 2 - o, h, -d / 2 - o))
        let r0 = f.point(SIMD3<Float>(w / 2 + o, h, d / 2 + o)), r1 = f.point(SIMD3<Float>(-w / 2 - o, h, d / 2 + o))
        let t0 = f.point(SIMD3<Float>(w / 2 + o, h + rise, 0)), t1 = f.point(SIMD3<Float>(-w / 2 - o, h + rise, 0))
        m.faceQuad(l0, l1, t1, t0, outward: f.vector(SIMD3<Float>(0, 1, -1)), color: ParkLook.roofSnow)
        m.faceQuad(r0, r1, t1, t0, outward: f.vector(SIMD3<Float>(0, 1, 1)), color: ParkLook.roofSnow * 0.93)
        for sx: Float in [-1, 1] {
            let a = f.point(SIMD3<Float>(sx * w / 2, h, -d / 2)), b = f.point(SIMD3<Float>(sx * w / 2, h, d / 2))
            let c = f.point(SIMD3<Float>(sx * w / 2, h + rise * (d / 2) / (d / 2 + o), 0))
            m.faceTri(a, b, c, outward: f.vector(SIMD3<Float>(sx, 0, 0)), color: wall * 0.9)
        }
        // Door and windows on the front.
        m.box(f, center: SIMD3<Float>(-w * 0.22, 0.95, -d / 2 - 0.02), size: SIMD3<Float>(0.9, 1.9, 0.06), color: ParkLook.woodDark)
        for i in 0..<windows {
            let x = w * 0.18 + Float(i) * 1.6
            guard x < w / 2 - 0.4 || i == 0 else { break }
            glow.box(f, center: SIMD3<Float>(x, h * 0.55, -d / 2 - 0.03), size: SIMD3<Float>(0.9, 0.7, 0.05), color: ParkLook.glowWarm)
        }
        m.box(f, center: SIMD3<Float>(w * 0.25, h + rise * 0.8, d * 0.2), size: SIMD3<Float>(0.5, 1.4, 0.5),
              color: ParkLook.c(0.45, 0.42, 0.48), top: ParkLook.roofSnow)
    }

    /// Inflatable arch (10 m span): a fat striped tube bent over the run.
    static func makeInflatableArch() -> T {
        var t = T()
        var pts: [SIMD3<Float>] = []
        let R: Float = 5
        for i in 0...14 {
            let a = Float(i) / 14 * .pi
            pts.append(SIMD3<Float>(-cos(a) * R, sin(a) * R * 1.15 + 0.3, 0))
        }
        pts.insert(SIMD3<Float>(-R, -0.2, 0), at: 0)
        pts.append(SIMD3<Float>(R, -0.2, 0))
        t.hi.sweep(pts, radius: 0.75, sides: 8) { seg, side in
            let c = seg % 2 == 0 ? ParkLook.markerA : ParkLook.c(0.97, 0.97, 1.0)
            return side % 2 == 0 ? c : c * 0.93
        }
        t.lo.sweep(pts.enumerated().filter { $0.offset % 3 == 0 || $0.offset == pts.count - 1 }.map { $0.element },
                   radius: 0.75, sides: 4) { _, _ in ParkLook.markerA }
        return t
    }

    /// Fallback for prop kinds this renderer doesn't know yet: a striped post.
    static func makeMarker() -> T {
        var t = T()
        for i in 0..<4 {
            t.hi.box(I, center: SIMD3<Float>(0, 0.3 + Float(i) * 0.6, 0), size: SIMD3<Float>(0.18, 0.6, 0.18),
                     color: i % 2 == 0 ? ParkLook.markerA : ParkLook.rampSnow)
        }
        return t
    }
}

extension ChunkMeshes {
    /// Places a template. `big` props (huts, towers) stay in the no-LOD mesh.
    mutating func place(_ t: PropTemplates.T, _ f: PropFrame, scale: Float = 1, tintA: SIMD3<Float>? = nil,
                        tintB: SIMD3<Float>? = nil, big: Bool = false) {
        if big {
            lit.append(t.hi, frame: f, scale: scale, tintA: tintA, tintB: tintB)
        } else {
            props.append(t.hi, frame: f, scale: scale, tintA: tintA, tintB: tintB)
            propsLo.append(t.lo, frame: f, scale: scale, tintA: tintA, tintB: tintB)
        }
        glow.append(t.glow, frame: f, scale: scale)
    }
}

// MARK: - Layout

/// Scenery and landmarks: every `Prop` in the spec, forests on the banks, edge
/// poles, floodlights, the start huts and gate, route arches and junction
/// signs, the chairlift, the DJ stage, the finish corral and the lodge.
enum ParkProps {
    struct Landmarks {
        var liftX: Double
        var terraceY: Double     // above the base surface
        var djX: Double
        var djZ: Double
        var djY: Double          // above the base surface
        var pads: [ParkTerrain.Pad]
    }

    static func landmarks(_ course: Course) -> Landmarks {
        let hw = course.halfWidth
        let top = ParkTerrain.zTop(course) + 50, bottom = ParkTerrain.zBottom(course) - 50
        // A cat-track terrace along the right bank carries the chairlift.
        let terraceY = course.bankHeight(x: hw + 5)
        let terrace = ParkTerrain.Pad(minX: hw + 5, maxX: hw + 13, minZ: bottom, maxZ: top, y: terraceY)
        // DJ stage cut into the left bank beside the finale.
        // (Park authors keep finish + 200...290 on the left bank free for it.)
        let djZ = max(course.finishZ + 245, course.finishZ + 0.5 * (course.startZ - course.finishZ) * 0.3)
        let djY = course.bankHeight(x: hw + 4)
        let dj = ParkTerrain.Pad(minX: -(hw + 16), maxX: -(hw + 4), minZ: djZ - 13, maxZ: djZ + 13, y: djY)
        return Landmarks(liftX: hw + 9, terraceY: terraceY, djX: -(hw + 10), djZ: djZ, djY: djY, pads: [terrace, dj])
    }

    /// What the park spec already decorates (so the renderer's automatic
    /// landmarks don't double up on an authored park).
    struct Authored {
        var startArch = false
        var finishArch = false
        var routeArches = false
        var routeSigns = false
        /// Spec prop positions with a keep-out radius, bucketed in 16 m cells.
        var cells: [Int64: [(x: Double, z: Double, r: Double)]] = [:]

        init(_ c: Course) {
            let arches = c.props.filter { $0.kind == .bannerArch }
            startArch = arches.contains { abs($0.z - c.startZ) < 30 }
            finishArch = arches.contains { abs($0.z - c.finishZ) < 25 }
            routeArches = c.routes.count > 0 && arches.count >= c.routes.count
            routeSigns = c.routes.count > 0 && c.props.filter { $0.kind == .sign }.count >= c.routes.count
            for p in c.props {
                let r: Double
                switch p.kind {
                case .hut, .tent: r = 6 * p.scale
                case .lightTower, .crowd, .inflatable, .bannerArch: r = 4 * p.scale
                case .pineCluster: r = 7 * p.scale
                default: r = 2 * p.scale
                }
                cells[Authored.key(p.x, p.z), default: []].append((p.x, p.z, r))
            }
        }

        static func key(_ x: Double, _ z: Double) -> Int64 {
            (Int64((x / 16).rounded(.down)) << 32) ^ Int64(Int32(truncatingIfNeeded: Int((z / 16).rounded(.down))))
        }

        /// Is (x, z) within `extra` + the keep-out radius of a spec prop?
        func crowded(_ x: Double, _ z: Double, extra: Double = 0) -> Bool {
            for dx in [-16.0, 0, 16] {
                for dz in [-16.0, 0, 16] {
                    for p in cells[Authored.key(x + dx, z + dz)] ?? [] where hypot(p.x - x, p.z - z) < p.r + extra {
                        return true
                    }
                }
            }
            return false
        }
    }

    static func layout(_ lb: inout ParkLayout) {
        let authored = Authored(lb.course)
        features(&lb)
        if !authored.routeArches || !authored.routeSigns {
            routeMarkers(&lb, arches: !authored.routeArches, signs: !authored.routeSigns)
        }
        specProps(&lb)
        forests(&lb, avoid: authored)
        edgePoles(&lb, avoid: authored)
        floodlights(&lb, avoid: authored)
        start(&lb, title: !authored.startArch)
        lift(&lb)
        dj(&lb)
        finish(&lb, banner: !authored.finishArch)
    }

    /// World-up expressed in the slope frame.
    static func worldUp(_ course: Course) -> SIMD3<Float> {
        let a = Float(course.slopeAngle)
        return SIMD3<Float>(0, cos(a), sin(a))
    }

    // MARK: Features

    static func features(_ lb: inout ParkLayout) {
        let course = lb.course
        for k in course.kickers where !k.sculpted {
            let accent = lb.routeColor(k.routes, line: k.line)
            lb.add(x: k.x, z: k.zStart) { ctx, m in
                ParkFeatures.addKicker(k, base: ctx.course.baseHeight(atZ: k.zStart), accent: accent, into: &m.lit)
            }
        }
        for r in course.rails {
            let accent = lb.routeColor(r.routes, line: r.line)
            let mid = r.point(at: r.length / 2)
            lb.add(x: mid.x, z: mid.z) { ctx, m in
                ParkFeatures.addRail(r, accent: accent, ground: { ctx.course.terrainHeight(x: $0, z: $1) }, into: &m.lit)
            }
        }
        for sh in course.shapes {
            let accent = lb.routeColor(sh.routes, line: nil)
            lb.add(x: sh.x, z: sh.z) { ctx, m in
                ParkFeatures.addShapeExtras(sh, course: ctx.course, accent: accent, into: &m.lit, glow: &m.glow)
            }
        }
        for d in ParkFeatures.routeDashes(course) {
            lb.add(x: Double(d.a.x), z: Double(d.a.z)) { _, m in ParkFeatures.addDash(d, into: &m.lit) }
        }
    }

    // MARK: Route arches and junction signs

    /// Is (x, z) plain snow, away from rails, inside the run?
    static func clearSpot(_ c: Course, x: Double, z: Double, margin: Double = 1.2) -> Bool {
        guard abs(x) < c.halfWidth - 0.5 else { return false }
        for dx in [-margin, 0, margin] {
            for dz in [-margin, 0, margin] where abs(c.relHeight(x: x + dx, z: z + dz)) > 0.03 { return false }
        }
        for ri in c.rails(nearX: x, z: z, radius: 4) where c.rails[ri].closestPlan(x: x, z: z).dist < margin + 1 {
            return false
        }
        return true
    }

    static func routeMarkers(_ lb: inout ParkLayout, arches wantArches: Bool, signs wantSigns: Bool) {
        let c = lb.course
        let guides = c.guides.filter { c.route($0.routeID) != nil }
        guard !guides.isEmpty else { return }
        let step = 4.0
        var shared = [Bool](repeating: true, count: guides.count)
        var arches: [(x: Double, z: Double)] = []
        struct Split { var z: Double; var x: Double; var route: Int; var dir: Int }
        var splits: [Split] = []
        var z = c.startZ - 6
        while z > c.finishZ + 30 {
            for (i, g) in guides.enumerated() {
                let x = g.x(atZ: z)
                let near = guides.indices.contains { j in j != i && abs(guides[j].x(atZ: z) - x) < 4 }
                if shared[i] && !near {
                    let before = g.x(atZ: z + 8), after = g.x(atZ: z - 24)
                    let dir = after > before + 2 ? 1 : (after < before - 2 ? -1 : 0)
                    splits.append(Split(z: z, x: before, route: i, dir: dir))
                    // Arch over the route once it's on its own, on a flat stretch.
                    var za = z - 10
                    for _ in 0..<(wantArches ? 6 : 0) {
                        let xa = g.x(atZ: za)
                        var flat = true
                        var zz = za + 10
                        while zz > za - 22 && flat {
                            if !clearSpot(c, x: g.x(atZ: zz), z: zz, margin: 0.8) { flat = false }
                            zz -= 3
                        }
                        let tooClose = arches.contains { abs($0.z - za) < 14 && abs($0.x - xa) < 10 }
                        if flat && !tooClose {
                            var half = 0.0
                            for h in [6.0, 5.0, 4.0, 3.2] {
                                let others = guides.indices.contains { j in
                                    j != i && (abs(guides[j].x(atZ: za) - (xa - h)) < 2 || abs(guides[j].x(atZ: za) - (xa + h)) < 2)
                                }
                                if !others && clearSpot(c, x: xa - h, z: za, margin: 0.6) && clearSpot(c, x: xa + h, z: za, margin: 0.6) {
                                    half = h
                                    break
                                }
                            }
                            if half > 0 {
                                arches.append((xa, za))
                                if let route = c.route(g.routeID) {
                                    addArch(&lb, x: xa, z: za, half: half, name: route.name, color: ParkLook.c(route.color))
                                }
                                break
                            }
                        }
                        za -= 6
                    }
                }
                shared[i] = near
            }
            z -= step
        }
        guard wantSigns else { return }
        // Junction signs: one post per cluster of splits, a board per route.
        var used = [Bool](repeating: false, count: splits.count)
        for (a, sp) in splits.enumerated() where !used[a] {
            var group: [Split] = []
            for (b, o) in splits.enumerated() where !used[b] && abs(o.z - sp.z) < 10 && abs(o.x - sp.x) < 8 {
                used[b] = true
                group.append(o)
            }
            guard group.count >= 1, sp.z < c.startZ - 30 else { continue }
            let zs = sp.z + 14
            var spot: Double?
            for off in [3.6, -3.6, 5.5, -5.5] where clearSpot(c, x: sp.x + off, z: zs, margin: 0.8) {
                let onRoute = guides.contains { abs($0.x(atZ: zs) - (sp.x + off)) < 1.8 }
                if !onRoute { spot = sp.x + off; break }
            }
            guard let sx = spot else { continue }
            var boards: [(ParkText.Request, SIMD3<Float>)] = []
            for o in group.sorted(by: { $0.dir < $1.dir }) {
                guard let route = c.route(guides[o.route].routeID) else { continue }
                let req = lb.text(route.name, bg: ParkLook.rgb(ParkLook.c(route.color) * 0.85), fg: RGB(255, 255, 255),
                                  style: .arrows(left: o.dir < 0, right: o.dir > 0))
                boards.append((req, ParkLook.c(route.color)))
            }
            addSignpost(&lb, x: sx, z: zs, boards: boards)
        }
    }

    /// Banner arch: two posts `half` m either side of x and a text banner across.
    /// `size` scales the banner height / clearance (big start and finish gantries).
    static func addArch(_ lb: inout ParkLayout, x: Double, z: Double, half: Double, name: String, color: SIMD3<Float>,
                        size: Float = 1) {
        let width = Float(half * 2 + 0.6)
        let bh: Float = 1.5 * size, by: Float = 5.6 * size, postH: Float = 6.6 * size
        let req = lb.text(name, bg: ParkLook.rgb(color * 0.9), fg: RGB(255, 255, 255), style: .banner(aspect: Double(width / bh)))
        let course = lb.course
        let slope = lb.slope
        lb.add(x: x, z: z) { ctx, m in
            let up = worldUp(course)
            for sx in [-half, half] {
                let bx = x + sx
                let p = SIMD3<Float>(Float(bx), Float(ctx.ground(bx, z)) - 0.1, Float(z))
                m.lit.beam(from: p, to: p + up * postH, thickness: 0.32 * size, color: ParkLook.postDark, up: SIMD3<Float>(0, 0, 1))
                m.lit.box(.upright(p, slope: slope), center: SIMD3<Float>(0, 0.4, 0), size: SIMD3<Float>(0.7, 0.8, 0.7) * size,
                          color: color * 0.8, top: ParkLook.roofSnow)
            }
            let gy = Float((ctx.ground(x - half, z) + ctx.ground(x + half, z)) / 2)
            let f = PropFrame.upright(SIMD3<Float>(Float(x), gy, Float(z)), slope: slope)
            m.lit.box(f, center: SIMD3<Float>(0, by, 0), size: SIMD3<Float>(width + 0.3, bh + 0.2, 0.24), color: ParkLook.postDark)
            if let e = ctx.text.entry(req) {
                m.text.board(f, center: SIMD3<Float>(0, by, 0), width: width, height: bh, depth: 0.24, uv: e.uv)
            }
        }
    }

    /// A post with stacked arrow boards (one per route).
    static func addSignpost(_ lb: inout ParkLayout, x: Double, z: Double, boards: [(ParkText.Request, SIMD3<Float>)]) {
        guard !boards.isEmpty else { return }
        let slope = lb.slope
        lb.add(x: x, z: z) { ctx, m in
            let g = Float(ctx.ground(x, z))
            let f = PropFrame.upright(SIMD3<Float>(Float(x), g - 0.1, Float(z)), slope: slope)
            let h: Float = 0.62
            let topY: Float = 1.3 + Float(boards.count) * (h + 0.08)
            m.lit.box(f, center: SIMD3<Float>(0, topY / 2, 0), size: SIMD3<Float>(0.16, topY, 0.16), color: ParkLook.woodDark)
            var y = topY - h / 2 - 0.05
            for (req, col) in boards {
                guard let e = ctx.text.entry(req) else { continue }
                let w = h * e.aspect
                m.lit.box(f, center: SIMD3<Float>(0, y, 0), size: SIMD3<Float>(w + 0.12, h + 0.1, 0.1), color: col * 0.5)
                m.text.board(f, center: SIMD3<Float>(0, y, 0), width: w, height: h, depth: 0.1, uv: e.uv)
                y -= h + 0.08
            }
        }
    }

    /// A board sign on two posts with `text` (both faces).
    static func addSign(_ lb: inout ParkLayout, x: Double, z: Double, heading: Double, text: String, color: SIMD3<Float>,
                        height h: Float, postHeight: Float, banner: Bool = false, glow: Bool = false) {
        let style: ParkText.Style = banner ? .banner(aspect: 6) : .board
        let req = lb.text(text, bg: ParkLook.rgb(color), fg: RGB(255, 255, 255), style: style)
        let slope = lb.slope
        lb.add(x: x, z: z) { ctx, m in
            guard let e = ctx.text.entry(req) else { return }
            let g = Float(ctx.ground(x, z))
            let f = PropFrame.facing(SIMD3<Float>(Float(x), g - 0.1, Float(z)), slope: slope, heading: heading)
            let w = h * e.aspect
            let cy = postHeight + h / 2
            for sx: Float in [-1, 1] {
                m.lit.box(f, center: SIMD3<Float>(sx * (w / 2 - 0.15), cy / 2, 0), size: SIMD3<Float>(0.12, cy, 0.12),
                          color: ParkLook.postDark)
            }
            m.lit.box(f, center: SIMD3<Float>(0, cy, 0), size: SIMD3<Float>(w + 0.14, h + 0.14, 0.1), color: ParkLook.postDark)
            m.text.board(f, center: SIMD3<Float>(0, cy, 0), width: w, height: h, depth: 0.1, uv: e.uv)
            if glow {
                m.glow.box(f, center: SIMD3<Float>(0, cy + h / 2 + 0.12, 0), size: SIMD3<Float>(w * 0.8, 0.06, 0.16),
                           color: ParkLook.glowWarm)
            }
        }
    }

    // MARK: Spec props

    static func specProps(_ lb: inout ParkLayout) {
        let course = lb.course
        let slope = lb.slope
        let hutSize = PropTemplates.hutSizes
        for (pi, p) in course.props.enumerated() {
            let x = p.x, z = p.z
            let s = Float(p.scale)
            let hv = ParkLook.hash(x, z, UInt64(pi))
            let variant = Int((hv + 1) * 1000) % 3
            let tint = p.color.map { ParkLook.c($0) } ?? ParkLook.party[Int((hv + 1) * 777) % ParkLook.party.count]
            // Props that face the run when their yaw is left at 0.
            // Default facing (yaw left at 0): out on the banks, toward the run; on
            // the run, uphill toward the riders coming down.
            let toRun: Double = abs(x) < course.halfWidth - 2 ? .pi : (x > 0 ? -.pi / 2 : .pi / 2)
            let heading = p.yaw
            switch p.kind {
            case .pine:
                let sc = s * Float(0.92 + 0.16 * (hv + 1) / 2)
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.upright(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.3, Float(z)), slope: slope,
                                              yaw: Float(hv * 3))
                    m.place(ctx.templates.pines[variant], f, scale: sc)
                }
            case .pineCluster:
                var rng = SeededRandom(seed: UInt64(bitPattern: Int64((x * 31 + z * 17).rounded())) &+ UInt64(pi))
                let n = 6 + Int(rng.unit() * 5)
                for i in 0..<n {
                    let a = rng.range(0, 2 * .pi), r = (i == 0 ? 0 : rng.range(1.6, 6.5)) * p.scale
                    let tx = x + cos(a) * r, tz = z + sin(a) * r
                    let sc = s * Float(rng.range(0.7, 1.45))
                    let v = Int(rng.unit() * 3) % 3
                    let rockHere = rng.unit() < 0.18
                    let yaw = Float(rng.range(0, 6.28))
                    lb.add(x: tx, z: tz) { ctx, m in
                        let base = SIMD3<Float>(Float(tx), Float(ctx.ground(tx, tz)) - 0.3, Float(tz))
                        let f = PropFrame.upright(base, slope: slope, yaw: yaw)
                        if rockHere { m.place(ctx.templates.rocks[v], f, scale: sc * 0.8) }
                        else { m.place(ctx.templates.pines[v], f, scale: sc) }
                    }
                }
            case .deadTree:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.upright(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.2, Float(z)), slope: slope,
                                              yaw: Float(hv * 3))
                    m.place(ctx.templates.dead, f, scale: s)
                }
            case .rock, .boulder:
                let big = p.kind == .boulder
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.upright(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.15, Float(z)), slope: slope,
                                              yaw: Float(hv * 3))
                    m.place(ctx.templates.rocks[variant], f, scale: s * (big ? 2.6 : 1.0))
                    if big {
                        let f2 = PropFrame.upright(f.point(SIMD3<Float>(2.2 * s, -0.2, 1.0 * s)), slope: slope, yaw: Float(hv * 5))
                        m.place(ctx.templates.rocks[(variant + 1) % 3], f2, scale: s * 1.3)
                    }
                }
            case .flag:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.05, Float(z)), slope: slope,
                                             heading: heading + .pi / 2)
                    m.place(ctx.templates.flag, f, scale: s, tintA: tint)
                }
            case .bannerArch:
                addArch(&lb, x: x, z: z, half: 6.5 * p.scale, name: p.text ?? course.name,
                        color: p.color.map { ParkLook.c($0) } ?? ParkLook.c(0.11, 0.14, 0.38),
                        size: Float(min(1.5, max(0.85, p.scale.squareRoot()))))
            case .sign:
                let col = p.color.map { ParkLook.c($0) } ?? ParkLook.c(0.12, 0.16, 0.42)
                addSign(&lb, x: x, z: z, heading: heading, text: p.text ?? "", color: col, height: 0.8 * s, postHeight: 1.1 * s)
            case .lightTower:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.2, Float(z)), slope: slope,
                                             heading: heading == 0 ? toRun : heading)
                    m.place(ctx.templates.lightTower, f, scale: s, big: true)
                }
            case .fence:
                let len = p.length > 0 ? p.length : 10
                let x1 = x + sin(p.yaw) * len, z1 = z - cos(p.yaw) * len
                let col = p.color.map { ParkLook.c($0) } ?? ParkLook.fenceOrange
                var a = 0.0
                while a < len - 1e-6 {
                    let b = min(len, a + 15)
                    let ax = x + sin(p.yaw) * a, az = z - cos(p.yaw) * a
                    let bx = x + sin(p.yaw) * b, bz = z - cos(p.yaw) * b
                    lb.add(x: (ax + bx) / 2, z: (az + bz) / 2) { ctx, m in
                        addFence(&m.lit, from: (ax, az), to: (bx, bz), course: ctx.course, color: col,
                                 ground: { ctx.ground($0, $1) })
                    }
                    a = b
                }
                _ = (x1, z1)
            case .hut:
                let hutSign = p.text.map { lb.text($0, bg: RGB(70, 40, 30), fg: RGB(255, 220, 150), style: .board) }
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.1, Float(z)), slope: slope,
                                             heading: heading == 0 ? toRun : heading)
                    m.place(ctx.templates.huts[variant], f, scale: s, big: true)
                    if let r = hutSign, let e = ctx.text.entry(r) {
                        let h: Float = 0.7 * s
                        let w = h * e.aspect
                        let size = hutSize[variant]
                        let c = SIMD3<Float>(0, size.y * s + 0.2, -size.z * s / 2 - 0.62 * s)
                        m.lit.box(f, center: c, size: SIMD3<Float>(w + 0.2, h + 0.2, 0.1), color: ParkLook.woodDark)
                        m.text.board(f, center: c, width: w, height: h, depth: 0.1, uv: e.uv)
                    }
                }
            case .snowman:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.1, Float(z)), slope: slope,
                                             heading: heading == 0 ? toRun : heading)
                    m.place(ctx.templates.snowman, f, scale: s, tintA: tint)
                }
            case .inflatable:
                let req = p.text.map { lb.text($0, bg: ParkLook.rgb(tint * 0.8), fg: RGB(255, 255, 255), style: .board) }
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.1, Float(z)), slope: slope,
                                             heading: heading)
                    m.place(ctx.templates.inflatable, f, scale: s, tintA: tint, big: true)
                    if let r = req, let e = ctx.text.entry(r) {
                        let h: Float = 1.0 * s
                        let w = min(7 * s, h * e.aspect)
                        m.lit.box(f, center: SIMD3<Float>(0, 6.3 * s, 0), size: SIMD3<Float>(w + 0.2, h + 0.2, 0.15),
                                  color: tint * 0.6)
                        m.text.board(f, center: SIMD3<Float>(0, 6.3 * s, 0), width: w, height: h, depth: 0.15, uv: e.uv)
                    }
                }
            case .cone:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.upright(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.02, Float(z)), slope: slope)
                    m.place(ctx.templates.cone, f, scale: s)
                }
            case .tent:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.05, Float(z)), slope: slope,
                                             heading: heading == 0 ? toRun : heading)
                    m.place(ctx.templates.tent, f, scale: s, tintA: tint, big: true)
                }
            case .speaker:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.05, Float(z)), slope: slope,
                                             heading: heading == 0 ? toRun : heading)
                    m.place(ctx.templates.speaker, f, scale: s)
                }
            case .crowd:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.05, Float(z)), slope: slope,
                                             heading: heading == 0 ? toRun : heading)
                    m.place(ctx.templates.crowds[Int((hv + 1) * 999) % 4], f, scale: s)
                }
            case .lantern:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.upright(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.1, Float(z)), slope: slope)
                    m.place(ctx.templates.lantern, f, scale: s)
                }
            case .totem:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.1, Float(z)), slope: slope,
                                             heading: heading == 0 ? toRun : heading)
                    m.place(ctx.templates.totem, f, scale: s)
                }
            default:
                lb.add(x: x, z: z) { ctx, m in
                    let f = PropFrame.upright(SIMD3<Float>(Float(x), Float(ctx.ground(x, z)) - 0.05, Float(z)), slope: slope)
                    m.place(ctx.templates.marker, f, scale: s, tintA: tint)
                }
            }
        }
    }

    // MARK: Forests, poles, lights

    static func forests(_ lb: inout ParkLayout, avoid: Authored) {
        let course = lb.course
        let hw = course.halfWidth
        let slope = lb.slope
        let lm = lb.landmarks
        var rng = SeededRandom(seed: 0x7EE5)
        let w = ParkTerrain.meshHalfWidth(course) - 1.5
        var z = ParkTerrain.zTop(course) - 2
        let zEnd = ParkTerrain.zBottom(course) + 4
        while z > zEnd {
            for side in [-1.0, 1.0] {
                // Clumps: a slow wave decides how dense the forest is here.
                let density = 0.6 + 0.35 * sin(z * 0.045 + side * 1.7)
                let count = rng.unit() < density ? (rng.unit() < 0.5 ? 2 : 1) : 0
                for _ in 0..<count {
                    let inner = side > 0 ? lm.liftX + 6 : hw + 3.5
                    let x = side * rng.range(inner, w)
                    let tz = z + rng.range(-2.5, 2.5)
                    let s = Float(rng.range(0.75, 1.7))
                    let yaw = Float(rng.range(0, 2 * Double.pi))
                    let pick = rng.unit()
                    let v = Int(rng.unit() * 3) % 3
                    // Keep the DJ stage and any wall leaning on the bank clear.
                    if side < 0 && abs(tz - lm.djZ) < 22 && x > -(hw + 22) { continue }
                    if abs(course.relHeight(x: x, z: tz)) > 0.02 || avoid.crowded(x, tz, extra: 1.5) { continue }
                    lb.add(x: x, z: tz) { ctx, m in
                        let base = SIMD3<Float>(Float(x), Float(ctx.ground(x, tz)) - 0.3, Float(tz))
                        let f = PropFrame.upright(base, slope: slope, yaw: yaw)
                        if pick < 0.08 { m.place(ctx.templates.dead, f, scale: s) }
                        else if pick < 0.17 { m.place(ctx.templates.rocks[v], f, scale: s * 1.4) }
                        else { m.place(ctx.templates.pines[v], f, scale: s) }
                    }
                }
            }
            z -= 4.2
        }
        // A few trees uphill of the start frame the top.
        for i in 0..<16 {
            let x = (i % 2 == 0 ? -1.0 : 1.0) * rng.range(12, hw + 2)
            let tz = course.startZ + rng.range(26, 38)
            let s = Float(rng.range(0.9, 1.7))
            let yaw = Float(rng.range(0, 6.28))
            let v = i % 3
            lb.add(x: x, z: tz) { ctx, m in
                let f = PropFrame.upright(SIMD3<Float>(Float(x), Float(ctx.ground(x, tz)) - 0.3, Float(tz)), slope: slope, yaw: yaw)
                m.place(ctx.templates.pines[v], f, scale: s)
            }
        }
    }

    static func edgePoles(_ lb: inout ParkLayout, avoid: Authored) {
        let course = lb.course
        let x = course.halfWidth + 0.6
        var z = course.startZ
        while z >= course.finishZ {
            for sx in [-x, x] where abs(course.relHeight(x: sx, z: z)) < 0.05 && !avoid.crowded(sx, z, extra: 0.3) {
                let zz = z
                lb.add(x: sx, z: zz) { ctx, m in
                    let up = worldUp(ctx.course)
                    let base = SIMD3<Float>(Float(sx), Float(ctx.ground(sx, zz)) - 0.1, Float(zz))
                    m.lit.beam(from: base, to: base + up * 1.2, thickness: 0.12, color: ParkLook.fenceOrange, up: SIMD3<Float>(0, 0, 1))
                    m.lit.beam(from: base + up * 1.2, to: base + up * 1.8, thickness: 0.12, color: ParkLook.c(0.1, 0.1, 0.15),
                               up: SIMD3<Float>(0, 0, 1))
                }
            }
            z -= 25
        }
    }

    static func floodlights(_ lb: inout ParkLayout, avoid: Authored) {
        let course = lb.course
        let slope = lb.slope
        var z = course.startZ - 30
        var side = -1.0
        while z > course.finishZ + 20 {
            let x = side * (course.halfWidth + 2.5)
            let zz = z
            let heading: Double = side < 0 ? .pi / 2 : -.pi / 2
            if abs(course.relHeight(x: x, z: zz)) < 0.05 && !avoid.crowded(x, zz, extra: 1.5) {
                lb.add(x: x, z: zz) { ctx, m in
                    let f = PropFrame.facing(SIMD3<Float>(Float(x), Float(ctx.ground(x, zz)) - 0.2, Float(zz)), slope: slope,
                                             heading: heading)
                    m.place(ctx.templates.lightTower, f, big: true)
                }
            }
            side = -side
            z -= 120
        }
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
            m.beam(from: p, to: p + up * (height + 0.15), thickness: 0.08, color: ParkLook.postDark, up: SIMD3<Float>(0, 0, 1))
            if let q = prev {
                let lo: Float = 0.2
                let side = simd_cross(p - q, up)
                m.faceQuad(q + up * lo, p + up * lo, p + up * height, q + up * height, outward: side, color: color)
            }
            prev = p
        }
    }

    // MARK: Start

    static func start(_ lb: inout ParkLayout, title wantTitle: Bool) {
        let course = lb.course
        let slope = lb.slope
        let z0 = course.startZ
        lb.add(x: 0, z: z0) { ctx, m in
            let gl = Float(ctx.ground(-12, z0 + 14)), gr = Float(ctx.ground(13, z0 + 16))
            m.place(ctx.templates.huts[0], .facing(SIMD3<Float>(-12, gl, Float(z0 + 14)), slope: slope, heading: .pi / 2), big: true)
            m.place(ctx.templates.huts[1], .facing(SIMD3<Float>(13, gr, Float(z0 + 16)), slope: slope, heading: -.pi / 2), big: true)
            for sx in [-6.5, 6.5] {
                addFence(&m.lit, from: (sx, z0 + 24), to: (sx, z0 - 3), course: ctx.course, ground: { ctx.ground($0, $1) })
            }
            let up = worldUp(ctx.course)
            for sx: Float in [-9, 9] where wantTitle {
                let p = SIMD3<Float>(sx, Float(ctx.ground(Double(sx), z0 - 8)) - 0.1, Float(z0 - 8))
                m.lit.beam(from: p, to: p + up * 6.6, thickness: 0.45, color: ParkLook.postDark, up: SIMD3<Float>(0, 0, 1))
            }
            // Flags and a crowd either side of the gate.
            for (i, sx) in [-8.0, 8.0, -15.0, 15.0].enumerated() {
                let f = PropFrame.facing(SIMD3<Float>(Float(sx), Float(ctx.ground(sx, z0 - 2)), Float(z0 - 2)), slope: slope, heading: .pi / 2)
                m.place(ctx.templates.flag, f, scale: 1.1, tintA: ParkLook.party[i % ParkLook.party.count])
            }
        }
        guard wantTitle else { return }
        let title = lb.text(course.name, bg: RGB(28, 34, 96), fg: RGB(255, 226, 120), style: .banner(aspect: 18.6 / 1.9))
        lb.add(x: 0, z: z0 - 8) { ctx, m in
            guard let e = ctx.text.entry(title) else { return }
            let f = PropFrame.upright(SIMD3<Float>(0, Float(ctx.ground(0, z0 - 8)), Float(z0 - 8)), slope: slope)
            m.lit.box(f, center: SIMD3<Float>(0, 5.6, 0), size: SIMD3<Float>(18.9, 2.1, 0.25), color: ParkLook.postDark)
            m.text.board(f, center: SIMD3<Float>(0, 5.6, 0), width: 18.6, height: 1.9, depth: 0.25, uv: e.uv)
        }
    }

    // MARK: Chairlift

    static func lift(_ lb: inout ParkLayout) {
        let course = lb.course
        let slope = lb.slope
        let up = worldUp(course)
        let x = Float(lb.landmarks.liftX)
        let lxd = lb.landmarks.liftX
        let zTop = course.startZ + 22, zBot = ParkTerrain.zBottom(course) + 28
        let towerH: Float = 11
        var towers: [Double] = []
        let n = max(1, Int(((zTop - zBot) / 115).rounded()))
        for i in 0...n { towers.append(zTop - (zTop - zBot) * Double(i) / Double(n)) }
        let ground = lb.ground
        func base(_ z: Double) -> SIMD3<Float> { SIMD3<Float>(x, Float(ground(lxd, z)), Float(z)) }
        func cablePoint(_ z: Double, _ side: Float) -> SIMD3<Float> {
            PropFrame.upright(base(z), slope: slope).point(SIMD3<Float>(side * 1.9, towerH - 0.5, 0))
        }
        let tColor = ParkLook.c(0.36, 0.42, 0.58)
        for (i, tz) in towers.enumerated() {
            let f = PropFrame.upright(base(tz), slope: slope)
            let terminal = i == 0 || i == towers.count - 1
            let off: Float = i == 0 ? 6 : -6
            let sf = PropFrame.upright(base(tz + Double(off)), slope: slope)
            lb.add(x: lxd, z: tz) { _, m in
                if terminal {
                    m.lit.box(sf, center: SIMD3<Float>(0, 2.4, 0), size: SIMD3<Float>(7, 4.8, 9),
                              color: ParkLook.c(0.55, 0.18, 0.2), top: ParkLook.roofSnow)
                    m.lit.cylinder(f, base: SIMD3<Float>(0, towerH - 0.8, 0), radius: 2.1, height: 0.3, segments: 10,
                                   color: ParkLook.steelDark)
                    m.glow.box(sf, center: SIMD3<Float>(-3.53, 2.8, 0), size: SIMD3<Float>(0.05, 1.0, 5.0), color: ParkLook.glowWarm)
                }
                m.lit.box(f, center: SIMD3<Float>(0, towerH / 2, 0), size: SIMD3<Float>(0.7, towerH, 0.7), color: tColor)
                m.lit.box(f, center: SIMD3<Float>(0, towerH - 0.2, 0), size: SIMD3<Float>(4.6, 0.35, 0.35), color: tColor,
                          top: ParkLook.roofSnow)
                for s: Float in [-1.9, 1.9] {
                    m.lit.box(f, center: SIMD3<Float>(s, towerH - 0.55, 0), size: SIMD3<Float>(0.25, 0.5, 0.9), color: ParkLook.steelDark)
                }
                m.glow.box(f, center: SIMD3<Float>(0, towerH + 0.1, 0), size: SIMD3<Float>(0.2, 0.2, 0.2),
                           color: ParkLook.c(1, 0.25, 0.2), bottom: true)
            }
        }
        var chairIndex = 0
        for i in 0..<(towers.count - 1) {
            let za = towers[i], zb = towers[i + 1]
            for side: Float in [-1, 1] {
                let a = cablePoint(za, side), b = cablePoint(zb, side)
                lb.add(x: lxd, z: (za + zb) / 2) { _, m in
                    // A slight sag between towers.
                    var prev = a
                    for k in 1...6 {
                        let t = Float(k) / 6
                        var p: SIMD3<Float> = a + (b - a) * t
                        p -= up * (sin(t * .pi) * 0.6)
                        m.lit.beam(from: prev, to: p, thickness: 0.07, color: ParkLook.c(0.12, 0.12, 0.18))
                        prev = p
                    }
                }
                var d = side > 0 ? 6.0 : 17.0
                let segLen = za - zb
                while d < segLen - 3 {
                    let t = Float(d / segLen)
                    var p: SIMD3<Float> = a + (b - a) * t
                    p -= up * (sin(t * .pi) * 0.6)
                    let cz = za - d
                    let color = chairIndex % 2 == 0 ? ParkLook.c(0.85, 0.2, 0.22) : ParkLook.c(0.2, 0.35, 0.85)
                    let riders = chairIndex % 3 == 0
                    chairIndex += 1
                    let pp = p
                    lb.add(x: lxd, z: cz) { _, m in
                        m.lit.beam(from: pp, to: pp - up * 2.0, thickness: 0.06, color: ParkLook.steelDark, up: SIMD3<Float>(0, 0, 1))
                        let cf = PropFrame.upright(pp - up * 2.1, slope: slope)
                        m.lit.box(cf, center: .zero, size: SIMD3<Float>(1.4, 0.12, 0.6), color: color)
                        m.lit.box(cf, center: SIMD3<Float>(0, 0.35, 0.3), size: SIMD3<Float>(1.4, 0.6, 0.08), color: color)
                        if riders {
                            for sx: Float in [-0.35, 0.35] {
                                m.lit.box(cf, center: SIMD3<Float>(sx, 0.45, 0.05), size: SIMD3<Float>(0.4, 0.7, 0.35),
                                          color: ParkLook.party[(Int(cz) & 7)])
                                m.lit.box(cf, center: SIMD3<Float>(sx, 0.95, 0.05), size: SIMD3<Float>(0.28, 0.28, 0.28),
                                          color: ParkLook.skin)
                            }
                        }
                    }
                    d += 22
                }
            }
        }
    }

    // MARK: DJ stage

    static func dj(_ lb: inout ParkLayout) {
        let course = lb.course
        let slope = lb.slope
        let lm = lb.landmarks
        let gy = Float(course.baseHeight(atZ: lm.djZ) + lm.djY)
        // Local +x faces the run (the stage is on the left bank).
        let f = PropFrame.upright(SIMD3<Float>(Float(lm.djX), gy, Float(lm.djZ)), slope: slope)
        let sign = lb.text("LIVE DJ", bg: RGB(40, 20, 80), fg: RGB(120, 255, 220), style: .banner(aspect: 8 / 1.3))
        lb.add(x: lm.djX, z: lm.djZ) { ctx, m in
            m.lit.box(f, center: SIMD3<Float>(0, 0.3, 0), size: SIMD3<Float>(8, 0.6, 11), color: ParkLook.woodDark, top: ParkLook.wood)
            for px: Float in [-3.4, 3.4] {
                for pz: Float in [-4.6, 4.6] {
                    m.lit.box(f, center: SIMD3<Float>(px, 2.2, pz), size: SIMD3<Float>(0.18, 3.2, 0.18), color: ParkLook.steelDark)
                }
            }
            let apex = f.point(SIMD3<Float>(0, 6.4, 0))
            let corners: [SIMD3<Float>] = [SIMD3(-4, 3.8, -5.4), SIMD3(4, 3.8, -5.4), SIMD3(4, 3.8, 5.4), SIMD3(-4, 3.8, 5.4)]
            for i in 0..<4 {
                let a = corners[i], b = corners[(i + 1) % 4]
                let mid: SIMD3<Float> = (a + b) / 2
                let outward = f.vector(simd_normalize(SIMD3<Float>(mid.x, 1.2, mid.z)))
                m.lit.faceTri(apex, f.point(a), f.point(mid), outward: outward, color: ParkLook.c(0.92, 0.16, 0.24))
                m.lit.faceTri(apex, f.point(mid), f.point(b), outward: outward, color: ParkLook.c(0.97, 0.97, 1.0))
            }
            m.lit.box(f, center: SIMD3<Float>(1.6, 1.1, 0), size: SIMD3<Float>(1.2, 1.0, 3.2), color: ParkLook.c(0.1, 0.1, 0.14))
            for sz: Float in [-3.8, 3.8] {
                let sp = PropFrame(origin: f.point(SIMD3<Float>(2.6, 0.6, sz)),
                                   rotation: f.rotation * simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0)))
                m.place(ctx.templates.speaker, sp, big: true)
            }
            // The DJ.
            m.lit.box(f, center: SIMD3<Float>(0.6, 1.4, 0), size: SIMD3<Float>(0.45, 1.0, 0.6), color: ParkLook.c(0.2, 0.75, 0.6))
            m.lit.box(f, center: SIMD3<Float>(0.6, 2.15, 0), size: SIMD3<Float>(0.32, 0.34, 0.32), color: ParkLook.skin)
            m.lit.box(f, center: SIMD3<Float>(0.6, 2.36, 0), size: SIMD3<Float>(0.36, 0.12, 0.36), color: ParkLook.c(0.95, 0.85, 0.2))
            for pz: Float in [-5.4, 5.4] {
                m.lit.box(f, center: SIMD3<Float>(3.8, 3.4, pz), size: SIMD3<Float>(0.3, 6.8, 0.3), color: ParkLook.steelDark)
            }
            m.lit.box(f, center: SIMD3<Float>(3.8, 6.9, 0), size: SIMD3<Float>(0.4, 0.4, 11.2), color: ParkLook.steelDark)
            let lamps: [SIMD3<Float>] = [ParkLook.c(1, 0.3, 0.8), ParkLook.c(0.3, 0.9, 1), ParkLook.c(1, 0.9, 0.3), ParkLook.c(0.4, 1, 0.5)]
            for i in 0..<8 {
                let z = -4.4 + Float(i) * 1.25
                m.glow.box(f, center: SIMD3<Float>(3.95, 6.55, z), size: SIMD3<Float>(0.35, 0.35, 0.35), color: lamps[i % 4], bottom: true)
            }
            m.glow.box(f, center: SIMD3<Float>(2.22, 1.1, 0), size: SIMD3<Float>(0.04, 0.5, 3.0), color: ParkLook.c(0.3, 0.9, 1))
            if let e = ctx.text.entry(sign) {
                // Sign on the truss, facing the run (+x).
                let sf = PropFrame(origin: f.point(SIMD3<Float>(3.8, 0, 0)),
                                   rotation: f.rotation * simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0)))
                m.text.board(sf, center: SIMD3<Float>(0, 7.9, 0), width: 8, height: 1.3, depth: 0.3, uv: e.uv)
                m.lit.box(sf, center: SIMD3<Float>(0, 7.9, 0), size: SIMD3<Float>(8.2, 1.5, 0.3), color: ParkLook.postDark)
            }
            // Dancing crowd in front of the stage.
            for (i, dz) in [-3.5, 0.0, 3.5].enumerated() {
                let cf = PropFrame.facing(f.point(SIMD3<Float>(7.5, -0.05, Float(dz))), slope: slope, heading: -.pi / 2)
                m.place(ctx.templates.crowds[i % 4], cf)
            }
        }
    }

    // MARK: Finish

    static func finish(_ lb: inout ParkLayout, banner wantBanner: Bool) {
        let course = lb.course
        let hw = course.halfWidth
        let slope = lb.slope
        let fz = course.finishZ
        let postX = Float(hw + 1.2)
        if wantBanner {
        lb.add(x: 0, z: fz) { ctx, m in
            let up = worldUp(ctx.course)
            for sx in [-postX, postX] {
                let p = SIMD3<Float>(sx, Float(ctx.ground(Double(sx), fz)) - 0.1, Float(fz))
                m.lit.beam(from: p, to: p + up * 7.2, thickness: 0.6, color: ParkLook.postDark, up: SIMD3<Float>(0, 0, 1))
            }
        }
        let fin = lb.text("FINISH", bg: RGB(214, 36, 50), fg: RGB(255, 255, 255), style: .banner(aspect: Double(postX * 2 + 0.6) / 1.6))
        lb.add(x: 0, z: fz) { ctx, m in
            guard let e = ctx.text.entry(fin) else { return }
            let f = PropFrame.upright(SIMD3<Float>(0, Float(ctx.ground(0, fz)), Float(fz)), slope: slope)
            m.lit.box(f, center: SIMD3<Float>(0, 6.4, 0), size: SIMD3<Float>(postX * 2 + 0.8, 1.8, 0.25), color: ParkLook.postDark)
            m.text.board(f, center: SIMD3<Float>(0, 6.4, 0), width: postX * 2 + 0.6, height: 1.6, depth: 0.25, uv: e.uv)
        }
        }

        // Corral: fences down both edges and across the bottom.
        let fenceX = hw + 0.4
        let back = fz - 80
        var z = fz + 30
        while z > back {
            let z1 = max(back, z - 15)
            let za = z
            for sx in [-fenceX, fenceX] {
                lb.add(x: sx, z: (za + z1) / 2) { ctx, m in
                    addFence(&m.lit, from: (sx, za), to: (sx, z1), course: ctx.course, ground: { ctx.ground($0, $1) })
                }
            }
            z = z1
        }
        var x = -fenceX
        while x < fenceX {
            let x1 = min(fenceX, x + 15)
            let xa = x
            lb.add(x: (xa + x1) / 2, z: back) { ctx, m in
                addFence(&m.lit, from: (xa, back), to: (x1, back), course: ctx.course, ground: { ctx.ground($0, $1) })
            }
            x = x1
        }

        // Crowds along the fences near the line.
        for i in 0..<12 {
            let side = i % 2 == 0 ? -1.0 : 1.0
            let px = side * (hw + 3.2)
            let pz = fz + 22 - Double(i / 2) * 8
            let heading: Double = side > 0 ? -.pi / 2 : .pi / 2
            lb.add(x: px, z: pz) { ctx, m in
                let f = PropFrame.facing(SIMD3<Float>(Float(px), Float(ctx.ground(px, pz)), Float(pz)), slope: slope, heading: heading)
                m.place(ctx.templates.crowds[i % 4], f)
            }
        }

        // The lodge at the bottom.
        let lz = fz - 96
        let lodge = lb.text(course.name.uppercased().replacingOccurrences(of: " PARK", with: "") + " LODGE",
                            bg: RGB(60, 36, 28), fg: RGB(255, 214, 140), style: .board)
        lb.add(x: 0, z: lz) { ctx, m in
            let f = PropFrame.facing(SIMD3<Float>(0, Float(ctx.ground(0, lz)), Float(lz)), slope: slope, heading: .pi)
            PropTemplates.addHut(&m.lit, glow: &m.glow, frame: f, size: SIMD3<Float>(24, 6, 10), wall: ParkLook.wood, windows: 7)
            if let e = ctx.text.entry(lodge) {
                let h: Float = 1.4
                m.lit.box(f, center: SIMD3<Float>(0, 7.6, -5.4), size: SIMD3<Float>(h * e.aspect + 0.3, h + 0.3, 0.2),
                          color: ParkLook.woodDark)
                m.text.board(f, center: SIMD3<Float>(0, 7.6, -5.4), width: h * e.aspect, height: h, depth: 0.2, uv: e.uv)
            }
        }
    }
}
