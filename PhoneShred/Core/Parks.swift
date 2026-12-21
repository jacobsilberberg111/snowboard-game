import Foundation

// Park specs. `Course.standard` = Starfall Basin (Park_Starfall.swift);
// `Course.auroraPeak` = the previous park; `Course.testPark` = one of every
// feature type.

extension ParkSpec {
    // MARK: Aurora Peak (ported 1:1 from the original builder)

    /// The big park: three lines that weave and cross down a ~1.35 km run.
    ///
    ///   JUMP:     small -> medium table, step-up / step-down, big table, gap jump, medium table
    ///   JIB:      box, flat / down / kinked rails, down box, rail garden, long box
    ///   FREERIDE: rollers, hips, banked turns, a side hit
    ///   FINALE:   every line converges on the mega table, then the finish corral
    static var auroraPeak: ParkSpec {
        let L = -22.0, C = 0.0, R = 22.0
        var f: [FeatureSpec] = []
        var n = 0
        func id(_ s: String) -> String { n += 1; return "\(s)-\(n)" }
        func table(_ name: String, _ line: String, x: Double, z: Double, _ p: TableParams) {
            f.append(FeatureSpec(id: id(line), name: name, x: x, z: z, shape: .tableCustom(p), routes: [line]))
        }
        func rail(_ name: String, x: Double, knots: [(Double, Double)], box: Bool = false, width: Double? = nil) {
            let z0 = knots[0].0
            let prof = knots.map { LinePoint(x: (z0 - $0.0) * ParkBuilder.railLengthScale, z: $0.1) }
            let w = width.map { $0 * 1.3 } ?? (box ? 1.1 : 0.18)
            f.append(FeatureSpec(id: id("jib"), name: name, x: x, z: z0,
                                 shape: .rail(RailParams(shape: .profile(prof), style: box ? .box : .rail, width: w)),
                                 routes: ["jib"]))
        }
        func hip(_ name: String, x: Double, z: Double, yaw: Double, ramp: Double, lip: Double, width: Double, speed: Double) {
            f.append(FeatureSpec(id: id("freeride"), name: name, x: x, z: z, yaw: deg(yaw),
                                 shape: .hip(KickerParams(ramp: ramp, lip: lip, width: width, speed: speed)),
                                 routes: ["freeride"]))
        }
        func rollers(_ name: String, x: Double, z: Double, count: Int, amp: Double, wl: Double, hw: Double, speed: Double) {
            f.append(FeatureSpec(id: id("freeride"), name: name, x: x, z: z,
                                 shape: .rollers(RollerParams(count: count, amplitude: amp, wavelength: wl, halfWidth: hw)),
                                 routes: ["freeride"], entrySpeed: speed))
        }
        func berm(_ name: String, side: Double, innerX: Double, zTop: Double, length: Double, height: Double, speed: Double) {
            f.append(FeatureSpec(id: id("freeride"), name: name, x: innerX, z: zTop,
                                 shape: .legacyBerm(side: side, length: length, height: height),
                                 routes: ["freeride"], entrySpeed: speed))
        }

        // ---------------- Section 1 (z 0 ... -320): JIB left, JUMP centre, FREERIDE right
        table("Small Table", "jump", x: C, z: -110, TableParams(ramp: 6, lip: 1.4, width: 8, deck: 24, drop: 3.5, speed: 25))
        table("Medium Table", "jump", x: C, z: -235, TableParams(ramp: 7.5, lip: 2.0, width: 9, deck: 32, drop: 5.0, speed: 26))

        rail("Flat Box", x: L, knots: [(-60, 0.45), (-78, 0.45)], box: true)
        rail("Flat Rail", x: L, knots: [(-115, 0.6), (-137, 0.6)])
        rail("Down Box", x: L, knots: [(-170, 0.55), (-190, 0.3)], box: true)
        rail("Down Rail", x: L, knots: [(-225, 1.1), (-245, 0.35)])
        rail("Kinked Rail", x: L, knots: [(-280, 0.7), (-291, 0.7), (-310, 0.25)])

        rollers("Rollers", x: R, z: -55, count: 5, amp: 1.1, wl: 16, hw: 6, speed: 22)
        hip("Hip", x: R - 5, z: -180, yaw: 0.4, ramp: 5, lip: 1.3, width: 8, speed: 25)
        hip("Hip", x: R + 6, z: -255, yaw: -0.4, ramp: 5, lip: 1.3, width: 8, speed: 25)

        // ---------------- Section 2 (-390 ... -675): FREERIDE left, JIB centre, JUMP right
        f.append(FeatureSpec(id: id("jump"), name: "Step-Up", x: R, z: -405,
                             shape: .stepUp(StepUpParams(width: 9, ramp1: 6, lip1: 1.5, faceDist: 10, deckH: 2.6, deckLen: 40,
                                                         ramp2: 5, lip2: 1.0, knuckleDist: 25, drop: 3.5, speed1: 26, speed2: 25)),
                             routes: ["jump"]))
        table("Big Table", "jump", x: R, z: -560, TableParams(ramp: 8, lip: 2.4, width: 9, deck: 33, drop: 5.5, speed: 27))

        rail("Garden Rail", x: C - 3, knots: [(-405, 0.55), (-423, 0.55)])
        rail("Garden Box", x: C + 3, knots: [(-405, 0.45), (-423, 0.45)], box: true)
        rail("Long Box", x: C, knots: [(-460, 0.5), (-495, 0.5)], box: true, width: 0.9)
        rail("Down Rail", x: C, knots: [(-540, 1.1), (-560, 0.35)])
        rail("Kinked Rail", x: C, knots: [(-600, 0.65), (-612, 0.65), (-634, 0.2)])

        berm("Banked Turn", side: -1, innerX: -27, zTop: -395, length: 70, height: 3.2, speed: 24)
        hip("Side Hit", x: L - 4, z: -500, yaw: 0.4, ramp: 4.5, lip: 1.1, width: 7, speed: 25)
        rollers("Rollers", x: L, z: -545, count: 5, amp: 1.2, wl: 16, hw: 6, speed: 25)
        hip("Hip", x: L + 5, z: -645, yaw: -0.4, ramp: 5, lip: 1.3, width: 8, speed: 25)

        // ---------------- Section 3 (-750 ... -1050): JIB left, JUMP centre, FREERIDE right
        f.append(FeatureSpec(id: id("jump"), name: "Gap Jump", x: C, z: -790,
                             shape: .gap(GapParams(ramp: 8, lip: 2.4, width: 9, knuckleDist: 33, knuckleH: 2.05, drop: 5.5, speed: 27)),
                             routes: ["jump"]))
        table("Medium Table", "jump", x: C, z: -975, TableParams(ramp: 7.5, lip: 2.0, width: 9, deck: 32, drop: 5.0, speed: 26))

        rail("Kinked Rail", x: L, knots: [(-790, 1.0), (-805, 0.45), (-820, 0.45)])
        rail("Down-Flat-Down", x: L, knots: [(-860, 1.0), (-870, 0.65), (-880, 0.65), (-890, 0.3)])
        rail("Long Rail", x: L, knots: [(-925, 0.6), (-953, 0.6)])
        rail("Down Rail", x: L, knots: [(-990, 1.1), (-1010, 0.35)])

        rollers("Big Rollers", x: R, z: -785, count: 6, amp: 1.5, wl: 18, hw: 6, speed: 25)
        berm("Banked Turn", side: 1, innerX: 27, zTop: -915, length: 70, height: 3.2, speed: 25)
        hip("Hip", x: R - 5, z: -1020, yaw: 0.4, ramp: 5, lip: 1.4, width: 8, speed: 26)

        // ---------------- Finale (-1050 ...): every line converges on the mega table
        table("Mega Table", "finale", x: C, z: -1150, TableParams(ramp: 9.5, lip: 3.2, width: 12, deck: 33, drop: 7.0, speed: 28))

        func ids(_ r: String) -> [String] { f.filter { $0.routes.contains(r) }.sorted { $0.z > $1.z }.map(\.id) }
        let routes = [
            Route(id: "jump", name: "Jump Line", color: RGBColor(1.0, 0.52, 0.12), features: ids("jump"), path: [
                LinePoint(x: C, z: 0), LinePoint(x: C, z: -320), LinePoint(x: R, z: -390),
                LinePoint(x: R, z: -715), LinePoint(x: C, z: -762), LinePoint(x: C, z: -1500),
            ]),
            Route(id: "jib", name: "Jib Line", color: RGBColor(0.70, 0.36, 1.0), features: ids("jib"), path: [
                LinePoint(x: C, z: 0), LinePoint(x: L, z: -40), LinePoint(x: L, z: -320), LinePoint(x: C, z: -390),
                LinePoint(x: C, z: -680), LinePoint(x: L, z: -750), LinePoint(x: L, z: -1030),
                LinePoint(x: C, z: -1105), LinePoint(x: C, z: -1500),
            ]),
            Route(id: "freeride", name: "Freeride", color: RGBColor(0.22, 0.86, 0.48), features: ids("freeride"), path: [
                LinePoint(x: C, z: 0), LinePoint(x: R, z: -40), LinePoint(x: R, z: -320), LinePoint(x: L, z: -390),
                LinePoint(x: L, z: -680), LinePoint(x: R, z: -750), LinePoint(x: R, z: -1060),
                LinePoint(x: C, z: -1115), LinePoint(x: C, z: -1500),
            ]),
            Route(id: "finale", name: "Finale", color: RGBColor(1.0, 0.82, 0.2), features: ids("finale")),
        ]
        return ParkSpec(name: "Aurora Peak Park", halfWidth: 36, startZ: 0, finishZ: -1350, features: f, routes: routes)
    }

