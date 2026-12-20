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
}

enum GrabZone: Equatable {
    case nose, tail, left, right
}

enum SlideKind: Equatable {
    case fiftyFifty, boardslide, lipslide
}

enum TrickBook {
    // Landing tolerances (degrees away from a clean multiple).
    static let cleanTolerance = 45.0
    static let sketchyTolerance = 75.0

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

        let residual = max(abs(r.z - spinRounded), abs(r.x - flipRounded), abs(r.y - rollRounded))
        let quality: LandingQuality
        if residual <= cleanTolerance {
            quality = .clean
        } else if residual <= sketchyTolerance {
            quality = .sketchy
        } else {
            quality = .bail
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
        if quality == .bail { points = 0 }

        return TossTrick(
            name: name,
            points: Int(points.rounded()),
            quality: quality,
            spin: spinRounded,
            flip: flipRounded,
            roll: rollRounded,
            residual: residual,
            switchesStance: (spinDeg / 180) % 2 == 1
        )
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
