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
}

/// Main-thread model the SwiftUI HUD observes.
final class HUDModel: ObservableObject {
    @Published private(set) var snapshot = HUDSnapshot()
    @Published private(set) var paused = false
    @Published private(set) var best = 0
    @Published private(set) var newBest = false

    func apply(_ s: HUDSnapshot) {
        if s != snapshot { snapshot = s }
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
        return s
    }
}