    // MARK: Test park (one of every feature type)

    /// A compact park with one of every primitive, on varied pitch: cruisy 15°
    /// (tables, kickers, a rail garden of every rail style, rollers, moguls,
    /// banks), an 18° halfpipe section, a 26° steep (cliff, pillows, gully), 7°
    /// flats (spine, ball, bowl, quarterpipe, wallride, berm) and a 15° finale
    /// (step-up, gap, XL table, step-down, mega table). Used by the physics tests
    /// and as a layout reference.
    static var testPark: ParkSpec {
        var f: [FeatureSpec] = []
        func add(_ id: String, _ name: String, x: Double, z: Double, yaw: Double = 0, _ shape: FeatureShape,
                 _ routes: [String], speed: Double? = nil) {
            f.append(FeatureSpec(id: id, name: name, x: x, z: z, yaw: yaw, shape: shape, routes: routes, entrySpeed: speed))
        }
        func rail(_ id: String, _ name: String, x: Double, z: Double, yaw: Double = 0, _ shape: RailShape,
                  style: RailStyle = .rail, height: Double = 0.6, width: Double? = nil) {
            add(id, name, x: x, z: z, yaw: yaw, .rail(RailParams(shape: shape, style: style, height: height, width: width)),
                ["jibs"], speed: 18)
        }

        // ---- A: 15°, z -40 ... -330
        add("a-small", "Small Table", x: -18, z: -60, .table(.s), ["jumps"])
        add("a-big", "Big Table", x: -18, z: -150, .table(.l), ["jumps"])
        add("a-kicker", "Kicker", x: -18, z: -262, .kicker(KickerParams(ramp: 5, lip: 1.3, width: 7, speed: 22)), ["jumps"])
        add("a-hip", "Hip", x: -12, z: -300, yaw: -24, .hip(KickerParams(ramp: 5, lip: 1.3, width: 7, speed: 22)), ["jumps"])

        add("a-rollers", "Rollers", x: 0, z: -50, .rollers(RollerParams(count: 4, amplitude: 1.0, wavelength: 15, halfWidth: 5)),
            ["freeride"], speed: 20)
        add("a-moguls", "Mogul Field", x: 0, z: -125, .moguls(MogulParams(length: 45, width: 14, amplitude: 0.6, spacing: 5.5)),
            ["freeride"])
        add("a-bank", "Bank", x: -6, z: -205, yaw: 70, .bank(.bank), ["transitions"])
        add("a-sidehit", "Side Hit", x: 3, z: -245, yaw: -70, .sideHit(.sideHit), ["transitions"])

        // Rail garden: 16+ m from one rail's end to the next one's start, so a
        // rider leaving a rail at ~25 m/s is back on the snow before the next.
        rail("r-box", "Flat Box", x: 18, z: -45, .straight(length: 10), style: .box, height: 0.45)
        rail("r-flat", "Flat Rail", x: 18, z: -72, .straight(length: 12))
        rail("r-down", "Down Rail", x: 18, z: -100, .down(length: 11, drop: 0.8), height: 1.1)
        rail("r-kink", "Kinked Rail", x: 18, z: -128, .kinked(flat: 6, down: 6, drop: 0.5), height: 0.7)
        rail("r-dfd", "Down-Flat-Down", x: 18, z: -157, .downFlatDown(down1: 4, flat: 3, down2: 4, drop1: 0.35, drop2: 0.35), height: 1.0)
        rail("r-rainbow", "Rainbow Rail", x: 18, z: -185, .rainbow(length: 10, rise: 0.8), height: 0.4)
        rail("r-c", "C-Rail", x: 13, z: -212, .cRail(radius: 14, degrees: 40, drop: 0.3))
        rail("r-s", "S-Rail", x: 18, z: -239, .sRail(radius: 12, degrees: 25, drop: 0.3))
        rail("r-ledge", "Ledge", x: 18, z: -267, .straight(length: 8), style: .ledge, height: 0.5)
        add("a-ditch", "Ditch", x: 6, z: -322, yaw: 90, .gully(GullyParams(length: 26, width: 7, depth: 1.8, meander: 0,
                                                                          meanderLength: 0, fade: 5)), ["jibs"])
        rail("r-gap", "Gap Rail", x: 18, z: -312, .gapRail(length: 20), height: 0.7)

        // ---- B: 18°, the halfpipe (z -375 ... -525)
        add("b-pipe", "Superpipe", x: 0, z: -375,
            .halfpipe(HalfpipeParams(length: 150, floorWidth: 12, wallHeight: 4.5, lipAngle: 83, vert: 0.35, entry: 20, exit: 28)),
            ["transitions"])
        // Side jibs on the pipe's right deck.
        rail("r-tube", "Tube", x: 22, z: -405, .straight(length: 12), style: .tube, height: 0.6)
        rail("r-log", "Log", x: 22, z: -438, .straight(length: 10), style: .log, height: 0.45)
        rail("r-pole", "Pole Jam", x: 22, z: -470, .poleJam(length: 6, endHeight: 1.0), style: .poleJam)
        rail("b-longbox", "Long Box", x: 22, z: -495, .straight(length: 14), style: .box, height: 0.5, width: 0.9)

        // ---- C: 26° steeps (z -610 ... -800)
        add("c-cliff", "Cliff Drop", x: -19, z: -625,
            .cliff(CliffParams(width: 10, drop: 3.5, faceAngle: 72, landingDrop: 3, landingLength: 16, recoverySlope: 0.2, skirt: 9)),
            ["freeride"])
        add("c-pillows", "Pillow Line", x: 19, z: -630,
            .pillows(PillowParams(count: 4, spacing: 9, stepDrop: 1.4, bump: 0.8, width: 10, skirt: 7, recoverySlope: 0.2)),
            ["freeride"])
        add("c-gully", "Gully", x: 0, z: -722,
            .gully(GullyParams(length: 92, width: 14, depth: 3, meander: 3, meanderLength: 46, fade: 14)), ["freeride"])

        // ---- D: 7° flats (z -850 ... -1060)
        add("d-spine", "Spine", x: 16, z: -872, .spine(SpineParams(length: 18, height: 2.4, lipAngle: 60, endFade: 4)),
            ["transitions"])
        add("d-ball", "Ball", x: 16, z: -902, .ball(BallParams(radius: 6, height: 3.5, fillet: 3)), ["transitions"])
        add("d-bowl", "Bowl", x: -19, z: -905, .bowl(BowlParams()), ["transitions"])
        add("d-qp", "Quarterpipe", x: 22, z: -960, yaw: 90, .quarterpipe(.quarterpipe), ["transitions"])
        add("d-wallride", "Wallride", x: -24, z: -985, yaw: -90, .wallride(.wallride), ["transitions"])
        add("d-berm", "Berm", x: 16, z: -1015, yaw: 90, .berm(.berm), ["transitions"])

        // ---- E: 15° finale (z -1110 ...)
        add("e-stepup", "Step-Up", x: -18, z: -1120, .stepUp(StepUpParams()), ["jumps"])
        add("e-gap", "Gap Jump", x: 18, z: -1120, .gap(GapParams()), ["jumps"])
        rail("e-bigdown", "Big Down Rail", x: 0, z: -1150, .down(length: 24, drop: 2.0), height: 1.6)
        add("e-xl", "XL Table", x: 18, z: -1240, .table(.xl), ["jumps"])
        add("e-stepdown", "Step-Down", x: -18, z: -1255, .stepDown(StepDownParams()), ["jumps"])
        add("e-mega", "Mega Table", x: 0, z: -1365, .table(.xxl), ["jumps", "jibs", "transitions", "freeride"])

        let pitch = [
            PitchKnot(z: -330, degrees: 15), PitchKnot(z: -362, degrees: 18),
            PitchKnot(z: -560, degrees: 18), PitchKnot(z: -612, degrees: 26),
            PitchKnot(z: -800, degrees: 26), PitchKnot(z: -850, degrees: 7),
            PitchKnot(z: -1060, degrees: 7), PitchKnot(z: -1112, degrees: 15),
        ]
        func ids(_ r: String) -> [String] { f.filter { $0.routes.contains(r) }.sorted { $0.z > $1.z }.map(\.id) }
        // Jumps and jibs share the open corridor down the middle of the steeps and
        // flats (x -3...3 is kept clear from z -600 to -1080).
        let routes = [
            Route(id: "jumps", name: "Jumps", color: RGBColor(1.0, 0.52, 0.12), features: ids("jumps"), path: [
                LinePoint(x: -18, z: 0), LinePoint(x: -18, z: -335), LinePoint(x: -22, z: -365), LinePoint(x: -22, z: -560),
                LinePoint(x: 0, z: -600), LinePoint(x: 0, z: -1075), LinePoint(x: -18, z: -1105), LinePoint(x: -18, z: -1345),
                LinePoint(x: 0, z: -1360), LinePoint(x: 0, z: -1500),
            ]),
            Route(id: "jibs", name: "Jibs", color: RGBColor(0.70, 0.36, 1.0), features: ids("jibs"), path: [
                LinePoint(x: 18, z: 0), LinePoint(x: 18, z: -340), LinePoint(x: 22, z: -370), LinePoint(x: 22, z: -560),
                LinePoint(x: 0, z: -600), LinePoint(x: 0, z: -1500),
            ]),
            Route(id: "transitions", name: "Transitions", color: RGBColor(0.2, 0.75, 1.0), features: ids("transitions")),
            Route(id: "freeride", name: "Freeride", color: RGBColor(0.22, 0.86, 0.48), features: ids("freeride")),
        ]
        var props: [Prop] = [Prop(kind: .bannerArch, x: 0, z: -8, text: "TEST PARK")]
        for z in stride(from: -20.0, through: -1460, by: -45) {
            props.append(Prop(kind: .pine, x: -40, z: z, scale: 1.1))
            props.append(Prop(kind: .pineCluster, x: 41, z: z - 20, scale: 1.0))
        }
        for s in f where !s.name.isEmpty {
            props.append(Prop(kind: .sign, x: s.x > 0 ? s.x - 6 : s.x + 6, z: s.z + 8, text: s.name))
        }
        return ParkSpec(name: "Test Park", halfWidth: 36, startZ: 0, finishZ: -1480, pitch: pitch,
                        features: f, props: props, routes: routes)
    }
}
