import Foundation

// `ParkSpec.testMountain`: the reference mountain (see docs/PARK_AUTHORING.md,
// "Mountains & trails"). Not the shipped park — it exercises every part of the
// mountain API: varied pitch, rolls / ridges / knolls / a bowl / a cross-slope,
// winding trails that split and merge, a cat track with ~80° bends, a park
// trail with a set of three tables, trail-relative features and tree zones.
//
//                    summit (start, z 0)
//                        |
//                Summit Run (rollers)
//                    /        \
//      Ridgeline (steep, left)  Meadow Park (wide, right: 3 tables, boxes)
//        |    \                     |
//        |     Cat Track (left, across the hill, down, back across)
//        |                          |
//         \________   ______________/
//                  Home Run (rolls, kicker, finish)
//                        |
//                    finish (z -1750)

extension ParkSpec {
    static var testMountain: ParkSpec {
        // ---------------- Trails
        let summit = TrailSpec(id: "summit", name: "Summit Run", kind: .run,
                               knots: [TrailKnot(0, -5), TrailKnot(-6, -90), TrailKnot(6, -180), TrailKnot(4, -250)],
                               width: 34)
        let ridge = TrailSpec(id: "ridgeline", name: "Ridgeline", kind: .run,
                              knots: [TrailKnot(4, -250), TrailKnot(-30, -320), TrailKnot(-75, -420),
                                      TrailKnot(-95, -540), TrailKnot(-85, -680), TrailKnot(-50, -820),
                                      TrailKnot(-20, -930)],
                              width: 28, bank: 2, from: "summit", into: "home")
        let meadow = TrailSpec(id: "meadow", name: "Meadow Park", kind: .park,
                               knots: [TrailKnot(4, -250), TrailKnot(40, -320), TrailKnot(78, -420),
                                       TrailKnot(90, -520), TrailKnot(90, -620), TrailKnot(90, -720),
                                       TrailKnot(88, -820), TrailKnot(60, -900), TrailKnot(25, -960)],
                               width: 44, from: "summit", into: "home")
        let cat = TrailSpec(id: "cattrack", name: "Cat Track", kind: .catTrack,
                            knots: [TrailKnot(-88, -470), TrailKnot(-122, -478), TrailKnot(-150, -500),
                                    TrailKnot(-158, -560), TrailKnot(-156, -700), TrailKnot(-152, -860),
                                    TrailKnot(-150, -1010), TrailKnot(-138, -1060), TrailKnot(-100, -1078),
                                    TrailKnot(-55, -1088), TrailKnot(-20, -1095)],
                            width: 11, from: "ridgeline", into: "home")
        let home = TrailSpec(id: "home", name: "Home Run", kind: .run,
                             knots: [TrailKnot(0, -930), TrailKnot(4, -1000), TrailKnot(-8, -1100),
                                     TrailKnot(-40, -1220), TrailKnot(-20, -1350), TrailKnot(25, -1470),
                                     TrailKnot(20, -1600), TrailKnot(0, -1745)],
                             width: 40)

        // ---------------- Natural terrain
        var m = MountainSpec(seed: 7)
        m.undulation = NoiseLayer(amplitude: 3.0, wavelength: 150, octaves: 3)
        m.roughness = NoiseLayer(amplitude: 0.45, wavelength: 12, octaves: 2)
        m.zones = [
            // Wild, lumpy off-piste on the far left and right.
            TerrainZone(x: -160, z: -800, radiusX: 40, radiusZ: 500, falloff: 50, undulation: 1.8, roughness: 2.0),
            TerrainZone(x: 160, z: -900, radiusX: 40, radiusZ: 600, falloff: 50, undulation: 1.8, roughness: 2.0),
            // Smooth meadow under the park trail.
            TerrainZone(x: 90, z: -650, radiusX: 40, radiusZ: 200, falloff: 60, undulation: 0.5, roughness: 0.4),
        ]
        m.landforms = [
            // The ridge the Ridgeline trail is named after, splitting the two trails.
            .ridge(path: [LinePoint(x: 20, z: -330), LinePoint(x: 10, z: -560), LinePoint(x: 5, z: -820)], height: 9, width: 55),
            // A natural drainage off-piste on the right.
            .valley(path: [LinePoint(x: 140, z: -380), LinePoint(x: 150, z: -700), LinePoint(x: 135, z: -1000)],
                    depth: 6, width: 22),
            // Rolls across the Home Run: a gentle one and a proper rollover.
            .roll(path: [LinePoint(x: -120, z: -1180), LinePoint(x: 60, z: -1170)], height: 2.5, up: 40, down: 25),
            .roll(path: [LinePoint(x: -90, z: -1400), LinePoint(x: 100, z: -1420)], height: 3.0, up: 45, down: 22),
            // Knolls and a bowl off-piste.
            .knoll(x: -60, z: -150, radius: 25, height: 4),
            .knoll(x: 70, z: -130, radius: 30, height: 5),
            .knoll(x: -110, z: -1300, radius: 30, height: 5),
            .bowl(x: 110, z: -1280, radiusX: 45, radiusZ: 55, depth: 7),
            // The summit's fall line leans toward +x.
            .tilt(minX: -170, maxX: 170, minZ: -260, maxZ: 40, degrees: 4, blend: 120),
        ]
        m.trails = [summit, ridge, meadow, cat, home]
        m.trees = [
            TreeZone(x: 0, z: -620, radiusX: 45, radiusZ: 230, spacing: 9),
            TreeZone(x: -125, z: -780, radiusX: 22, radiusZ: 260, spacing: 8),
            TreeZone(x: 150, z: -700, radiusX: 25, radiusZ: 420, spacing: 9),
            TreeZone(x: -80, z: -1000, radiusX: 45, radiusZ: 60, spacing: 9),
            TreeZone(x: -120, z: -1450, radiusX: 45, radiusZ: 200, spacing: 10),
            TreeZone(x: 120, z: -1500, radiusX: 45, radiusZ: 200, spacing: 10),
            TreeZone(x: -60, z: -60, radiusX: 60, radiusZ: 60, spacing: 11),
            TreeZone(x: 80, z: -60, radiusX: 60, radiusZ: 60, spacing: 11),
        ]

        // ---------------- Features (trail-relative)
        var f: [FeatureSpec] = []
        func add(_ id: String, _ name: String, _ on: TrailRef, _ shape: FeatureShape, _ routes: [String],
                 speed: Double? = nil) {
            f.append(FeatureSpec(id: id, name: name, on: on, shape: shape, routes: routes, entrySpeed: speed))
        }
        func rail(_ id: String, _ name: String, _ on: TrailRef, _ shape: RailShape, style: RailStyle = .rail,
                  height: Double = 0.6, routes: [String]) {
            add(id, name, on, .rail(RailParams(shape: shape, style: style, height: height)), routes, speed: 18)
        }

        add("s-rollers", "Summit Rollers", TrailRef("summit", at: 110),
            .rollers(RollerParams(count: 4, amplitude: 0.9, wavelength: 16, halfWidth: 7)), ["meadow", "ridge"], speed: 18)

        // Meadow Park: the jump line — a set of three tables on the straight —
        // with a jib line beside it.
        add("m-t1", "Table 1", TrailRef("meadow", at: 280, offset: -8),
            .tableCustom(TableParams(ramp: 6, lip: 1.5, width: 9, deck: 24, drop: 3.5, speed: 24)), ["meadow"])
        add("m-t2", "Table 2", TrailRef("meadow", at: 372, offset: -8),
            .tableCustom(TableParams(ramp: 7, lip: 1.9, width: 9, deck: 28, drop: 4.5, speed: 25)), ["meadow"])
        add("m-t3", "Table 3", TrailRef("meadow", at: 470, offset: -8), .table(.l), ["meadow"])
        rail("m-box", "Flat Box", TrailRef("meadow", at: 290, offset: 12), .straight(length: 10), style: .box,
             height: 0.45, routes: ["meadow-jib"])
        rail("m-down", "Down Rail", TrailRef("meadow", at: 360, offset: 12), .down(length: 11, drop: 0.8), height: 1.1,
             routes: ["meadow-jib"])
        rail("m-kink", "Kinked Rail", TrailRef("meadow", at: 440, offset: 12), .kinked(flat: 6, down: 6, drop: 0.5),
             height: 0.7, routes: ["meadow-jib"])

        // Ridgeline: steeper, natural hits.
        add("r-hip", "Ridge Hip", TrailRef("ridgeline", at: 230, offset: 6, yaw: -22),
            .hip(KickerParams(ramp: 5, lip: 1.3, width: 8, speed: 23)), ["ridge"])
        add("r-kicker", "Ridge Kicker", TrailRef("ridgeline", at: 420),
            .kicker(KickerParams(ramp: 5, lip: 1.3, width: 8, speed: 23)), ["ridge"])
        rail("r-rail", "Ridge Rail", TrailRef("ridgeline", at: 520, offset: -5), .straight(length: 12), routes: ["ridge"])

        // Cat track: a box on the long traverse.
        rail("c-box", "Cat Box", TrailRef("cattrack", at: 300), .straight(length: 8), style: .box, height: 0.4,
             routes: ["cat"])

        // Home Run.
        add("h-kicker", "Home Kicker", TrailRef("home", at: 150, offset: 6),
            .kicker(KickerParams(ramp: 5, lip: 1.3, width: 8, speed: 24)), ["meadow", "ridge", "cat"])
        add("h-table", "Home Table", TrailRef("home", at: 600),
            .table(.m), ["meadow", "ridge", "cat"])

        let routes = [
            Route(id: "meadow", name: "Meadow Park", color: RGBColor(0.35, 0.8, 1.0),
                  features: ["s-rollers", "m-t1", "m-t2", "m-t3", "h-kicker", "h-table"],
                  trails: ["summit", "meadow", "home"]),
            Route(id: "meadow-jib", name: "Meadow Jibs", color: RGBColor(1.0, 0.55, 0.2),
                  features: ["m-box", "m-down", "m-kink"], trails: ["summit", "meadow", "home"]),
            Route(id: "ridge", name: "Ridgeline", color: RGBColor(1.0, 0.3, 0.45),
                  features: ["s-rollers", "r-hip", "r-kicker", "r-rail", "h-kicker", "h-table"],
                  trails: ["summit", "ridgeline", "home"]),
            Route(id: "cat", name: "Cat Track", color: RGBColor(0.6, 0.95, 0.4),
                  features: ["c-box", "h-kicker", "h-table"], trails: ["summit", "ridgeline", "cattrack", "home"]),
        ]

        return ParkSpec(name: "Test Mountain", halfWidth: 175, startZ: 0, finishZ: -1745,
                        pitch: [PitchKnot(z: 0, degrees: 13), PitchKnot(z: -200, degrees: 16),
                                PitchKnot(z: -420, degrees: 21), PitchKnot(z: -600, degrees: 18),
                                PitchKnot(z: -800, degrees: 12), PitchKnot(z: -1000, degrees: 10),
                                PitchKnot(z: -1150, degrees: 17), PitchKnot(z: -1350, degrees: 20),
                                PitchKnot(z: -1550, degrees: 14), PitchKnot(z: -1745, degrees: 9)],
                        features: f, props: [], routes: routes, mountain: m)
    }
}

extension Course {
    static let testMountain = Course(spec: .testMountain)
}
