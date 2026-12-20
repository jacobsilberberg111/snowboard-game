import CoreHaptics
import UIKit

/// The board talking to your hands.
///
/// Continuous layers (looping advanced players, intensity/sharpness driven by
/// dynamic parameters ~30 times a second):
///  - rumble: smooth snow hum that grows with speed and edge pressure
///  - grain:  irregular snow crunch texture; comes alive on hard carves / chatter / skids
///  - grind:  metallic buzz while on a rail or box
///  - rough:  irregular heavy knocks that build as your rail balance goes
/// All of them go silent in the air (so every landing hits from silence) and
/// while the phone is being tossed (it's in the air, and vibrating it would
/// only add noise to the gyro reading).
///
/// Discrete moments are short transient patterns built per event.
///
/// Threads: `update` is called on the SceneKit render thread and hands a
/// value snapshot to a private serial queue that owns every Core Haptics
/// object. `start/stop/suspend/resume` may be called from any thread.
/// Devices without Core Haptics fall back to UIImpactFeedbackGenerator on main.
final class HapticsEngine {
    private struct Frame {
        var events: [FeelEvent]
        var feel: FeelState
        var rider: RiderState
        var paused: Bool
        var dt: Double
    }

    private enum LayerID: Int, CaseIterable { case rumble, grain, grind, rough }

    private final class Layer {
        let player: CHHapticAdvancedPatternPlayer
        var muted = true
        var level: Float = 0
        var sharp: Float = 0
        var sentLevel: Float = -1
        var sentSharp: Float = -10
        var sinceSend = 0.0
        init(player: CHHapticAdvancedPatternPlayer) { self.player = player }
    }

    private let queue = DispatchQueue(label: "com.phoneshred.haptics", qos: .userInteractive)
    private let coreHaptics: Bool

    // Render-thread state.
    private var accumDt = 0.0
    private var lastAirborne = false
    private var lastTossing = false
    private var lastGrinding = false
    private var lastPaused = false

    // Queue state.
    private var engine: CHHapticEngine?
    private var running = false
    private var wantRunning = false
    private var suspended = false
    private var clock = 0.0
    private var lastStartAttempt = -100.0
    private var layers: [Layer] = []
    private var lastBeat = -100.0
    private var lastWarning = -100.0

    // Main-thread state (fallback only).
    private var fallback: FallbackHaptics?
    private var fallbackLastWarning = 0.0

