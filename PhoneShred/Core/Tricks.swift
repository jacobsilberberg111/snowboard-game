import Foundation

enum LandingQuality: Equatable {
    case clean
    case sketchy
    case bail
}

/// What a toss turned into.
struct TossTrick: Equatable {
    var name: String
    var points: Int
    var quality: LandingQuality
    /// Rounded rotation the rider performs, in degrees, in the rider's travel frame.
    var spin: Double   // around board normal (CCW from above = positive)
    var flip: Double   // nose over tail (nose up first = positive = backflip)
    var roll: Double   // around the board's long axis
    /// How far the catch was from a clean landing, degrees.
    var residual: Double
    /// True when the spin was an odd multiple of 180 (you land the other way round).
    var switchesStance: Bool
    /// Caught within a hair of a clean multiple (bonus points + `.perfectLanding`).
    var perfect = false
    /// The worst axis came up short of the target rotation (vs. over-rotated).
    var underRotated = false
}

/// What kind of trick an award was, for combo naming and variety.
enum TrickCategory: Equatable {
    case air        // straight air / plain ollie-off
    case spin       // flat rotation only
    case invert     // flips, rolls, corks
    case grab
    case grind
}

enum GrabZone: Equatable {
    case nose, tail, left, right
}

enum SlideKind: Equatable {
    case fiftyFifty, boardslide, lipslide
}

enum TrickBook {
    // Landing tolerances (degrees away from a clean multiple). Spins are graded
    // against multiples of 180 (max error 90), flips/rolls against 360 (max
    // error 180), so the flip axis gets wider windows. Deliberately generous:
    // being a bit short is "sketchy", not a slam.
    static let perfectTolerance = 15.0
    static let cleanTolerance = 40.0
    static let sketchyTolerance = 70.0
    static let perfectFlipTolerance = 20.0
    static let cleanFlipTolerance = 45.0
    static let sketchyFlipTolerance = 85.0
    /// Score multiplier for a perfect catch.
    static let perfectBonus = 1.25

    /// Classifies a caught toss.
    ///
    /// Axis mapping, phone held in portrait like a board (top of phone = nose):
    ///  - phone z (out of screen)  -> spin (frisbee)
    ///  - phone x (across)         -> flip (nose over tail)
    ///  - phone y (along)          -> roll (wildcat / tamedog)
    ///
    /// - Parameter goofy: effective stance (goofy XOR riding switch).
    static func classify(_ r: TossRotation, goofy: Bool, ridingSwitch: Bool) -> TossTrick {
        let spinRounded = (r.z / 180).rounded() * 180
        let flipRounded = (r.x / 360).rounded() * 360
        let rollRounded = (r.y / 360).rounded() * 360

        let spinRes = abs(r.z - spinRounded)
        let flipRes = abs(r.x - flipRounded)
        let rollRes = abs(r.y - rollRounded)
        let residual = max(spinRes, flipRes, rollRes)
        let invRes = max(flipRes, rollRes)
        // Normalised error per axis: 1 = edge of the clean window, 2 = edge of sketchy.
        func grade(_ e: Double, _ clean: Double, _ sketchy: Double) -> Double {
            e <= clean ? e / clean : 1 + (e - clean) / (sketchy - clean)
        }
        let spinGrade = grade(spinRes, cleanTolerance, sketchyTolerance)
        let invGrade = grade(invRes, cleanFlipTolerance, sketchyFlipTolerance)
        let worst = max(spinGrade, invGrade)
        let quality: LandingQuality = worst <= 1 ? .clean : (worst <= 2 ? .sketchy : .bail)
        let perfect = quality == .clean && spinRes <= perfectTolerance && invRes <= perfectFlipTolerance
        let underRotated: Bool
        if spinGrade >= invGrade {
            underRotated = abs(r.z) < abs(spinRounded)
        } else if flipRes >= rollRes {
            underRotated = abs(r.x) < abs(flipRounded)
        } else {
            underRotated = abs(r.y) < abs(rollRounded)
        }

        let spinDeg = Int(abs(spinRounded))
        let flips = Int(abs(flipRounded) / 360)
        let rolls = Int(abs(rollRounded) / 360)
        let inverts = flips + rolls

        // Regular rider faces the right of travel, so a counter-clockwise spin
        // (seen from above) opens the chest downhill = frontside. Goofy is mirrored.
        let frontside = (spinRounded > 0) != goofy
        let side = frontside ? "Frontside" : "Backside"
        let backflip = flipRounded > 0
        // Positive roll dips the right edge. That is the toe edge for a regular rider.
        let tamedog = (rollRounded > 0) != goofy

        let multiple: String
        switch inverts {
        case 0, 1: multiple = ""
        case 2: multiple = "Double "
        case 3: multiple = "Triple "
        default: multiple = "Quad "
        }

        var name: String
        if inverts == 0 {
            name = spinDeg == 0 ? "Straight Air" : "\(side) \(spinDeg)"
        } else if spinDeg == 0 {
            if rolls == 0 {
                name = multiple + (backflip ? "Backflip" : "Frontflip")
            } else if flips == 0 {
                name = multiple + (tamedog ? "Tamedog" : "Wildcat")
            } else {
                name = multiple + "Tumble"
            }
        } else {
            let base: String
            if rolls > 0 {
                base = "Cork"
            } else {
                base = frontside ? "Misty" : "Rodeo"
            }
            name = "\(side) \(multiple)\(base) \(spinDeg)"
        }
        if ridingSwitch && name != "Straight Air" {
            name = "Switch " + name
        }

        var points = Double(spinDeg / 180) * 120 + Double(inverts) * 450
        if spinDeg > 0 && inverts > 0 { points *= 1.4 }
        if ridingSwitch { points *= 1.25 }
        if points == 0 { points = 50 }
        if quality == .sketchy { points *= 0.5 }
        if perfect { points *= perfectBonus }
        if quality == .bail { points = 0 }

        return TossTrick(
            name: name,
            points: Int(points.rounded()),
            quality: quality,
            spin: spinRounded,
            flip: flipRounded,
            roll: rollRounded,
            residual: residual,
            switchesStance: (spinDeg / 180) % 2 == 1,
            perfect: perfect,
            underRotated: underRotated
        )
    }

