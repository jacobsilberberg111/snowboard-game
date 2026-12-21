import Foundation

// Starfall Basin: the shipping park (`Course.standard`). An original, 2.5 km,
// 180 m wide resort park: nine named routes that fan out from the start gate,
// cross and merge at six junctions and converge on a row of finale tables.
//
//   z      pitch  section                 what's there
//   0       10°   Start plaza             gate, banners for every route
//   -100    14°   A  Sunrise Terraces     warm-up jumps, rail line, two jib gardens, rollers, moguls, tree run
//   -510    17°   B  Superpipe Gulch      superpipe + deck rails, mini pipe, creek gully, gap jump, moguls
//   -812    22°   C  The Steeps           cliff bands, pillow stacks, snake gully, steep rails, mogul runs
//   -1082    7°   D  Transition Yard      bowl, twin quarters, spines, wallrides, weird rails, the Marble Yard
//                                         ball pit, pump track; mid-mountain plaza (hut, DJ stage)
//   -1530   15°   E  Big Air Boulevard    step-up / gap / XL line, medium tables, the Ironworks rails,
//                                         banked slalom, hidden gully, moguls, side hits
//   -2078   20°   F  The Plunge           thunder gully, big cliffs, pillows, steep handrails, bank street
//   -2298   13°   G  Grand Finale         four finale tables side by side, finish corral
//
// Lanes (x) per section are in `lanes` below; every route's path follows them,
// switching lanes only inside the feature-free junction bands where the pitch
// changes. See docs/PARK_AUTHORING.md for the primitives and sizing rules.

extension ParkSpec {
    /// Route ids, in the order they're listed in the UI.
    static let starfallRouteIDs = ["jump", "medium", "jib", "garden", "pipe", "flow", "freeride", "balls", "moguls"]

