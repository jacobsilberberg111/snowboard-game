import SwiftUI

/// Everything the HUD needs for one frame. Built on the render thread,
/// handed to the main thread as an immutable value.
struct HUDSnapshot: Equatable {
    var score = 0
    var combo = 1
    var comboFraction = 0.0
    var popups: [Popup] = []
    var hint: String?
    var state: RiderState = .countdown
    var countdown = 3.5
    var balance = 0.0
    var isGrinding = false
    var grabsAllowed = false
    var speedKmh = 0
    var tricksLanded = 0
    var bestTrickName: String?
    var bestTrickPoints = 0
    var effectiveGoofy = false
    var timeScale = 1.0
    /// Render clock, used for pulsing text.
    var time = 0.0
    /// Feel events since the previous published snapshot (GameController accumulates them).
    var events: [FeelEvent] = []
    var feel = FeelState()
    /// Real seconds left in the slow-mo "toss it" window (nil outside it).
    var tossWindow: Double?
    /// Rotation the rider has performed so far while playing back a toss (nil otherwise),
    /// rounded down to 10° steps so the HUD only changes when the number does.
    var trickDegrees: Int?
    /// Landing read for the trick being played back (colours the rotation counter).
    var trickQuality: LandingQuality?
}

/// Landing grade stamp shown under trick popups.
enum TrickGrade: Equatable {
    case perfect, clean, sketchy
}

/// Event-driven HUD effect triggers. Serials are bumped each time something happens;
/// views use them as animation triggers / view identities. Times are `HUDSnapshot.time`.
struct HUDFX: Equatable {
    var stampSerial = 0
    var stampGrade = TrickGrade.clean
    var stampTime = -100.0

    var comboPulse = 0
    var comboBreak = 0
    var comboBreakValue = 1
    var comboBreakTime = -100.0

    var goSerial = 0
    var goTime = -100.0

    var flashSerial = 0
    var flashStrength = 0.0
    var flashIsBail = false

    var tossWindowMax = 1.0
}

/// Main-thread model the SwiftUI HUD observes.
final class HUDModel: ObservableObject {
    @Published private(set) var snapshot = HUDSnapshot()
    @Published private(set) var paused = false
    @Published private(set) var best = 0
    @Published private(set) var newBest = false
    @Published private(set) var fx = HUDFX()
    private var lastEvents: [FeelEvent] = []

    func apply(_ s: HUDSnapshot) {
        // While paused the sim doesn't step, so a snapshot can carry the same stale batch
        // again; only react to a batch that differs from the previous publish.
        let fresh = !paused && s.events != lastEvents
        lastEvents = s.events
        var f = fx
        Self.process(previous: snapshot, next: s, events: fresh ? s.events : [], fx: &f)
        if f != fx { fx = f }
        if s != snapshot { snapshot = s }
    }

    /// Turns events (and state changes, as a fallback for anything the sim doesn't emit
    /// yet) into HUD effect triggers.
    private static func process(previous old: HUDSnapshot, next s: HUDSnapshot,
                                events: [FeelEvent], fx f: inout HUDFX) {
        let now = s.time
        var sawTrickEvent = false
        let perfect = events.contains(.perfectLanding)

        for e in events {
            switch e {
            case .trickAwarded(_, let points, _, let quality):
                sawTrickEvent = true
                f.stampSerial += 1
                f.stampTime = now
                if perfect {
                    f.stampGrade = .perfect
                } else {
                    f.stampGrade = quality == .sketchy ? .sketchy : .clean
                }
                if perfect || (quality == .clean && points >= 400) {
                    f.flashSerial += 1
                    f.flashStrength = perfect ? 0.45 : 0.22
                    f.flashIsBail = false
                }
            case .namedCombo:
                f.comboPulse += 1
                f.flashSerial += 1
                f.flashStrength = 0.3
                f.flashIsBail = false
            case .bail:
                f.flashSerial += 1
                f.flashStrength = 0.3
                f.flashIsBail = true
            case .tossCatch(let quality):
                // Phone caught: a quick blink marks the moment the rider starts the trick.
                f.flashSerial += 1
                f.flashStrength = quality == .bail ? 0.12 : 0.2
                f.flashIsBail = false
            default:
                break
            }
        }

        // Fallback: a new trick/sketchy popup without an event in this batch.
        if !sawTrickEvent, let newest = s.popups.last,
           newest.id != old.popups.last?.id,
           newest.style == .trick || newest.style == .sketchy {
            f.stampSerial += 1
            f.stampTime = now
            f.stampGrade = newest.style == .sketchy ? .sketchy : .clean
        }

        // Combo meter: pulse when it climbs, shatter when it drops from a real combo.
        if s.combo > old.combo {
            f.comboPulse += 1
        } else if s.combo < old.combo && old.combo > 1 {
            f.comboBreak += 1
            f.comboBreakValue = old.combo
            f.comboBreakTime = now
        }

        // GO! (the 3-2-1 digits slam in on their own as the hint changes).
        if old.state == .countdown && s.state == .riding {
            f.goSerial += 1
            f.goTime = now
        }

        // Toss window length, so the timer bar works whatever the sim's window is.
        if let w = s.tossWindow {
            f.tossWindowMax = old.tossWindow == nil ? max(w, 0.05) : max(f.tossWindowMax, w)
        }
    }

    func setPaused(_ p: Bool) {
        if p != paused { paused = p }
    }

    func setBest(_ value: Int, newBest isNew: Bool) {
        best = value
        newBest = isNew
    }
}

extension HUDSnapshot {
    static func make(from sim: GameSim, time: TimeInterval) -> HUDSnapshot {
        var s = HUDSnapshot()
        s.score = sim.score
        s.combo = sim.combo
        s.comboFraction = max(0, min(1, sim.comboTimer / GameSim.comboWindow))
        s.popups = sim.popups
        s.hint = sim.hint
        s.state = sim.state
        s.countdown = sim.countdown
        s.balance = sim.balance
        s.isGrinding = sim.isGrinding
        s.grabsAllowed = sim.grabsAllowed
        s.speedKmh = sim.speedKmh
        s.tricksLanded = sim.tricksLanded
        if let best = sim.bestTrick {
            s.bestTrickName = best.name
            s.bestTrickPoints = best.points
        }
        s.effectiveGoofy = sim.effectiveGoofy
        s.timeScale = sim.timeScale
        s.time = time
        s.feel = sim.feelState
        // Default to this frame's events; GameController may overwrite with everything
        // accumulated since the last publish.
        s.events = sim.frameEvents
        if case .window(let remaining) = sim.trickPhase {
            s.tossWindow = max(0, remaining)
        }
        let p = sim.pose
        let deg = max(abs(p.spin), abs(p.flip), abs(p.roll))
        switch sim.trickPhase {
        case .playing(let trick, _, _, _):
            // Rider playing back the caught toss: count up as they rotate.
            s.trickDegrees = Int(deg / 10) * 10
            s.trickQuality = trick.quality
        case .tossing where sim.airKind == .ollie:
            // Spinning the phone in hand on an ollie: the rider mirrors it live.
            s.trickDegrees = Int(deg / 10) * 10
        default:
            break
        }
        return s
    }
}