    /// Category of a classified toss (for combos).
    static func category(of t: TossTrick) -> TrickCategory {
        if t.flip != 0 || t.roll != 0 { return .invert }
        if t.spin != 0 { return .spin }
        return .air
    }

    /// Grab name for the zone you held. Toe edge is on the side you face.
    static func grabName(_ zone: GrabZone, goofy: Bool) -> String {
        switch zone {
        case .nose: return "Nose Grab"
        case .tail: return "Tail Grab"
        case .right: return goofy ? "Melon" : "Indy"
        case .left: return goofy ? "Indy" : "Melon"
        }
    }

    static func grabPoints(holdTime: Double) -> Int {
        Int((150 + 400 * holdTime).rounded())
    }

    /// Slide type from how far the phone turned flat during the pop.
    /// Returns nil when it's in the ambiguous zone and we should keep watching.
    static func slide(forYaw yaw: Double, goofy: Bool, final: Bool) -> (SlideKind, sketchy: Bool)? {
        let a = abs(yaw)
        if a < 30 { return (.fiftyFifty, false) }
        if a >= 55 || final {
            if a < 45 { return (.fiftyFifty, true) }
            let ccw = yaw > 0
            let kind: SlideKind = (ccw != goofy) ? .boardslide : .lipslide
            return (kind, a < 55)
        }
        return nil
    }

    /// Slide type plus "spin-on" (e.g. a 180 or 270 onto the rail), from the
    /// yaw rotated since the pop. Under 135° this is exactly `slide(forYaw:)`.
    /// Above, whole half-turns are peeled off: each odd one flips your stance
    /// (you're riding the rail switch) and the remainder picks the slide.
    static func slideSpinOn(yaw: Double, goofy: Bool, final: Bool)
        -> (kind: SlideKind, sketchy: Bool, spinOn: Int, switches: Bool)? {
        let a = abs(yaw)
        if a < 135 {
            guard let s = slide(forYaw: yaw, goofy: goofy, final: final) else { return nil }
            return (s.0, s.sketchy, 0, false)
        }
        let sign: Double = yaw < 0 ? -1 : 1
        let halfTurns = floor((a + 45) / 180)
        let rest = yaw - sign * halfTurns * 180
        let switches = Int(halfTurns) % 2 == 1
        let effGoofy = goofy != switches
        guard let s = slide(forYaw: rest, goofy: effGoofy, final: final) else { return nil }
        let total = Int((a / 90).rounded()) * 90
        return (s.0, s.sketchy, max(180, total), switches)
    }

    static func spinOnName(_ degrees: Int, slide: String) -> String {
        degrees >= 180 ? "\(degrees) To \(slide)" : slide
    }

    static func spinOnBonus(_ degrees: Int) -> Int {
        degrees >= 180 ? degrees * 2 / 3 : 0
    }

    /// Repeat penalty: the same trick again soon is worth less (Tony Hawk style).
    static func varietyFactor(repeats: Int) -> Double {
        max(0.4, pow(0.7, Double(repeats)))
    }

    /// Best named combo a chain of tricks qualifies for, with its bonus.
    /// GameSim awards each name at most once per chain.
    static func comboName(_ chain: [TrickCategory]) -> (name: String, bonus: Int)? {
        let n = chain.count
        guard n >= 2 else { return nil }
        let grinds = chain.filter { $0 == .grind }.count
        let has: (TrickCategory) -> Bool = { c in chain.contains(c) }
        if n >= 5 { return ("Park Legend", 1500) }
        if n >= 4 && grinds >= 1 && (has(.spin) || has(.invert)) { return ("Full Send", 900) }
        if grinds >= 1 && has(.invert) { return ("Steel & Sky", 600) }
        if n >= 3 { return ("Hat Trick", 400) }
        if grinds >= 2 { return ("Rail Chain", 300) }
        if grinds >= 1 && has(.spin) { return ("Spin Cycle", 300) }
        if has(.grab) && (has(.spin) || has(.invert)) { return ("Style Points", 250) }
        if grinds >= 1 { return ("Link Up", 150) }
        return ("Double Up", 100)
    }

    static func slideName(_ kind: SlideKind, onBox: Bool) -> String {
        let base: String
        switch kind {
        case .fiftyFifty: base = "50-50"
        case .boardslide: base = "Boardslide"
        case .lipslide: base = "Lipslide"
        }
        return onBox ? "Box " + base : base
    }

    static func slidePoints(kind: SlideKind, time: Double, sketchy: Bool) -> Int {
        let base: Double = kind == .fiftyFifty ? 100 : 200
        let perSecond: Double = kind == .lipslide ? 320 : (kind == .boardslide ? 260 : 180)
        var p = base + perSecond * time
        if sketchy { p *= 0.6 }
        return Int(p.rounded())
    }
}
