import Foundation

/// Discrete "something just happened" moments, emitted by `GameSim.step` each
/// frame. Haptics, audio, visuals and the HUD all react to the same stream, so
/// every big moment lands in sync across all of them.
enum FeelEvent: Equatable {
    // Run flow
    case countdownTick(Int)                  // 3, 2, 1
    case go
    case finish(score: Int)

    // Riding
    case ollie(strength: Double)             // 0...1, how hard you popped
    case kickerLaunch(speed: Double)         // m/s at the lip
    case slowMoStart                         // trick window opened
    case tossStart                           // phone left the hand / started spinning
    case tossCatch(quality: LandingQuality)  // phone caught; quality of the read trick
    case land(quality: LandingQuality, impact: Double)   // impact 0...1 (drop height / speed)
    case perfectLanding                      // near-zero residual, bonus moment

    // Grabs
    case grabStart(GrabZone)
    case grabEnd(seconds: Double)

    // Rails / boxes
    case railLock(SlideKind, onBox: Bool)
    case railBalanceWarning(severity: Double)   // 0...1, rising as you approach the stack limit
    case railExit(popped: Bool)

    // Results
    case trickAwarded(name: String, points: Int, combo: Int, quality: LandingQuality)
    case comboUp(Int)
    case comboLost
    case bail(severity: Double)              // 0...1
}

/// Continuous state that feedback systems sample every frame (rumble, wind,
/// carve hiss, grind buzz...). All values are plain numbers in friendly ranges.
struct FeelState: Equatable {
    var speed = 0.0          // m/s
    var speed01 = 0.0        // 0...1 of a "fast" reference speed
    var carve = 0.0          // -1...1, how hard you're on an edge (sign = direction)
    var onGround = false
    var airborne = false
    var grinding = false
    var balance01 = 0.0      // -1...1 of the rail stack limit
    var slowMo = false
    var tossing = false
    var timeScale = 1.0
}