    init() {
        coreHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    deinit {
        engine?.stop(completionHandler: nil)
    }

    // MARK: Lifecycle

    func start() {
        guard coreHaptics else { return }
        queue.async { [self] in
            wantRunning = true
            suspended = false
            startEngine()
        }
    }

    func stop() {
        guard coreHaptics else { return }
        queue.async { [self] in
            wantRunning = false
            stopEngine()
            engine = nil
        }
    }

    /// App went to the background: the system would stop the engine anyway.
    func suspend() {
        guard coreHaptics else { return }
        queue.async { [self] in
            suspended = true
            stopEngine()
        }
    }

    func resume() {
        guard coreHaptics else { return }
        queue.async { [self] in
            suspended = false
            startEngine()
        }
    }

    // MARK: Per frame (SceneKit render thread)

    func update(events: [FeelEvent], feel: FeelState, rider: RiderState, paused: Bool, dt: Double) {
        accumDt += dt
        let edge = feel.airborne != lastAirborne || feel.tossing != lastTossing
            || feel.grinding != lastGrinding || paused != lastPaused
        guard !events.isEmpty || edge || accumDt >= 1.0 / 30.0 else { return }
        lastAirborne = feel.airborne
        lastTossing = feel.tossing
        lastGrinding = feel.grinding
        lastPaused = paused
        let frame = Frame(events: events, feel: feel, rider: rider, paused: paused, dt: accumDt)
        accumDt = 0

        if coreHaptics {
            queue.async { [weak self] in self?.process(frame) }
        } else if !events.isEmpty && !paused {
            DispatchQueue.main.async { [weak self] in self?.playFallback(frame) }
        }
    }

    // MARK: Engine (queue)

    private func startEngine() {
        guard coreHaptics, wantRunning, !suspended else { return }
        lastStartAttempt = clock
        if engine == nil {
            do {
                let e = try CHHapticEngine()
                e.playsHapticsOnly = true
                e.isAutoShutdownEnabled = false
                e.stoppedHandler = { [weak self] _ in
                    guard let self else { return }
                    self.queue.async { self.engineStopped() }
                }
                e.resetHandler = { [weak self] in
                    guard let self else { return }
                    self.queue.async { self.engineReset() }
                }
                engine = e
            } catch {
                return
            }
        }
        guard let e = engine else { return }
        do {
            try e.start()
            running = true
        } catch {
            running = false
            return
        }
        do {
            try makeLayers(e)
        } catch {
            layers = []
        }
    }

    private func stopEngine() {
        for l in layers { try? l.player.stop(atTime: CHHapticTimeImmediate) }
        layers = []
        engine?.stop(completionHandler: nil)
        running = false
    }

    /// The system stopped the engine (interruption, suspension, error...).
    /// Players are dead; `process` restarts lazily, at most once a second.
    private func engineStopped() {
        running = false
        layers = []
    }

    /// The haptic server restarted: the engine is stopped and every player is invalid.
    private func engineReset() {
        running = false
        layers = []
        startEngine()
    }

    private func process(_ f: Frame) {
        clock += f.dt
        guard wantRunning, !suspended else { return }
        if !running {
            guard clock - lastStartAttempt > 1.0 else { return }
            startEngine()
            guard running else { return }
        }
        guard let e = engine else { return }

        if !f.paused {
            playEvents(f, e)
            // Heartbeat while the slow-mo window is open and the phone is still in hand.
            if f.feel.slowMo && !f.feel.tossing && clock - lastBeat > 0.8 {
                heartbeat(e)
            }
        }
        updateLayers(f)
    }

    // MARK: Continuous layers

    private func makeLayers(_ engine: CHHapticEngine) throws {
        layers = []
        let specs: [(events: [CHHapticEvent], length: Double)] = [
            Self.rumblePattern(), Self.grainPattern(), Self.grindPattern(), Self.roughPattern()
        ]
        for spec in specs {
            let pattern = try CHHapticPattern(events: spec.events, parameters: [])
            let player = try engine.makeAdvancedPlayer(with: pattern)
            player.loopEnabled = true
            player.loopEnd = spec.length
            player.isMuted = true
            try player.start(atTime: CHHapticTimeImmediate)
            layers.append(Layer(player: player))
        }
    }

    private func updateLayers(_ f: Frame) {
        guard layers.count == LayerID.allCases.count else { return }
        var target = [(Float, Float)](repeating: (0, 0), count: layers.count)
        let st = f.feel
        let live = !f.paused && !st.tossing && !st.airborne
        if live {
            let s = Float(min(max(st.speed01, 0), 1))
            let c = Float(min(abs(st.carve), 1))
            let chatter = Float(min(max(st.edgeChatter, 0), 1))
            let skid = Float(min(max(st.skid, 0), 1))
            if st.grinding {
                let danger = Float(min(max(max(abs(st.balance01), st.railDanger), 0), 1))
                target[LayerID.grind.rawValue] = (0.34 + 0.26 * s + 0.15 * danger, -0.1 + 0.2 * s)
                target[LayerID.rough.rawValue] = (pow(danger, 1.7) * 0.95, 0.25 * danger - 0.1)
            } else if st.onGround {
                let antic = Float(min(max(st.popAnticipation, 0), 1))
                target[LayerID.rumble.rawValue] = (
                    0.10 + 0.36 * pow(s, 1.2) + 0.16 * c * s + 0.10 * skid,
                    -0.15 + 0.30 * s + 0.15 * c + 0.2 * antic
                )
                target[LayerID.grain.rawValue] = (
                    s * (0.10 + 0.65 * pow(c, 1.4)) + 0.55 * chatter + 0.35 * skid * min(1, s * 3),
                    -0.1 + 0.4 * c + 0.3 * chatter - 0.2 * skid
                )
            } else if f.rider == .bailed {
                let s2 = s * 0.6
                target[LayerID.rumble.rawValue] = (0.08 + 0.3 * s2, -0.3)
                target[LayerID.grain.rawValue] = (0.35 * s2, -0.2)
            }
        }

        for (i, l) in layers.enumerated() {
            let t = min(max(target[i].0, 0), 1)
            if t <= 0.001 {
                l.level = 0           // snap to silence: air and toss must be dead quiet
            } else {
                l.level += (t - l.level) * (t > l.level ? 0.6 : 0.35)
            }
            l.sharp += (min(max(target[i].1, -1), 1) - l.sharp) * 0.5
            apply(l, dt: f.dt)
        }
    }

    private func apply(_ l: Layer, dt: Double) {
        if l.level < 0.02 {
            if !l.muted {
                l.player.isMuted = true
                l.muted = true
                l.sentLevel = -1
            }
            return
        }
        l.sinceSend += dt
        if abs(l.level - l.sentLevel) > 0.015 || abs(l.sharp - l.sentSharp) > 0.03 || l.sinceSend > 0.5 {
            let params = [
                CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: l.level, relativeTime: 0),
                CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: l.sharp, relativeTime: 0)
            ]
            try? l.player.sendParameters(params, atTime: CHHapticTimeImmediate)
            l.sentLevel = l.level
            l.sentSharp = l.sharp
            l.sinceSend = 0
        }
        if l.muted {
            l.player.isMuted = false
            l.muted = false
        }
    }

    /// Smooth hum; everything else rides on top of it.
    private static func rumblePattern() -> (events: [CHHapticEvent], length: Double) {
        let e = CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)
        ], relativeTime: 0, duration: 30)
        return ([e], 30)
    }

    /// Irregular snow crunch.
    private static func grainPattern() -> (events: [CHHapticEvent], length: Double) {
        var rng = HapticsTextureRandom(seed: 0x5EED)
        var events: [CHHapticEvent] = []
        var t = 0.0
        let length = 2.0
        while t < length - 0.03 {
            events.append(tap(t, 0.35 + 0.65 * rng.next(), 0.25 + 0.4 * rng.next()))
            t += 0.025 + 0.05 * rng.next()
        }
        return (events, length)
    }

    /// Metal buzz: steady continuous bed plus a 38 Hz transient comb.
    private static func grindPattern() -> (events: [CHHapticEvent], length: Double) {
        let length = 4.0
        var events: [CHHapticEvent] = [
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.55),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.8)
            ], relativeTime: 0, duration: length)
        ]
        var t = 0.0
        let step = 1.0 / 38.0
        while t < length - step / 2 {
            events.append(tap(t, 0.85, 0.9))
            t += step
        }
        return (events, length)
    }

    /// Off-balance knocks: irregular, heavy, low.
    private static func roughPattern() -> (events: [CHHapticEvent], length: Double) {
        var rng = HapticsTextureRandom(seed: 0xB0A7)
        var events: [CHHapticEvent] = []
        var t = 0.0
        let length = 1.6
        while t < length - 0.05 {
            events.append(tap(t, 0.6 + 0.4 * rng.next(), 0.05 + 0.45 * rng.next()))
            if rng.next() < 0.3 {
                events.append(tap(t + 0.022, 0.5, 0.6))
            }
            t += 0.04 + 0.08 * rng.next()
        }
        return (events, length)
    }

    // MARK: Discrete moments

    private static func tap(_ t: Double, _ i: Double, _ s: Double) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(min(max(i, 0), 1))),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(min(max(s, 0), 1)))
        ], relativeTime: max(0, t))
    }

    private func play(_ events: [CHHapticEvent], _ engine: CHHapticEngine) {
        guard !events.isEmpty else { return }
        do {
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // Dropping one moment is better than stalling the queue.
        }
    }

    /// A continuous body that fades out over `d` (own pattern so the fade
    /// curve can't swallow any transient that follows it).
    private func hum(_ t: Double, _ d: Double, _ i: Double, _ s: Double, _ engine: CHHapticEngine) {
        let ev = CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(min(max(i, 0), 1))),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(min(max(s, 0), 1)))
        ], relativeTime: t, duration: d)
        var points = [CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: 1)]
        if t > 0 { points.append(CHHapticParameterCurve.ControlPoint(relativeTime: t, value: 1)) }
        points.append(CHHapticParameterCurve.ControlPoint(relativeTime: t + d * 0.3, value: 0.55))
        points.append(CHHapticParameterCurve.ControlPoint(relativeTime: t + d, value: 0))
        let curve = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: points, relativeTime: 0)
        do {
            let pattern = try CHHapticPattern(events: [ev], parameterCurves: [curve])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {}
    }

    private func heartbeat(_ engine: CHHapticEngine) {
        lastBeat = clock
        play([Self.tap(0, 0.6, 0.12), Self.tap(0.15, 0.38, 0.05)], engine)
        hum(0, 0.09, 0.35, 0.0, engine)
    }

    private func playEvents(_ f: Frame, _ engine: CHHapticEngine) {
        guard !f.events.isEmpty else { return }
        var hasBail = false
        var hasImpact = false
        for e in f.events {
            switch e {
            case .bail: hasBail = true; hasImpact = true
            case .land, .tossCatch, .railExit: hasImpact = true
            default: break
            }
        }
        // Result ticks land just behind the physical hit they belong to.
        let awardAt = hasImpact ? 0.16 : 0.0
        var taps: [CHHapticEvent] = []
        func tap(_ t: Double, _ i: Double, _ s: Double) { taps.append(Self.tap(t, i, s)) }

        for e in f.events {
            // Phone in the air: nothing except the catch itself.
            if f.feel.tossing {
                if case .tossCatch = e {} else { continue }
            }
            switch e {
            case .countdownTick:
                tap(0, 0.5, 0.55)
            case .go:
                tap(0, 1.0, 0.8)
                hum(0, 0.18, 0.7, 0.5, engine)
            case .finish:
                tap(0, 0.6, 0.7)
                tap(0.1, 0.8, 0.85)
                tap(0.2, 1.0, 1.0)
                hum(0.2, 0.45, 0.6, 0.3, engine)

            case .ollie(let strength):
                let s = min(max(strength, 0), 1)
                tap(0, 0.55 + 0.45 * s, 0.8)          // tail snap
                tap(0.045, 0.3 + 0.2 * s, 0.35)       // board leaves the snow
            case .perfectPop:
                tap(0.03, 0.7, 1.0)
                tap(0.075, 0.5, 1.0)
            case .kickerLaunch(let speed):
                let v = min(max((speed - 8) / 22, 0), 1)
                tap(0, 0.85, 0.55)
                hum(0, 0.22, 0.65 + 0.35 * v, 0.25, engine)
            case .slowMoStart:
                heartbeat(engine)
            case .tossCatch(let q):
                switch q {
                case .clean:
                    tap(0, 0.8, 0.95)
                    tap(0.035, 0.45, 0.6)
                case .sketchy:
                    tap(0, 0.65, 0.4)
                    tap(0.07, 0.5, 0.25)
                default:
                    tap(0, 0.7, 0.1)
                }

            case .land(let q, let impact):
                if hasBail { break }                  // the bail crunch covers it
                let imp = min(max(impact, 0), 1)
                switch q {
                case .clean:
                    // Tight, solid thump.
                    tap(0, 0.6 + 0.4 * imp, 0.45)
                    hum(0, 0.06 + 0.10 * imp, 0.55 + 0.4 * imp, 0.15, engine)
                case .sketchy:
                    // Rough double hit + scrabble.
                    tap(0, 0.75, 0.2)
                    tap(0.075, 0.6 + 0.3 * imp, 0.55)
                    tap(0.13, 0.4, 0.3)
                    hum(0, 0.22, 0.6, 0.35, engine)
                default:
                    tap(0, 1.0, 0.25)
                    hum(0, 0.25, 0.8, 0.1, engine)
                }
            case .perfectLanding:
                // Sparkle double-tap after the thump.
                tap(0.085, 0.55, 1.0)
                tap(0.14, 0.75, 1.0)

            case .grabStart:
                tap(0, 0.45, 0.75)
            case .grabEnd:
                tap(0, 0.25, 0.5)

            case .railLock(_, let onBox):
                if onBox {
                    tap(0, 0.95, 0.35)
                    tap(0.04, 0.4, 0.2)
                } else {
                    // Clank.
                    tap(0, 1.0, 0.9)
                    tap(0.03, 0.5, 1.0)
                    hum(0, 0.07, 0.6, 0.85, engine)
                }
            case .railBalanceWarning(let severity):
                if clock - lastWarning > 0.1 {
                    lastWarning = clock
                    let sev = min(max(severity, 0), 1)
                    tap(0, 0.35 + 0.55 * sev, 0.55 + 0.35 * sev)
                }
            case .railExit(let popped):
                if popped {
                    tap(0, 0.75, 0.75)
                    tap(0.04, 0.35, 0.4)
                } else {
                    tap(0, 0.4, 0.3)
                }

            case .edgeChange(let intensity):
                let i = min(max(intensity, 0), 1)
                tap(0, 0.3 + 0.5 * i, 0.6 + 0.3 * i)  // edge bite
            case .speedBoost(let amount):
                let a = min(max(amount / 4, 0), 1)
                hum(0, 0.25, 0.35 + 0.35 * a, 0.6, engine)

            case .trickAwarded(_, _, _, let quality):
                if quality == .clean {
                    tap(awardAt, 0.5, 0.7)
                    tap(awardAt + 0.06, 0.75, 0.95)
                } else {
                    tap(awardAt, 0.45, 0.4)
                }
            case .comboUp(let n):
                // Rising ticks, one per combo level.
                let count = min(max(n, 1), 5)
                let start = awardAt + 0.13
                for k in 0..<count {
                    let x = Double(k) / 4
                    tap(start + Double(k) * 0.05, 0.3 + 0.5 * x, 0.5 + 0.5 * x)
                }
            case .namedCombo:
                let start = awardAt + 0.42
                tap(start, 0.6, 0.8)
                tap(start + 0.06, 0.8, 0.9)
                tap(start + 0.12, 1.0, 1.0)
            case .comboLost:
                tap(0, 0.3, 0.1)
                tap(0.09, 0.2, 0.05)
            case .bail(let severity):
                let sev = min(max(severity, 0), 1)
                // Heavy crunch, then tumbling knocks over a fading rumble.
                tap(0, 1.0, 0.3)
                tap(0.035, 0.85, 0.75)
                tap(0.11, 0.55 + 0.35 * sev, 0.4)
                tap(0.20, 0.45 + 0.3 * sev, 0.25)
                tap(0.32, 0.35 + 0.2 * sev, 0.45)
                tap(0.45, 0.25 + 0.15 * sev, 0.2)
                hum(0, 0.55, 0.6 + 0.4 * sev, 0.15, engine)
            default:
                break
            }
        }
        play(taps, engine)
    }

    // MARK: Fallback (main thread, devices without Core Haptics)

    private func playFallback(_ f: Frame) {
        let fb: FallbackHaptics
        if let existing = fallback {
            fb = existing
        } else {
            fb = FallbackHaptics()
            fallback = fb
        }
        let now = CACurrentMediaTime()
        for e in f.events {
            if f.feel.tossing {
                if case .tossCatch = e {} else { continue }
            }
            switch e {
            case .countdownTick: fb.impact(.light, 0.6)
            case .go: fb.impact(.heavy, 0.9)
            case .finish: fb.success()
            case .ollie(let s): fb.impact(.rigid, 0.5 + 0.5 * s)
            case .kickerLaunch: fb.impact(.medium, 0.9)
            case .slowMoStart: fb.impact(.soft, 0.6)
            case .tossCatch(let q): fb.impact(q == .clean ? .rigid : .light, 0.8)
            case .land(let q, let impact):
                fb.impact(q == .clean ? .medium : .heavy, 0.6 + 0.4 * min(max(impact, 0), 1))
            case .perfectLanding: fb.impact(.rigid, 1.0, after: 0.09)
            case .grabStart: fb.impact(.light, 0.5)
            case .railLock(_, let box): fb.impact(box ? .medium : .rigid, 1.0)
            case .railBalanceWarning(let sev):
                if now - fallbackLastWarning > 0.12 {
                    fallbackLastWarning = now
                    fb.impact(.light, 0.3 + 0.6 * min(max(sev, 0), 1))
                }
            case .railExit(let popped): fb.impact(popped ? .rigid : .soft, 0.6)
            case .edgeChange(let i): fb.impact(.light, 0.3 + 0.5 * min(max(i, 0), 1))
            case .trickAwarded: fb.impact(.medium, 0.6, after: 0.16)
            case .comboUp: fb.impact(.rigid, 0.7, after: 0.3)
            case .bail: fb.impact(.heavy, 1.0); fb.error()
            default: break
            }
        }
    }
}

/// UIKit fallback generators (main thread only).
private final class FallbackHaptics {
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private let soft = UIImpactFeedbackGenerator(style: .soft)
    private let notification = UINotificationFeedbackGenerator()

    func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle, _ intensity: Double, after delay: Double = 0) {
        let generator: UIImpactFeedbackGenerator
        switch style {
        case .light: generator = light
        case .medium: generator = medium
        case .heavy: generator = heavy
        case .rigid: generator = rigid
        case .soft: generator = soft
        @unknown default: generator = medium
        }
        let value = CGFloat(min(max(intensity, 0), 1))
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                generator.impactOccurred(intensity: value)
            }
        } else {
            generator.impactOccurred(intensity: value)
        }
    }

    func success() { notification.notificationOccurred(.success) }
    func error() { notification.notificationOccurred(.error) }
}

/// Tiny deterministic LCG so the texture patterns are the same every run.
private struct HapticsTextureRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) * (1.0 / 9_007_199_254_740_992.0)
    }
}