    static var starfallBasin: ParkSpec {
        let hw = 90.0
        var f: [FeatureSpec] = []

        // MARK: helpers
        func add(_ id: String, _ name: String, x: Double, z: Double, yaw: Double = 0, _ shape: FeatureShape,
                 _ routes: [String], speed: Double? = nil, approach: LinePoint? = nil) {
            f.append(FeatureSpec(id: id, name: name, x: x, z: z, yaw: yaw, shape: shape, routes: routes,
                                 entrySpeed: speed, approach: approach))
        }
        /// Plan length (m down the hill) of a rail shape at yaw 0.
        func railLength(_ s: RailShape) -> Double {
            switch s {
            case .straight(let l), .gapRail(let l), .down(let l, _), .rainbow(let l, _), .poleJam(let l, _): return l
            case .kinked(let a, let b, _): return a + b
            case .downFlatDown(let a, let b, let c, _, _): return a + b + c
            case .cRail(let r, let d, _): return r * sin(rad(min(abs(d), 90)))
            case .sRail(let r, let d, _): return 2 * r * sin(rad(abs(d)))
            case .profile(let k): return k.last?.x ?? 1
            case .custom(let p): return p.last?.x ?? 1
            }
        }
        func rail(_ id: String, _ name: String, x: Double, z: Double, yaw: Double = 0, _ shape: RailShape,
                  style: RailStyle = .rail, h: Double = 0.6, width: Double? = nil, _ routes: [String], speed: Double = 18) {
            add(id, name, x: x, z: z, yaw: yaw, .rail(RailParams(shape: shape, style: style, height: h, width: width, speed: speed)),
                routes, speed: speed)
        }
        struct RailItem {
            var name: String
            var shape: RailShape
            var style: RailStyle = .rail
            var h: Double = 0.6
            var width: Double? = nil
            var dx: Double = 0
        }
        /// A line of rails down a lane: each starts `gap` metres past the previous one's end.
        func railLane(_ prefix: String, x: Double, from z0: Double, gap: Double, _ routes: [String], speed: Double,
                      _ items: [RailItem]) -> Double {
            var z = z0
            for (i, it) in items.enumerated() {
                rail("\(prefix)\(i + 1)", it.name, x: x + it.dx, z: z, it.shape, style: it.style, h: it.h, width: it.width,
                     routes, speed: speed)
                z -= railLength(it.shape) + gap
            }
            return z
        }
        func R(_ name: String, _ shape: RailShape, _ style: RailStyle = .rail, h: Double = 0.6, w: Double? = nil,
               dx: Double = 0) -> RailItem {
            RailItem(name: name, shape: shape, style: style, h: h, width: w, dx: dx)
        }
        enum WallKind { case berm, quarter, bank, sideHit, wallride }
        /// A wall whose toe runs down the hill at `toeX`, rising toward +x
        /// (`side` +1) or -x (-1), from `zTop` down. The approach line rides
        /// `into` metres up its transition.
        func wall(_ id: String, _ name: String, toeX: Double, zTop: Double, side: Double, _ kind: WallKind,
                  _ p: WallParams, _ routes: [String], speed: Double, into: Double = 2.5) {
            let shape: FeatureShape
            switch kind {
            case .berm: shape = .berm(p)
            case .quarter: shape = .quarterpipe(p)
            case .bank: shape = .bank(p)
            case .sideHit: shape = .sideHit(p)
            case .wallride: shape = .wallride(p)
            }
            add(id, name, x: toeX, z: zTop - p.length / 2, yaw: side * 90, shape, routes, speed: speed,
                approach: LinePoint(x: clamp(toeX + side * into, -hw + 2.6, hw - 2.6), z: zTop + 4))
        }
        func ball(_ id: String, _ name: String, x: Double, z: Double, r: Double, h: Double, fillet: Double = 3,
                  _ routes: [String], speed: Double = 13) {
            add(id, name, x: x, z: z, .ball(BallParams(radius: r, height: h, fillet: fillet)), routes, speed: speed)
        }

        // Jump sizes beyond the presets.
        let warmUp = TableParams(ramp: 6, lip: 1.3, width: 8, deck: 16, drop: 3.0, speed: 20)
        let flatsTable = TableParams(ramp: 5, lip: 1.1, width: 7, deck: 8, drop: 2.2, speed: 15)
        let stumpKicker = KickerParams(ramp: 4, lip: 1.0, width: 6, speed: 20)
        let slalomBerm = WallParams(length: 34, height: 2.4, lipAngle: 40, vert: 0, deck: 1, back: 2.5, endFade: 8)
        let pumpBerm = WallParams(length: 28, height: 1.6, lipAngle: 35, vert: 0, deck: 1, back: 2.5, endFade: 6)
        let edgeBank = WallParams.bank
        let edgeHit = WallParams.sideHit
        let edgeWall = WallParams(length: 24, height: 3.0, lipAngle: 74, vert: 0.5, deck: 1, back: 3, endFade: 5)
        let twinQuarter = WallParams(length: 30, height: 3.2, lipAngle: 78, vert: 0.2, deck: 2, back: 3, endFade: 6)

        // ============ A: Sunrise Terraces (z -100 ... -480, 14°) ============
        // Pro jump line (x 4) and the pipe route ride the same warm-up jumps.
        add("a-p1", "Sunrise Table", x: 4, z: -110, .tableCustom(warmUp), ["jump", "pipe"])
        add("a-p2", "XL Sunrise", x: 4, z: -215, .table(.xl), ["jump", "pipe"])
        add("a-p3", "Big Hip", x: 7, z: -402, yaw: -22, .hip(KickerParams(ramp: 6, lip: 1.6, width: 9, speed: 24)),
            ["jump", "pipe"])
        // Medium jump line (x -26).
        add("a-m1", "Little Sunrise", x: -26, z: -110, .tableCustom(warmUp), ["medium"])
        add("a-m2", "Terrace Table", x: -26, z: -215, .table(.s), ["medium"])
        add("a-m3", "Lookout Table", x: -26, z: -340, .table(.s), ["medium"])
        // Ironworks rail line, part 1 (x 30).
        _ = railLane("a-j", x: 30, from: -110, gap: 17, ["jib"], speed: 22, [
            R("Entry Bar", .straight(length: 16)),
            R("Down Bar", .down(length: 16, drop: 0.8), h: 1.15),
            R("Kink It", .kinked(flat: 8, down: 10, drop: 0.8), h: 0.95),
            R("Triple Set", .downFlatDown(down1: 6, flat: 6, down2: 6, drop1: 0.4, drop2: 0.4), h: 1.15),
            R("Sunrise Rainbow", .rainbow(length: 16, rise: 0.9), h: 0.4),
            R("Crescent", .cRail(radius: 20, degrees: 28, drop: 0.3), dx: -2),
            R("Snake", .sRail(radius: 14, degrees: 22, drop: 0.3), dx: -1),
            R("Handrail", .down(length: 20, drop: 0.9), h: 1.2),
            R("Fat Tube", .straight(length: 14), .tube, h: 0.6),
            R("Mega Kink", .kinked(flat: 6, down: 12, drop: 0.85), h: 1.1),
        ])
        // Sprout Garden (beginner boxes, x 46) and the playground jibs (x 56).
        _ = railLane("a-g", x: 46, from: -112, gap: 17, ["garden"], speed: 20, [
            R("First Box", .straight(length: 10), .box, h: 0.4),
            R("Flat Ledge", .straight(length: 10), .ledge, h: 0.45),
            R("Down Box", .down(length: 12, drop: 0.45), .box, h: 0.75),
            R("Low Rail", .straight(length: 12), h: 0.45),
            R("Log Slide", .straight(length: 12), .log, h: 0.45),
            R("Bump Box", .rainbow(length: 12, rise: 0.5), .box, h: 0.4),
            R("Pole Jam", .poleJam(length: 6, endHeight: 1.0), .poleJam),
            R("Kinked Box", .kinked(flat: 6, down: 8, drop: 0.45), .box, h: 0.75),
            R("Wide Box", .straight(length: 14), .box, h: 0.45, w: 1.6),
            R("Rainbow Ledge", .rainbow(length: 12, rise: 0.6), .ledge, h: 0.35),
            R("Barrel", .straight(length: 10), .tube, h: 0.5),
            R("Down Ledge", .down(length: 14, drop: 0.45), .ledge, h: 0.8),
        ])
        _ = railLane("a-b", x: 57, from: -122, gap: 17, ["balls"], speed: 20, [
            R("Picnic Table", .straight(length: 7), .ledge, h: 0.6, w: 1.4),
            R("Mini Rainbow", .rainbow(length: 10, rise: 0.6), h: 0.4),
            R("Stubby Tube", .straight(length: 9), .tube, h: 0.5),
            R("Up Box", .profile([LinePoint(x: 0, z: 0.35), LinePoint(x: 10, z: 0.75)]), .box),
            R("Wave Rail", .profile([LinePoint(x: 0, z: 0.5), LinePoint(x: 4, z: 0.85), LinePoint(x: 8, z: 0.5),
                                     LinePoint(x: 12, z: 0.85), LinePoint(x: 16, z: 0.45)])),
            R("Log Jam", .straight(length: 12), .log, h: 0.5),
            R("Dragon Back", .rainbow(length: 14, rise: 0.8), .box, h: 0.35),
            R("Step Box", .downFlatDown(down1: 4, flat: 4, down2: 4, drop1: 0.25, drop2: 0.25), .box, h: 0.85),
            R("Lean Ledge", .straight(length: 12), .ledge, h: 0.5),
            R("Cannon", .down(length: 12, drop: 0.4), .tube, h: 0.9),
            R("Flat Bar", .straight(length: 14), h: 0.5),
        ])
        // Bump Alley (x 76): moguls between banks on the right edge.
        wall("a-u1", "Edge Bank", toeX: 83, zTop: -112, side: 1, .bank, edgeBank, ["moguls"], speed: 20)
        add("a-u2", "Bump Alley", x: 76, z: -150, .moguls(MogulParams(length: 60, width: 14, amplitude: 0.6, spacing: 5.5)),
            ["moguls"], speed: 18)
        wall("a-u3", "Edge Bank", toeX: 83, zTop: -222, side: 1, .bank, edgeBank, ["moguls"], speed: 20)
        add("a-u4", "Bump Alley II", x: 76, z: -260, .moguls(MogulParams(length: 60, width: 14, amplitude: 0.65, spacing: 5.5)),
            ["moguls"], speed: 18)
        wall("a-u5", "Edge Wallride", toeX: 83, zTop: -334, side: 1, .wallride, edgeWall, ["moguls"], speed: 18, into: 2)
        add("a-u6", "Bump Alley III", x: 76, z: -372, .moguls(MogulParams(length: 60, width: 14, amplitude: 0.7, spacing: 5.0)),
            ["moguls"], speed: 18)
        wall("a-u7", "Edge Hit", toeX: 83, zTop: -446, side: 1, .sideHit, edgeHit, ["moguls"], speed: 20, into: 2)
        // Ribbon Flow (x -52): rollers, hips, a whale back.
        add("a-f1", "Ribbon Rollers", x: -52, z: -110, .rollers(RollerParams(count: 5, amplitude: 1.1, wavelength: 16, halfWidth: 6)),
            ["flow"], speed: 20)
        add("a-f2", "Flow Hip", x: -54, z: -212, yaw: 20, .hip(KickerParams(ramp: 5, lip: 1.2, width: 7, speed: 22)), ["flow"])
        add("a-f3", "Whale Back", x: -52, z: -262, .ball(BallParams(radius: 9, height: 1.8, fillet: 4)), ["flow"], speed: 20)
        add("a-f4", "Rollercoaster", x: -52, z: -292, .rollers(RollerParams(count: 4, amplitude: 1.2, wavelength: 18, halfWidth: 6)),
            ["flow"], speed: 22)
        add("a-f5", "Flow Hip", x: -50, z: -385, yaw: -20, .hip(KickerParams(ramp: 5, lip: 1.2, width: 7, speed: 22)), ["flow"])
        add("a-f6", "Whale Back", x: -52, z: -432, .ball(BallParams(radius: 9, height: 1.8, fillet: 4)), ["flow"], speed: 20)
        // Wildwood (x -76): a tree run with logs, stumps, an edge hit and a little drop.
        add("a-w1", "Timber Rollers", x: -76, z: -112, .rollers(RollerParams(count: 4, amplitude: 1.0, wavelength: 15, halfWidth: 5)),
            ["freeride"], speed: 20)
        rail("a-w2", "Fallen Log", x: -76, z: -192, .straight(length: 12), style: .log, h: 0.5, ["freeride"], speed: 20)
        add("a-w3", "Stump Kicker", x: -76, z: -222, .kicker(stumpKicker), ["freeride"], speed: 20)
        wall("a-w4", "Tree Hit", toeX: -83, zTop: -272, side: -1, .sideHit, edgeHit, ["freeride"], speed: 20, into: 2)
        add("a-w5", "Root Drop", x: -76, z: -305,
            .cliff(CliffParams(width: 8, drop: 2.2, faceAngle: 68, landingDrop: 2.4, landingLength: 14, recoverySlope: 0.15, skirt: 6)),
            ["freeride"], speed: 18)
        rail("a-w6", "Fallen Spruce", x: -74, z: -380, .straight(length: 14), style: .log, h: 0.55, ["freeride"], speed: 20)
        wall("a-w7", "Tree Hit", toeX: -83, zTop: -418, side: -1, .sideHit, edgeHit, ["freeride"], speed: 20, into: 2)
        add("a-w8", "Stump Kicker", x: -76, z: -452, .kicker(stumpKicker), ["freeride"], speed: 20)

        // ============ B: Superpipe Gulch (z -510 ... -770, 17°) ============
        add("b-pipe", "Starfall Superpipe", x: 0, z: -515,
            .halfpipe(HalfpipeParams(length: 200, floorWidth: 14, wallHeight: 4.8, lipAngle: 83, vert: 0.35, entry: 22, exit: 30)),
            ["pipe"], speed: 18)
        _ = railLane("b-j", x: 17, from: -515, gap: 18, ["jib"], speed: 24, [
            R("Deck Tube", .straight(length: 16), .tube, h: 0.6),
            R("Deck Down", .down(length: 18, drop: 0.9), h: 1.15),
            R("Coping Rail", .straight(length: 20), h: 0.55),
            R("Deck Kink", .kinked(flat: 8, down: 10, drop: 0.8), h: 1.0),
            R("Deck Ledge", .straight(length: 16), .ledge, h: 0.5),
            R("Gulch Rainbow", .rainbow(length: 16, rise: 0.9), h: 0.4),
            R("Deck Closer", .down(length: 16, drop: 0.7), h: 1.0),
        ])
        add("b-p1", "Gulch Gap", x: 36, z: -515, .gap(GapParams()), ["jump"])
        add("b-p2", "Gulch Hip", x: 33, z: -690, yaw: 22, .hip(KickerParams(ramp: 6, lip: 1.5, width: 9, speed: 25)), ["jump"])
        add("b-p3", "Gulch Hip", x: 40, z: -735, yaw: -22, .hip(KickerParams(ramp: 6, lip: 1.5, width: 9, speed: 25)), ["jump"])
        add("b-m1", "Gulch Table", x: -28, z: -515, .table(.s), ["medium"])
        add("b-m2", "Pine Table", x: -28, z: -640, .table(.s), ["medium"])
        add("b-mini", "Mini Pipe", x: 63, z: -518,
            .halfpipe(HalfpipeParams(length: 160, floorWidth: 9, wallHeight: 2.8, lipAngle: 78, vert: 0.2, entry: 16, exit: 22)),
            ["garden", "balls"], speed: 15)
        _ = railLane("b-g", x: 63, from: -694, gap: 16, ["garden", "balls"], speed: 22, [
            R("Exit Box", .straight(length: 12), .box, h: 0.45),
            R("Exit Ledge", .down(length: 12, drop: 0.4), .ledge, h: 0.75),
            R("Exit Log", .straight(length: 12), .log, h: 0.5),
        ])
        add("b-u1", "Gulch Bumps", x: 82, z: -518, .moguls(MogulParams(length: 80, width: 12, amplitude: 0.65, spacing: 5.5)),
            ["moguls"], speed: 18)
        add("b-u2", "Gulch Bumps II", x: 82, z: -625, .moguls(MogulParams(length: 80, width: 12, amplitude: 0.7, spacing: 5.0)),
            ["moguls"], speed: 18)
        wall("b-u3", "Gulch Bank", toeX: 83, zTop: -722, side: 1, .bank, edgeBank, ["moguls"], speed: 20)
        add("b-w1", "Creek Gully", x: -74, z: -515,
            .gully(GullyParams(length: 240, width: 16, depth: 3.2, meander: 4, meanderLength: 60, fade: 14)), ["freeride"], speed: 20)
        // Flow through the pines (x -52).
        add("b-f1", "Pine Rollers", x: -52, z: -515, .rollers(RollerParams(count: 5, amplitude: 1.2, wavelength: 18, halfWidth: 6)),
            ["flow"], speed: 22)
        add("b-f2", "Pine Hip", x: -54, z: -610, yaw: 20, .hip(KickerParams(ramp: 5, lip: 1.3, width: 7, speed: 24)), ["flow"])
        add("b-f3", "Boulder Roll", x: -52, z: -668, .ball(BallParams(radius: 9, height: 1.8, fillet: 4)), ["flow"], speed: 18)
        add("b-f4", "Pine Hip", x: -50, z: -745, yaw: -20, .hip(KickerParams(ramp: 5, lip: 1.3, width: 7, speed: 24)), ["flow"])

        // ============ C: The Steeps (z -812 ... -1030, 22°) ============
        // Cliffs: modest landing drop over a long landing and a gentle runout, so
        // they land soft (vn <= 14 m/s) at any speed up to the cap.
        add("c-w1", "Eagle Ledge", x: -72, z: -814,
            .cliff(CliffParams(width: 10, drop: 4.0, faceAngle: 72, landingDrop: 2, landingLength: 30, recoverySlope: 0.1, skirt: 9)),
            ["freeride"], speed: 20)
        add("c-w2", "Marshmallow Stack", x: -72, z: -918,
            .pillows(PillowParams(count: 3, spacing: 16, stepDrop: 1.6, bump: 0.5, width: 10, skirt: 7, recoverySlope: 0.2)),
            ["freeride"], speed: 18)
        add("c-f1", "Snake Gully", x: -36, z: -815,
            .gully(GullyParams(length: 205, width: 14, depth: 3.0, meander: 3.5, meanderLength: 55, fade: 14)), ["flow"], speed: 22)
        add("c-m1", "Pillow Talk", x: -2, z: -814,
            .pillows(PillowParams(count: 4, spacing: 14, stepDrop: 1.4, bump: 0.5, width: 10, skirt: 7, recoverySlope: 0.2)),
            ["medium", "pipe"], speed: 18)
        add("c-m2", "Shelf Drop", x: -2, z: -926,
            .cliff(CliffParams(width: 10, drop: 2.5, faceAngle: 68, landingDrop: 2, landingLength: 24, recoverySlope: 0.1, skirt: 8)),
            ["medium", "pipe"], speed: 20)
        add("c-p1", "Sky Ledge", x: 46, z: -814,
            .cliff(CliffParams(width: 10, drop: 5.0, faceAngle: 75, landingDrop: 2, landingLength: 38, recoverySlope: 0.1, skirt: 9)),
            ["jump"], speed: 20)
        add("c-p2", "Cornice", x: 46, z: -934,
            .cliff(CliffParams(width: 10, drop: 3.5, faceAngle: 72, landingDrop: 2, landingLength: 30, recoverySlope: 0.1, skirt: 9)),
            ["jump"], speed: 20)
        _ = railLane("c-j", x: 20, from: -818, gap: 20, ["jib"], speed: 24, [
            R("Steep Street", .down(length: 18, drop: 0.8), h: 1.15),
            R("Chasm Rail", .gapRail(length: 22), h: 0.8),
            R("Big Kink", .kinked(flat: 6, down: 14, drop: 0.8), h: 1.1),
            R("Plunge Rail", .down(length: 20, drop: 0.85), h: 1.15),
            R("Last Gasp", .straight(length: 18), h: 0.6),
        ])
        // The ditch under the Chasm Rail (starts at z -818 - 18 - 20 = -856).
        add("c-chasm", "Chasm", x: 15, z: -867, yaw: 90,
            .gully(GullyParams(length: 10, width: 7, depth: 1.8, meander: 0, meanderLength: 0, fade: 3)), [])
        add("c-u1", "Steep Bumps", x: 79, z: -818, .moguls(MogulParams(length: 60, width: 16, amplitude: 0.5, spacing: 6.0)),
            ["moguls", "garden", "balls"], speed: 16)
        add("c-u2", "Steep Bumps II", x: 79, z: -896, .moguls(MogulParams(length: 60, width: 16, amplitude: 0.5, spacing: 6.0)),
            ["moguls", "garden", "balls"], speed: 16)
        add("c-u3", "Steep Bumps III", x: 79, z: -972, .moguls(MogulParams(length: 55, width: 16, amplitude: 0.55, spacing: 6.0)),
            ["moguls", "garden", "balls"], speed: 16)

        // ============ D1: Transition Yard (z -1082 ... -1265, 7°) ============
        add("d-pipe1", "The Cauldron", x: 0, z: -1128,
            .bowl(BowlParams(length: 34, width: 22, depth: 3.2, lipAngle: 78, vert: 0.2, cornerRadius: 9, exit: 24)),
            ["pipe"], speed: 12)
        wall("d-pipe2", "Twin Quarter", toeX: 6, zTop: -1190, side: 1, .quarter, twinQuarter, ["pipe"], speed: 13, into: 2.2)
        wall("d-pipe3", "Twin Quarter", toeX: -6, zTop: -1225, side: -1, .quarter, twinQuarter, ["pipe"], speed: 13, into: 2.2)
        add("d-p1", "Spine Alley", x: 28, z: -1092, .spine(SpineParams(length: 18, height: 2.4, lipAngle: 60, endFade: 4)),
            ["jump"], speed: 15)
        add("d-p2", "Yard Table", x: 28, z: -1118, .tableCustom(flatsTable), ["jump"])
        add("d-p3", "Spine Alley II", x: 28, z: -1200, .spine(SpineParams(length: 18, height: 2.6, lipAngle: 60, endFade: 4)),
            ["jump"], speed: 15)
        add("d-p4", "Yard Hip", x: 26, z: -1235, yaw: 20, .hip(KickerParams(ramp: 4.5, lip: 1.1, width: 7, speed: 15)), ["jump"])
        add("d-m1", "Little Spine", x: -28, z: -1092, .spine(SpineParams(length: 18, height: 2.0, lipAngle: 56, endFade: 4)),
            ["medium"], speed: 14)
        add("d-m2", "Yard Table", x: -28, z: -1118, .tableCustom(flatsTable), ["medium"])
        add("d-m3", "Yard Hip", x: -30, z: -1200, yaw: -20, .hip(KickerParams(ramp: 4.5, lip: 1.1, width: 7, speed: 15)), ["medium"])
        add("d-m4", "Little Spine II", x: -28, z: -1240, .spine(SpineParams(length: 18, height: 2.0, lipAngle: 56, endFade: 4)),
            ["medium"], speed: 14)
        _ = railLane("d-j", x: 48, from: -1088, gap: 14, ["jib"], speed: 15, [
            R("Rainbow Bridge", .rainbow(length: 16, rise: 1.1), h: 0.4),
            R("Wave Rail", .profile([LinePoint(x: 0, z: 0.5), LinePoint(x: 4, z: 0.9), LinePoint(x: 8, z: 0.5),
                                     LinePoint(x: 12, z: 0.9), LinePoint(x: 16, z: 0.5)])),
            R("Hook", .cRail(radius: 12, degrees: -40, drop: 0.15), dx: 1.5),
            R("Snake Charmer", .sRail(radius: 10, degrees: 32, drop: 0.15), dx: -1.5),
            R("Hubba Hump", .profile([LinePoint(x: 0, z: 0.35), LinePoint(x: 5, z: 1.0), LinePoint(x: 11, z: 1.0),
                                      LinePoint(x: 16, z: 0.4)])),
            R("Launch Jam", .poleJam(length: 6, endHeight: 1.1), .poleJam),
            R("Double Kink", .profile([LinePoint(x: 0, z: 0.9), LinePoint(x: 5, z: 0.9), LinePoint(x: 9, z: 0.55),
                                       LinePoint(x: 13, z: 0.55), LinePoint(x: 17, z: 0.25)])),
        ])
        _ = railLane("d-g", x: 62, from: -1088, gap: 13, ["garden"], speed: 14, [
            R("Yard Box", .straight(length: 10), .box, h: 0.4),
            R("Dragon Box", .rainbow(length: 12, rise: 0.5), .box, h: 0.35),
            R("Butter Pad", .straight(length: 8), .box, h: 0.3, w: 2.0),
            R("Yard Ledge", .straight(length: 10), .ledge, h: 0.45),
            R("Log Roll", .straight(length: 10), .log, h: 0.45),
            R("Yard Down Box", .down(length: 12, drop: 0.35), .box, h: 0.7),
            R("Kink Box", .kinked(flat: 5, down: 7, drop: 0.35), .box, h: 0.7),
            R("Yard Rail", .straight(length: 10), h: 0.45),
        ])
        _ = railLane("d-b", x: 73, from: -1094, gap: 13, ["balls"], speed: 14, [
            R("Picnic Bench", .straight(length: 6), .ledge, h: 0.55, w: 1.4),
            R("Tire Box", .straight(length: 8), .box, h: 0.4),
            R("Tiny Rainbow", .rainbow(length: 10, rise: 0.5), h: 0.4),
            R("Bonk Jam", .poleJam(length: 5, endHeight: 0.9), .poleJam),
            R("Low Tube", .straight(length: 10), .tube, h: 0.45),
            R("Snow Ledge", .straight(length: 10), .ledge, h: 0.45),
            R("Swoop Box", .cRail(radius: 14, degrees: 25, drop: 0.1), .box, h: 0.4, dx: -1.5),
        ])
        wall("d-u1", "Bank Row", toeX: 83, zTop: -1090, side: 1, .bank, edgeBank, ["moguls"], speed: 15)
        wall("d-u2", "Bank Row", toeX: 83, zTop: -1135, side: 1, .bank, edgeBank, ["moguls"], speed: 15)
        wall("d-u3", "Bank Row", toeX: 83, zTop: -1180, side: 1, .bank, edgeBank, ["moguls"], speed: 15)
        wall("d-u4", "Yard Wallride", toeX: 83, zTop: -1225, side: 1, .wallride, edgeWall, ["moguls"], speed: 15, into: 2)
        wall("d-w1", "Tree Wall", toeX: -83, zTop: -1088, side: -1, .wallride, edgeWall, ["freeride"], speed: 15, into: 2)
        rail("d-w2", "Fallen Spruce", x: -74, z: -1132, .straight(length: 14), style: .log, h: 0.5, ["freeride"], speed: 15)
        add("d-w3", "Stump Kicker", x: -74, z: -1168, .kicker(KickerParams(ramp: 4, lip: 1.0, width: 6, speed: 15)), ["freeride"])
        wall("d-w4", "Tree Wall", toeX: -83, zTop: -1205, side: -1, .wallride, edgeWall, ["freeride"], speed: 15, into: 2)
        rail("d-w5", "Old Log", x: -74, z: -1245, .straight(length: 12), style: .log, h: 0.45, ["freeride"], speed: 15)
        add("d-f1", "Pump Track", x: -54, z: -1086, .rollers(RollerParams(count: 6, amplitude: 0.8, wavelength: 12, halfWidth: 5)),
            ["flow"], speed: 15)
        wall("d-f2", "Pump Berm", toeX: -49, zTop: -1166, side: 1, .berm, pumpBerm, ["flow"], speed: 15)
        wall("d-f3", "Pump Berm", toeX: -59, zTop: -1200, side: -1, .berm, pumpBerm, ["flow"], speed: 15)
        add("d-f4", "Pump Track II", x: -54, z: -1236, .rollers(RollerParams(count: 2, amplitude: 0.7, wavelength: 12, halfWidth: 5)),
            ["flow"], speed: 15)

        // ============ D2: Marble Yard (z -1292 ... -1428, 7°) ============
        // The ball pit: three columns of giant balls (garden x 48, balls x 66, moguls x 84).
        ball("d-bp1", "Snowball", x: 48, z: -1296, r: 5, h: 1.6, ["garden"])
        ball("d-bp2", "Snowball", x: 47, z: -1338, r: 6, h: 2.0, ["garden"])
        ball("d-bp3", "Snowball", x: 49, z: -1380, r: 5, h: 1.8, ["garden"])
        ball("d-bp4", "Snowball", x: 48, z: -1420, r: 6, h: 2.2, ["garden"])
        ball("d-bp5", "Big Marble", x: 66, z: -1298, r: 7, h: 2.8, ["balls"])
        ball("d-bp6", "Giant Marble", x: 66, z: -1340, r: 8, h: 3.6, ["balls"])
        ball("d-bp7", "Big Marble", x: 65, z: -1382, r: 7, h: 3.0, ["balls"])
        ball("d-bp8", "Moon", x: 66, z: -1422, r: 8, h: 4.0, ["balls"])
        ball("d-bp9", "Pebble", x: 82, z: -1300, r: 5, h: 1.0, fillet: 2.5, ["moguls"])
        ball("d-bp10", "Pebble", x: 82, z: -1334, r: 5, h: 1.1, fillet: 2.5, ["moguls"])
        ball("d-bp11", "Pebble", x: 82, z: -1368, r: 5, h: 1.0, fillet: 2.5, ["moguls"])
        ball("d-bp12", "Pebble", x: 82, z: -1402, r: 5, h: 1.1, fillet: 2.5, ["moguls"])
        _ = railLane("d2-j", x: 30, from: -1294, gap: 11, ["jib"], speed: 15, [
            R("Corkscrew", .sRail(radius: 12, degrees: 30, drop: 0.2), dx: -1.5),
            R("Loop Rail", .custom([Vec3(0, 0, 0.5), Vec3(4, 1.2, 0.8), Vec3(8, 2.2, 1.0), Vec3(12, 1.6, 0.8), Vec3(16, 0, 0.45)])),
            R("Stair Set", .profile([LinePoint(x: 0, z: 1.0), LinePoint(x: 4, z: 1.0), LinePoint(x: 7, z: 0.75),
                                     LinePoint(x: 11, z: 0.75), LinePoint(x: 14, z: 0.5), LinePoint(x: 18, z: 0.5)])),
            R("Big Rainbow", .rainbow(length: 18, rise: 1.3), h: 0.4),
            R("Tube Run", .straight(length: 14), .tube, h: 0.55),
            R("Wiggle", .custom([Vec3(0, 0, 0.6), Vec3(4, 0.8, 0.6), Vec3(8, 0, 0.6), Vec3(12, -0.8, 0.6), Vec3(16, 0, 0.55)])),
        ])
        add("d2-p1", "Big Spine", x: 12, z: -1300, .spine(SpineParams(length: 16, height: 2.8, lipAngle: 62, endFade: 4)),
            ["jump"], speed: 15)
        add("d2-p2", "Marble Hip", x: 12, z: -1330, yaw: 22, .hip(KickerParams(ramp: 4.5, lip: 1.2, width: 7, speed: 15)), ["jump"])
        add("d2-p3", "Yard Table", x: 12, z: -1365, .tableCustom(flatsTable), ["jump"])
        add("d2-pipe1", "Transfer Spine", x: -10, z: -1300, .spine(SpineParams(length: 16, height: 2.4, lipAngle: 60, endFade: 4)),
            ["pipe"], speed: 15)
        add("d2-pipe2", "Transfer Spine", x: -10, z: -1335, .spine(SpineParams(length: 16, height: 2.6, lipAngle: 60, endFade: 4)),
            ["pipe"], speed: 15)
        add("d2-pipe3", "Kettle Bowl", x: -10, z: -1385,
            .bowl(BowlParams(length: 20, width: 12, depth: 2.5, lipAngle: 75, vert: 0.1, cornerRadius: 5, exit: 16)),
            ["pipe"], speed: 12)
        add("d2-m1", "Yard Table", x: -30, z: -1296, .tableCustom(flatsTable), ["medium"])
        add("d2-m2", "Yard Hip", x: -32, z: -1380, yaw: -20, .hip(KickerParams(ramp: 4.5, lip: 1.1, width: 7, speed: 15)), ["medium"])
        add("d2-f1", "Pump Track III", x: -54, z: -1295, .rollers(RollerParams(count: 5, amplitude: 0.8, wavelength: 12, halfWidth: 5)),
            ["flow"], speed: 15)
        wall("d2-f2", "Pump Berm", toeX: -49, zTop: -1365, side: 1, .berm, pumpBerm, ["flow"], speed: 15)
        wall("d2-f3", "Pump Berm", toeX: -59, zTop: -1398, side: -1, .berm, pumpBerm, ["flow"], speed: 15)
        wall("d2-w1", "Tree Wall", toeX: -83, zTop: -1296, side: -1, .wallride, edgeWall, ["freeride"], speed: 15, into: 2)
        rail("d2-w2", "Log Pile", x: -76, z: -1340, .straight(length: 12), style: .log, h: 0.5, ["freeride"], speed: 15)
        add("d2-w3", "Boulder", x: -76, z: -1378, .ball(BallParams(radius: 4, height: 1.3, fillet: 2)), ["freeride"], speed: 14)
        wall("d2-w4", "Tree Wall", toeX: -83, zTop: -1398, side: -1, .wallride, edgeWall, ["freeride"], speed: 15, into: 2)

        // ============ E: Big Air Boulevard (z -1530 ... -2040, 15°) ============
        add("e-p1", "Boulevard Step-Up", x: 2, z: -1535, .stepUp(StepUpParams()), ["jump"])
        add("e-p2", "Boulevard Gap", x: 2, z: -1672, .gap(GapParams()), ["jump"])
        add("e-p3", "XL Boulevard", x: 2, z: -1842, .table(.xl), ["jump"])
        add("e-m1", "Medium Table", x: -32, z: -1535, .table(.m), ["medium", "pipe"])
        add("e-m2", "Small Table", x: -32, z: -1698, .table(.s), ["medium", "pipe"])
        add("e-m3", "Medium Table", x: -32, z: -1822, .table(.m), ["medium", "pipe"])
        add("e-m4", "Boulevard Hip", x: -30, z: -1990, yaw: 20, .hip(KickerParams(ramp: 5, lip: 1.3, width: 8, speed: 24)),
            ["medium", "pipe"])
        // Banked slalom: berms alternate on the left edge and the inner side.
        var bz = -1536.0
        for i in 0..<12 {
            let left = i % 2 == 0
            wall("e-f\(i + 1)", "Slalom Berm \(i + 1)", toeX: left ? -80 : -60, zTop: bz, side: left ? -1 : 1, .berm,
                 slalomBerm, ["flow", "freeride"], speed: 18)
            bz -= 40
        }
        _ = railLane("e-j", x: 26, from: -1535, gap: 18, ["jib"], speed: 24, [
            R("Ironworks Gate", .straight(length: 18), h: 0.6),
            R("The Ladder", .profile([LinePoint(x: 0, z: 1.1), LinePoint(x: 5, z: 1.1), LinePoint(x: 8, z: 0.85),
                                      LinePoint(x: 13, z: 0.85), LinePoint(x: 16, z: 0.6), LinePoint(x: 21, z: 0.6)])),
            R("S-Bend", .sRail(radius: 16, degrees: 24, drop: 0.3), dx: -1.5),
            R("Tightrope", .gapRail(length: 30), h: 0.65, w: 0.12),
            R("Double Barrel", .straight(length: 14), .tube, h: 0.6),
            R("C-Hook", .cRail(radius: 22, degrees: -26, drop: 0.3), dx: 2),
            R("Big Rainbow", .rainbow(length: 20, rise: 1.0), h: 0.45),
            R("Long Handrail", .downFlatDown(down1: 8, flat: 6, down2: 8, drop1: 0.45, drop2: 0.45), h: 1.2),
            R("Hubba Ledge", .down(length: 18, drop: 0.7), .ledge, h: 0.95),
            R("Pole Jam Gap", .poleJam(length: 6, endHeight: 1.1), .poleJam),
            R("Mega Kink", .kinked(flat: 8, down: 14, drop: 0.85), h: 1.1),
            R("Wave Bar", .profile([LinePoint(x: 0, z: 0.5), LinePoint(x: 5, z: 0.95), LinePoint(x: 10, z: 0.5),
                                    LinePoint(x: 15, z: 0.95), LinePoint(x: 20, z: 0.5)])),
            R("Boulevard Box", .straight(length: 16), .box, h: 0.5),
            R("Closing Rail", .down(length: 16, drop: 0.6), h: 0.95),
        ])
        _ = railLane("e-g", x: 44, from: -1535, gap: 17, ["garden"], speed: 22, [
            R("Boulevard Box", .straight(length: 12), .box, h: 0.45),
            R("Ledge Line", .straight(length: 12), .ledge, h: 0.5),
            R("Rainbow Box", .rainbow(length: 14, rise: 0.6), .box, h: 0.4),
            R("Easy Rail", .straight(length: 12), h: 0.45),
            R("Down Box", .down(length: 14, drop: 0.45), .box, h: 0.75),
            R("Log Ride", .straight(length: 14), .log, h: 0.5),
            R("Wide Box", .straight(length: 14), .box, h: 0.45, w: 1.6),
            R("Kinked Ledge", .kinked(flat: 6, down: 8, drop: 0.4), .ledge, h: 0.8),
            R("Tube Slide", .straight(length: 12), .tube, h: 0.5),
            R("Flat Down Box", .downFlatDown(down1: 5, flat: 5, down2: 5, drop1: 0.25, drop2: 0.25), .box, h: 0.8),
            R("Easy Kink", .kinked(flat: 6, down: 8, drop: 0.4), h: 0.8),
            R("Last Ledge", .straight(length: 14), .ledge, h: 0.45),
            R("Bump Box", .rainbow(length: 12, rise: 0.5), .box, h: 0.4),
        ])
        _ = railLane("e-b", x: 54, from: -1545, gap: 17, ["balls"], speed: 22, [
            R("Bubble Box", .straight(length: 10), .box, h: 0.45),
            R("Hoop Rail", .rainbow(length: 12, rise: 0.8), h: 0.4),
            R("Candy Cane", .kinked(flat: 4, down: 8, drop: 0.45), h: 0.85),
            R("Gumdrop Box", .rainbow(length: 12, rise: 0.6), .box, h: 0.35),
            R("Jelly Log", .straight(length: 12), .log, h: 0.5),
            R("Noodle", .sRail(radius: 12, degrees: 20, drop: 0.2), dx: -1),
            R("Marble Ledge", .straight(length: 12), .ledge, h: 0.5),
            R("Pop Tube", .straight(length: 10), .tube, h: 0.5),
            R("Ribbon Rail", .profile([LinePoint(x: 0, z: 0.5), LinePoint(x: 6, z: 0.9), LinePoint(x: 12, z: 0.5)])),
            R("Toy Box", .down(length: 12, drop: 0.4), .box, h: 0.75),
            R("Twirl", .cRail(radius: 16, degrees: 22, drop: 0.2), dx: -1.5),
            R("Fun Box", .straight(length: 12), .box, h: 0.45),
        ])
        add("e-u1", "Hidden Gully", x: 76, z: -1535,
            .gully(GullyParams(length: 165, width: 14, depth: 3.0, meander: 2, meanderLength: 55, fade: 14)), ["moguls"], speed: 20)
        add("e-u2", "Boulevard Bumps", x: 76, z: -1720, .moguls(MogulParams(length: 70, width: 16, amplitude: 0.65, spacing: 5.5)),
            ["moguls"], speed: 18)
        add("e-u3", "Boulevard Bumps II", x: 76, z: -1810, .moguls(MogulParams(length: 70, width: 16, amplitude: 0.7, spacing: 5.0)),
            ["moguls"], speed: 18)
        add("e-u4", "Edge Rollers", x: 74, z: -1900, .rollers(RollerParams(count: 4, amplitude: 1.1, wavelength: 16, halfWidth: 5)),
            ["moguls"], speed: 22)
        wall("e-u5", "Boulevard Hit", toeX: 83, zTop: -1974, side: 1, .sideHit, edgeHit, ["moguls"], speed: 22, into: 2)
        wall("e-u6", "Boulevard Bank", toeX: 83, zTop: -2008, side: 1, .bank, edgeBank, ["moguls"], speed: 22)

        // ============ F: The Plunge (z -2078 ... -2258, 20°) ============
        add("f-w1", "Thunder Gully", x: -70, z: -2080,
            .gully(GullyParams(length: 175, width: 18, depth: 3.6, meander: 4, meanderLength: 60, fade: 14)),
            ["freeride", "flow"], speed: 22)
        add("f-m1", "Powder Pillows", x: -40, z: -2080,
            .pillows(PillowParams(count: 4, spacing: 14, stepDrop: 1.4, bump: 0.5, width: 10, skirt: 7, recoverySlope: 0.2)),
            ["medium", "pipe"], speed: 18)
        add("f-m2", "The Shelf", x: -40, z: -2190,
            .cliff(CliffParams(width: 10, drop: 2.5, faceAngle: 68, landingDrop: 2, landingLength: 22, recoverySlope: 0.12, skirt: 8)),
            ["medium", "pipe"], speed: 20)
        add("f-p1", "Big Mountain Drop", x: 2, z: -2080,
            .cliff(CliffParams(width: 10, drop: 4.5, faceAngle: 75, landingDrop: 2, landingLength: 34, recoverySlope: 0.1, skirt: 9)),
            ["jump"], speed: 20)
        add("f-p2", "Last Ledge", x: 2, z: -2188,
            .cliff(CliffParams(width: 10, drop: 3.0, faceAngle: 72, landingDrop: 1.5, landingLength: 22, recoverySlope: 0.12, skirt: 9)),
            ["jump"], speed: 20)
        _ = railLane("f-j", x: 30, from: -2082, gap: 20, ["jib"], speed: 24, [
            R("Widowmaker", .down(length: 22, drop: 0.85), h: 1.15),
            R("Plunge Kink", .kinked(flat: 6, down: 14, drop: 0.8), h: 1.05),
            R("Steep Ledge", .down(length: 18, drop: 0.6), .ledge, h: 0.9),
            R("Thunder Bar", .straight(length: 20), h: 0.6),
            R("Final Descent", .downFlatDown(down1: 6, flat: 6, down2: 6, drop1: 0.4, drop2: 0.4), h: 1.15),
        ])
        add("f-g1", "Plunge Rollers", x: 52, z: -2082, .rollers(RollerParams(count: 5, amplitude: 1.0, wavelength: 18, halfWidth: 5)),
            ["garden", "balls"], speed: 22)
        add("f-g2", "Plunge Hip", x: 50, z: -2190, yaw: -18, .hip(KickerParams(ramp: 5, lip: 1.2, width: 7, speed: 24)),
            ["garden", "balls"])
        rail("f-g3", "Plunge Rail", x: 52, z: -2232, .straight(length: 16), h: 0.6, ["garden", "balls"], speed: 24)
        add("f-u1", "Plunge Bumps", x: 70, z: -2082, .moguls(MogulParams(length: 70, width: 14, amplitude: 0.55, spacing: 6.0)),
            ["moguls"], speed: 18)
        wall("f-u2", "Plunge Bank", toeX: 83, zTop: -2160, side: 1, .bank, edgeBank, ["moguls"], speed: 20)
        add("f-u3", "Plunge Bumps II", x: 70, z: -2190, .moguls(MogulParams(length: 60, width: 14, amplitude: 0.55, spacing: 6.0)),
            ["moguls"], speed: 18)

        // ============ G: Grand Finale (z -2298 ..., 13°) ============
        add("g-xxl", "Grand Finale", x: 0, z: -2302, .table(.xxl), ["jump", "pipe"])
        add("g-l", "Finale Big", x: -38, z: -2302, .table(.l), ["medium", "flow", "freeride"])
        add("g-m", "Finale Mid", x: 36, z: -2302, .table(.m), ["jib", "balls"])
        add("g-s", "Finale Small", x: 64, z: -2302, .table(.s), ["garden", "moguls"])

        let pitch = [
            PitchKnot(z: 0, degrees: 10), PitchKnot(z: -40, degrees: 10), PitchKnot(z: -75, degrees: 14),
            PitchKnot(z: -485, degrees: 14), PitchKnot(z: -505, degrees: 17),
            PitchKnot(z: -775, degrees: 17), PitchKnot(z: -805, degrees: 22),
            PitchKnot(z: -1035, degrees: 22), PitchKnot(z: -1072, degrees: 7),
            PitchKnot(z: -1490, degrees: 7), PitchKnot(z: -1525, degrees: 15),
            PitchKnot(z: -2045, degrees: 15), PitchKnot(z: -2072, degrees: 20),
            PitchKnot(z: -2262, degrees: 20), PitchKnot(z: -2294, degrees: 13),
        ]

        // MARK: Routes
        // Lane x per section; paths switch lanes inside the junction bands.
        //                       start   A      B      C      D1     D2     E      F      G
        let lanes: [String: [Double]] = [
            "jump":     [0,  4,    36,    46,    28,    12,    2,     2,     0],
            "medium":   [0, -26,  -28,   -2,   -28,   -30,  -32,   -40,   -38],
            "jib":      [0,  30,   17,    20,    48,    30,   26,    30,    36],
            "garden":   [0,  46,   63,    79,    62,    48,   44,    52,    64],
            "pipe":     [0,  4,    0,    -2,     0,   -10,  -32,   -40,     0],
            "flow":     [0, -52,  -52,   -36,   -54,   -54,  -70,   -70,   -38],
            "freeride": [0, -76,  -74,   -72,   -74,   -76,  -70,   -70,   -38],
            "balls":    [0,  57,   63,    79,    73,    66,   54,    52,    36],
            "moguls":   [0,  76,   82,    79,    84,    82,   76,    72,    64],
        ]
        // Section spans (top, bottom) that each lane covers.
        let spans: [(Double, Double)] = [(0, -40), (-100, -478), (-508, -770), (-812, -1030), (-1080, -1266),
                                         (-1290, -1430), (-1528, -2040), (-2076, -2258), (-2296, -2700)]
        func path(_ id: String) -> [LinePoint] {
            guard let xs = lanes[id] else { return [] }
            var pts: [LinePoint] = []
            for (i, s) in spans.enumerated() {
                pts.append(LinePoint(x: xs[i], z: s.0))
                pts.append(LinePoint(x: xs[i], z: s.1))
            }
            return pts
        }
        func ids(_ r: String) -> [String] { f.filter { $0.routes.contains(r) }.sorted { $0.z > $1.z }.map(\.id) }
        let names: [String: (String, RGBColor)] = [
            "jump": ("Big Air Boulevard", RGBColor(1.0, 0.45, 0.10)),
            "medium": ("Cruiser Kickers", RGBColor(1.0, 0.75, 0.15)),
            "jib": ("Ironworks", RGBColor(0.70, 0.36, 1.0)),
            "garden": ("Sprout Garden", RGBColor(0.45, 0.95, 0.55)),
            "pipe": ("Coping Canyon", RGBColor(0.20, 0.75, 1.0)),
            "flow": ("Ribbon Flow", RGBColor(0.10, 0.95, 0.90)),
            "freeride": ("Wildwood", RGBColor(0.25, 0.70, 0.30)),
            "balls": ("Marble Run", RGBColor(1.0, 0.40, 0.75)),
            "moguls": ("Bump Alley", RGBColor(0.95, 0.95, 1.0)),
        ]
        let routes = starfallRouteIDs.map { id in
            Route(id: id, name: names[id]!.0, color: names[id]!.1, features: ids(id), path: path(id))
        }

        let spec = ParkSpec(name: "Starfall Basin", halfWidth: hw, startZ: 0, finishZ: -2560, pitch: pitch,
                            features: f, props: [], routes: routes)
        return ParkSpec(name: spec.name, halfWidth: hw, startZ: 0, finishZ: -2560, pitch: pitch, features: f,
                        props: starfallProps(Course(spec: spec)), routes: routes)
    }
}
