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

    // Added in the feel pass (consumers: use `default:`)
    case perfectPop                          // popped inside the perfect window at a kicker lip (follows .ollie)
    case apex(height: Double)                // top of an air, metres above the ground below
    case slowMoEnd                           // slow-mo has blended back out
    case edgeChange(intensity: Double)       // 0...1, snappy edge-to-edge carve transition
    case namedCombo(name: String, bonus: Int)
    case speedBoost(amount: Double)          // m/s added (clean/perfect landing, clean rail exit)

    // Added in the terrain pass (consumers: use `default:`)
    case featureEntered(id: String, name: String)  // rode onto / launched off / locked onto a feature (popups, audio cues)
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

    // Added in the feel pass
    var edgeChatter = 0.0        // 0...1, high-speed edge vibration / skid buzz
    var skid = 0.0               // 0...1, braking (tilt back) scrub
    var tuck = 0.0               // 0...1, tilted nose down for speed
    var carveLean = 0.0          // degrees, signed lean into the turn (+ = leaning right)
    var airborneTime = 0.0       // s (sim time) since takeoff, 0 on the ground
    var heightAboveGround = 0.0  // m
    var verticalSpeed = 0.0      // m/s, + = rising
    var slowMoBlend = 0.0        // 0...1 (0 = real time, 1 = deepest slow-mo)
    var landingCompression = 0.0 // 0...1, spikes on touchdown and springs back
    var popAnticipation = 0.0    // 0...1, rises in the last ~0.5 s before a kicker lip
    var speedBoost = 0.0         // 0...1, decaying kick after a boost
    var trickProgress = 0.0      // 0...1 of the trick rotation playback
    var spinRate = 0.0           // deg/s of the rider's trick rotation (whoosh audio)
    var grabbing = false
    var railDanger = 0.0         // 0...1, |balance| / stack limit while grinding
    var comboHeat = 0.0          // 0...1, comboTimer / window while combo > 1
}
