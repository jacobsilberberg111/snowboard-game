import Foundation

// Starfall Basin decoration. Visual only: the physics never reads props.
//
// Everything is placed against the compiled course (route guides + feature
// footprints) so no tree, rock, tent or crowd ever stands on a riding line or
// inside a feature. Markers that riders brush past by design (flags, signs,
// cones, fences, lanterns, banner arches) still keep clear of the lines.

extension ParkSpec {
    /// Decoration for Starfall Basin, laid out around `course` (the park
    /// compiled without props).
    static func starfallProps(_ course: Course) -> [Prop] {
        var props: [Prop] = []
        let hw = course.halfWidth
        let finish = course.finishZ
        var rng = PropRandom(seed: 0x57A2_FA11)
        let routeColor = Dictionary(uniqueKeysWithValues: course.routes.map { ($0.id, $0.color) })
        let lines = course.featureLines

        /// Distance from (x, z) to the nearest riding line (sampled a little
        /// up and down the hill so diagonals count) and feature footprint.
        func clearance(_ x: Double, _ z: Double) -> Double {
            var d = Double.greatestFiniteMagnitude
            for g in course.guides {
                for dz in [-8.0, 0, 8] { d = min(d, abs(g.x(atZ: z + dz) - x)) }
            }
            for fl in lines {
                let dx = max(fl.minX - x, 0, x - fl.maxX)
                let dzz = max(fl.minZ - z, 0, z - fl.maxZ)
                d = min(d, (dx * dx + dzz * dzz).squareRoot())
            }
            if abs(course.terrainRelHeight(x: x, z: z)) > 0.05 { d = 0 }
            return d
        }
        /// Free spot for a solid prop of `radius`.
        func free(_ x: Double, _ z: Double, _ radius: Double) -> Bool {
            if z > course.startZ + 30 || z < finish - 100 { return false }
            // Chairlift terrace (right bank) and the DJ stage (left bank) belong to the renderer.
            if x > hw + 4 && x < hw + 15 { return false }
            if x < -(hw + 3) && z < finish + 290 && z > finish + 200 { return false }
            return clearance(x, z) > 4.2 + radius
        }
        func put(_ kind: PropKind, _ x: Double, _ z: Double, radius: Double, yaw: Double = 0, scale: Double = 1,
                 text: String? = nil, color: RGBColor? = nil, length: Double = 0) {
            guard free(x, z, radius) else { return }
            props.append(Prop(kind: kind, x: x, z: z, yaw: yaw, scale: scale, text: text, color: color, length: length))
        }
        /// Markers: just keep off the lines themselves.
        func mark(_ kind: PropKind, _ x: Double, _ z: Double, yaw: Double = 0, scale: Double = 1, text: String? = nil,
                  color: RGBColor? = nil, length: Double = 0, gap: Double = 2.5) {
            guard clearance(x, z) > gap else { return }
            props.append(Prop(kind: kind, x: x, z: z, yaw: yaw, scale: scale, text: text, color: color, length: length))
        }
        func guide(_ id: String) -> LineGuide? { course.guides.first { $0.routeID == id } }

        // MARK: Start area
        props.append(Prop(kind: .bannerArch, x: 0, z: -6, scale: 2.2, text: "STARFALL BASIN",
                          color: RGBColor(0.10, 0.12, 0.36)))
        for (i, x) in stride(from: -40.0, through: 40, by: 10).enumerated() where abs(x) > 16 {
            mark(.flag, x, 4, color: course.routes[i % course.routes.count].color)
            mark(.flag, x, -24, color: course.routes[(i + 3) % course.routes.count].color)
        }
        put(.hut, -30, 20, radius: 5, text: "Start Hut")
        put(.tent, 28, 18, radius: 4)
        put(.tent, 40, 16, radius: 4)
        put(.speaker, -18, 10, radius: 1.5)
        put(.speaker, 18, 10, radius: 1.5)
        for x in [-44.0, -36, 34, 46, 54] { put(.crowd, x, 6, radius: 2) }
        put(.lightTower, -50, 24, radius: 2)
        put(.lightTower, 50, 24, radius: 2)
        put(.snowman, 60, 10, radius: 1.5)
        mark(.fence, -60, 26, yaw: .pi / 2, length: 30)
        mark(.fence, 30, 26, yaw: .pi / 2, length: 30)

        // MARK: Route banners where the lines split and at their signature zones
        // (the arch over each lane, named after the route).
        let splitZ = -88.0
        for r in course.routes {
            guard let g = guide(r.id) else { continue }
            let x = g.x(atZ: splitZ)
            // Lanes that share a run-in get their arch where they part ways.
            let shared = course.routes.contains { o in o.id != r.id && guide(o.id).map { abs($0.x(atZ: splitZ) - x) < 12 } ?? false }
            let z = shared && r.id == "pipe" ? -504.0 : splitZ - (shared ? 6 : 0)
            props.append(Prop(kind: .bannerArch, x: g.x(atZ: z), z: z, scale: 0.72, text: r.name.uppercased(), color: r.color))
        }
        // Zone gates spanning the jump lane where each section begins.
        let zones: [(String, Double, String)] = [
            ("SUPERPIPE GULCH", -500, "pipe"), ("THE STEEPS", -804, "jump"), ("TRANSITION YARD", -1074, "pipe"),
            ("MARBLE YARD", -1284, "balls"), ("BIG AIR BOULEVARD", -1520, "jump"), ("THE PLUNGE", -2068, "jump"),
            ("GRAND FINALE", -2290, "jump"),
        ]
        for (name, z, rid) in zones {
            guard let g = guide(rid) else { continue }
            let x = g.x(atZ: z)
            if name == "SUPERPIPE GULCH" { continue }  // the Coping Canyon arch sits there already
            props.append(Prop(kind: .bannerArch, x: x, z: z, scale: 0.9, text: name, color: RGBColor(0.10, 0.12, 0.36)))
        }
        props.append(Prop(kind: .bannerArch, x: 0, z: finish + 2, scale: 2.4, text: "FINISH", color: RGBColor(0.85, 0.15, 0.2)))

        // MARK: Route signs and flags at every junction
        let junctions: [Double] = [-96, -504, -806, -1076, -1286, -1524, -2072, -2292]
        for z in junctions {
            for r in course.routes {
                guard let g = guide(r.id) else { continue }
                let x = g.x(atZ: z)
                // Sign on the roomier side of the lane, flags framing the line.
                let side: Double = x > 0 ? -1 : 1
                mark(.sign, x + side * 5.5, z + 3, yaw: 0, text: r.name, color: r.color, gap: 4)
                mark(.flag, x - 4.5, z - 6, color: r.color, gap: 3.5)
                mark(.flag, x + 4.5, z - 6, color: r.color, gap: 3.5)
            }
        }
        // Name boards beside the signature features.
        let named = ["b-pipe", "b-mini", "d-pipe1", "d-pipe2", "d2-pipe3", "a-p2", "e-p1", "e-p2", "e-p3", "c-p1", "f-p1",
                     "g-xxl", "c-chasm", "d2-j1", "f-w1", "c-w1"]
        for id in named {
            guard let fl = lines.first(where: { $0.id == id }) else { continue }
            for sx in [fl.minX - 3, fl.maxX + 3] {
                let before = props.count
                mark(.sign, sx, fl.maxZ + 2, text: fl.name, color: routeColor[fl.routes.first ?? ""], gap: 3)
                if props.count > before { break }
            }
        }

        // MARK: Run edges: fences, lanterns, light towers, forest fringe
        var z = -30.0
        while z > finish - 60 {
            for side in [-1.0, 1.0] {
                let edge = side * (hw - 0.6)
                // Fence panels where no wall leans on the edge.
                if !lines.contains(where: { $0.maxZ > z - 30 && $0.minZ < z && (side > 0 ? $0.maxX > hw - 5 : $0.minX < -hw + 5) }) {
                    mark(.fence, edge, z, yaw: 0, color: side > 0 ? RGBColor(1, 0.45, 0.1) : RGBColor(0.15, 0.45, 1),
                         length: 26, gap: 1)
                }
                if Int(-z) % 60 == 30 { mark(.lantern, side * (hw - 2), z - 13, gap: 2) }
                if Int(-z) % 180 == 30 { put(.lightTower, side * (hw + 2.5), z - 6, radius: 1.5) }
                // Forest fringe on the banks.
                if rng.unit() < 0.75 {
                    put(.pineCluster, side * (hw + rng.range(16, 26)), z - rng.range(0, 30), radius: 0,
                        scale: rng.range(0.9, 1.5))
                }
                if side < 0 || rng.unit() < 0.5 {
                    put(.pine, side * (hw + rng.range(1.5, 3.5)), z - rng.range(0, 30), radius: 0, scale: rng.range(0.9, 1.4))
                }
            }
            z -= 30
        }

        // MARK: Trees, rocks and deadfall between the lanes
        // Scatter on a jittered grid; the gap to the nearest line decides what fits.
        var gz = -110.0
        while gz > finish + 10 {
            var gx = -hw + 6
            while gx < hw - 6 {
                let x = gx + rng.range(-3, 3), zz = gz + rng.range(-5, 5)
                let roll = rng.unit()
                let c = clearance(x, zz)
                if c > 17, roll < 0.55 {
                    let s = rng.range(0.8, 1.3)
                    put(.pineCluster, x, zz, radius: 6.5 * s + 1.5, scale: s)
                } else if c > 9, roll < 0.42 {
                    put(.pine, x, zz, radius: 2.5, scale: rng.range(0.8, 1.35))
                } else if c > 6.5, roll < 0.18 {
                    put(rng.unit() < 0.3 ? .boulder : .rock, x, zz, radius: rng.unit() < 0.3 ? 2.5 : 1.0, scale: rng.range(0.7, 1.2))
                } else if c > 6.5, roll < 0.22 {
                    put(.deadTree, x, zz, radius: 1.5, scale: rng.range(0.8, 1.2))
                }
                gx += 9
            }
            gz -= 18
        }
        // Wildwood and the natural zones get extra rock and deadfall.
        for zoneZ in Array(stride(from: -820.0, through: -1030, by: -12)) + Array(stride(from: -2080.0, through: -2258, by: -12)) {
            for _ in 0..<3 {
                let x = rng.range(-hw + 4, hw - 4)
                put(rng.unit() < 0.5 ? .rock : .boulder, x, zoneZ + rng.range(-5, 5), radius: 2.5, scale: rng.range(0.7, 1.3))
            }
            put(.deadTree, rng.range(-hw + 4, -40), zoneZ, radius: 1.5, scale: rng.range(0.8, 1.2))
        }

        // MARK: Spectators and event dressing around the set pieces
        func ring(_ id: String, every: Double, _ kinds: [PropKind], pad: Double = 4) {
            guard let fl = lines.first(where: { $0.id == id }) else { return }
            var i = 0
            var zz = fl.maxZ - 4
            while zz > fl.minZ + 4 {
                for side in [-1.0, 1.0] {
                    let k = kinds[i % kinds.count]
                    i += 1
                    // Step outwards until the spot is clear of every line.
                    for extra in [0.0, 4, 8] {
                        let x = side < 0 ? fl.minX - pad - extra : fl.maxX + pad + extra
                        let before = props.count
                        put(k, x, zz, radius: k == .tent ? 3.5 : 1.8, yaw: side < 0 ? .pi / 2 : -.pi / 2)
                        if props.count > before { break }
                    }
                }
                zz -= every
            }
        }
        ring("b-pipe", every: 16, [.crowd, .crowd, .speaker, .crowd, .lightTower, .crowd])
        ring("b-mini", every: 20, [.crowd, .snowman, .crowd])
        ring("d-pipe1", every: 12, [.crowd, .crowd, .totem])
        ring("d-pipe2", every: 14, [.crowd, .lantern])
        ring("d-pipe3", every: 14, [.crowd, .lantern])
        ring("d2-pipe3", every: 12, [.crowd, .totem])
        for id in ["a-p2", "a-p3", "e-p1", "e-p2", "e-p3", "c-p1", "f-p1", "g-xxl", "g-l", "g-m"] {
            ring(id, every: 26, [.crowd, .crowd, .speaker, .crowd], pad: 5)
        }
        for id in ["d-bp6", "d-bp8", "d2-j1", "c-chasm", "f-w1"] { ring(id, every: 14, [.crowd, .snowman], pad: 4) }

        // Mid-mountain plaza: the Starfall Hut on the left bank, picnic tents,
        // lanterns and a few inflatables across the slow zone.
        put(.hut, -(hw + 9), -1458, radius: 0, scale: 1.4, text: "Starfall Hut")
        put(.hut, -(hw + 9), -1478, radius: 0, scale: 1.0)
        for (i, zz) in stride(from: -1436.0, through: -1488, by: -8).enumerated() {
            put(.tent, -(hw + 3 + Double(i % 2) * 5), zz, radius: 0)
            mark(.lantern, -(hw - 3), zz, gap: 3)
            mark(.cone, rng.range(-hw + 10, hw - 10), zz, gap: 3)
        }
        put(.inflatable, 0, -1450, radius: 3, text: "SLOW ZONE")
        for x in stride(from: -80.0, through: 80, by: 6) { mark(.cone, x, -1436, gap: 3) }
        for x in stride(from: -60.0, through: 60, by: 20) {
            put(.snowman, x, -1470, radius: 1.5)
            put(.totem, x + 10, -1480, radius: 1.5)
        }

        // Finish arena and the event area: DJ speakers, tents, lights and crowds
        // below the finish line.
        for x in stride(from: -80.0, through: 80, by: 5) { mark(.cone, x, finish + 6, gap: 2) }
        for x in stride(from: -84.0, through: 84, by: 12) {
            put(.crowd, x, finish - 18, radius: 2)
            put(.crowd, x + 6, finish - 26, radius: 2)
        }
        for x in [-70.0, -45, 45, 70] { put(.tent, x, finish - 40, radius: 4) }
        for x in [-60.0, -20, 20, 60] { put(.speaker, x, finish - 12, radius: 1.5) }
        for x in [-85.0, -30, 30, 85] { put(.lightTower, x, finish - 50, radius: 2) }
        put(.inflatable, -20, finish - 48, radius: 3, text: "STARFALL")
        put(.inflatable, 20, finish - 48, radius: 3, text: "SESSION")
        mark(.fence, -88, finish - 6, yaw: .pi / 2, length: 176, gap: 1)
        // Right-bank event deck beside the finale run.
        for zz in stride(from: finish + 260.0, through: finish + 40, by: -20) {
            put(.crowd, hw + 2.5, zz, radius: 0)
            if Int(zz) % 40 == 0 { put(.speaker, hw + 3.5, zz - 8, radius: 0) }
        }

        // Lanterns and light towers lining the superpipe walls at night.
        if let pipe = lines.first(where: { $0.id == "b-pipe" }) {
            for zz in stride(from: pipe.maxZ - 6, through: pipe.minZ + 6, by: -20) {
                mark(.lantern, pipe.minX - 2, zz, gap: 1.5)
                mark(.lantern, pipe.maxX + 2, zz, gap: 1.5)
            }
        }
        // Mogul and pebble field markers.
        for id in ["a-u1", "b-u1", "c-u1", "e-u2", "f-u1", "d-bp9"] {
            guard let fl = lines.first(where: { $0.id == id }) else { continue }
            mark(.cone, fl.minX - 2, fl.maxZ + 2, gap: 1.5)
            mark(.cone, fl.maxX + 2, fl.maxZ + 2, gap: 1.5)
        }
        return props
    }
}

/// Deterministic generator so the park looks the same every launch.
struct PropRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed | 1 }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * unit() }
}
