import Foundation

/// Turns the game's feel stream into synth work: `FeelState` -> continuous
/// `AudioControls`, `FeelEvent` -> one-shot `AudioCue`s. Pure Swift, runs on
/// the SceneKit render thread (never on the audio thread).
///
/// Sound palette: PS2-era arcade. Physical sounds (pops, thuds, scrapes,
/// wind) on the world bus, which gets the slow-mo lowpass; chip-tune pulse
/// tones (countdown, trick chimes, fanfare) on the crunchier UI bus.
final class AudioDirector {
    private var clock = 0.0
    private var lastWarning = -10.0
    private var onBox = false

    // C-major pentatonic steps a trick chime climbs through as the combo rises.
    private static let comboSteps: [Float] = [0, 2, 4, 7, 9, 12]

    static func semis(_ base: Float, _ s: Float) -> Float {
        base * pow(2, s / 12)
    }

    func controls(feel: FeelState, rider: RiderState, paused: Bool) -> AudioControls {
        var c = AudioControls()
        c.active = !paused
        c.ambience = rider == .countdown ? 0.05 : 0.02
        c.speed01 = Float(feel.speed01)
        c.carve = Float(feel.carve)
        c.onGround = feel.onGround
        c.airborne = feel.airborne
        c.grinding = feel.grinding
        c.onBox = onBox
        c.balance = Float(feel.balance01)
        c.timeScale = Float(feel.timeScale)
        c.tossing = feel.tossing
        c.rotationRate = Float(feel.spinRate)
        c.tumbling = rider == .bailed
        c.chatter = Float(feel.edgeChatter)
        c.skid = Float(feel.skid)
        c.tuck = Float(feel.tuck)
        c.boost = Float(feel.speedBoost)
        if rider == .finished {
            c.onGround = false
            c.carve = 0
        }
        return c
    }

    func cues(for events: [FeelEvent], feel: FeelState, dt: Double, into out: inout [AudioCue]) {
        clock += dt
        guard !events.isEmpty else { return }

        // Stagger result jingles behind the physical hit they ride on.
        let hasImpact = events.contains { e in
            switch e {
            case .land, .tossCatch, .railExit, .bail: return true
            default: return false
            }
        }
        let awardDelay: Float = hasImpact ? 0.12 : 0

        for e in events {
            switch e {
            case .countdownTick:
                out.append(.tone(587.33, len: 0.16, gain: 0.16, hold: 0.6))
                out.append(.tone(293.66, len: 0.16, gain: 0.08, duty: 0, hold: 0.6))
            case .go:
                out.append(.tone(1174.66, len: 0.55, gain: 0.16, hold: 0.45))
                out.append(.tone(880, len: 0.55, gain: 0.08, duty: 0.25, hold: 0.45))
                out.append(.tone(587.33, len: 0.55, gain: 0.10, duty: 0, hold: 0.45))
                out.append(.noise(600, to: 3200, q: 1.2, filter: .bandpass, len: 0.45, gain: 0.25, attack: 0.18))
            case .finish:
                finishFanfare(into: &out)

            case .ollie(let strength):
                let s = Float(min(max(strength, 0), 1))
                // Tail snap: bright click + woody knock.
                out.append(.noise(3200, to: 1800, q: 1.4, filter: .bandpass, len: 0.04, gain: 0.35 + 0.35 * s, attack: 0.0005))
                out.append(.thump(210, to: 95, len: 0.09, gain: 0.30 + 0.25 * s, click: 0.5))
                out.append(.noise(500, to: 2400, q: 1.0, filter: .bandpass, len: 0.22, gain: 0.10 + 0.12 * s, attack: 0.06, delay: 0.02))
            case .kickerLaunch(let speed):
                let v = Float(min(max((speed - 8) / 22, 0), 1))
                out.append(.thump(130, to: 48, len: 0.22, gain: 0.45, click: 0.35))
                out.append(.noise(350, to: 2800 + 1200 * v, q: 1.1, filter: .bandpass, len: 0.42, gain: 0.30 + 0.15 * v, attack: 0.15))
            case .slowMoStart:
                // "Bwoooom": deep drop + reverse whoosh falling away.
                out.append(.thump(95, to: 28, len: 1.1, gain: 0.55, click: 0.1))
                out.append(.noise(3600, to: 260, q: 1.4, filter: .bandpass, len: 0.8, gain: 0.32, attack: 0.04))
                out.append(.metal(196, len: 0.9, gain: 0.05, toUI: true))
            case .tossStart:
                out.append(.noise(400, to: 1400, q: 1.2, filter: .bandpass, len: 0.25, gain: 0.12, attack: 0.08))
            case .tossCatch(let q):
                switch q {
                case .clean:
                    out.append(.noise(4200, to: 2600, q: 1.6, filter: .bandpass, len: 0.035, gain: 0.35, attack: 0.0005))
                    out.append(.noise(300, to: 4200, q: 1.0, filter: .bandpass, len: 0.24, gain: 0.30, attack: 0.16))
                case .sketchy:
                    out.append(.noise(2200, to: 1400, q: 1.2, filter: .bandpass, len: 0.05, gain: 0.30, attack: 0.0005))
                    out.append(.noise(300, to: 2600, q: 1.0, filter: .bandpass, len: 0.24, gain: 0.22, attack: 0.16))
                default:
                    out.append(.thump(140, to: 70, len: 0.1, gain: 0.3, click: 0.4))
                }

            case .land(let q, let impact):
                let imp = Float(min(max(impact, 0), 1))
                out.append(.thump(115, to: 36, len: 0.20 + 0.18 * imp, gain: 0.45 + 0.45 * imp, click: 0.45))
                out.append(.noise(2600, to: 520, q: 0.8, filter: .lowpass, len: 0.14 + 0.12 * imp,
                                  gain: 0.30 + 0.35 * imp, attack: 0.002, texture: 0.7))
                if q == .sketchy {
                    out.append(.thump(150, to: 60, len: 0.16, gain: 0.35, click: 0.6, delay: 0.07))
                    out.append(.noise(1500, to: 700, q: 1.2, filter: .bandpass, len: 0.32, gain: 0.25,
                                      attack: 0.01, texture: 0.9, delay: 0.05))
                } else if q == .bail {
                    out.append(.thump(80, to: 30, len: 0.3, gain: 0.5, click: 0.6, delay: 0.04))
                }
            case .perfectLanding:
                out.append(.tone(2093, len: 0.09, gain: 0.07, duty: 0.25, delay: awardDelay * 0.5))
                out.append(.tone(3136, len: 0.16, gain: 0.07, duty: 0.25, delay: awardDelay * 0.5 + 0.06))
                out.append(.metal(2400, len: 0.5, gain: 0.06, delay: awardDelay * 0.5, toUI: true))

            case .grabStart:
                out.append(.noise(1100, to: 2300, q: 1.3, filter: .bandpass, len: 0.08, gain: 0.14, attack: 0.01))
            case .grabEnd:
                out.append(.noise(2000, to: 1100, q: 1.3, filter: .bandpass, len: 0.06, gain: 0.08, attack: 0.005))

            case .railLock(_, let box):
                onBox = box
                if box {
                    out.append(.thump(170, to: 95, len: 0.14, gain: 0.5, click: 0.7))
                    out.append(.noise(720, to: 600, q: 3, filter: .bandpass, len: 0.12, gain: 0.35, attack: 0.001))
                } else {
                    out.append(.metal(430, len: 0.55, gain: 0.32, click: 0.6))
                    out.append(.thump(140, to: 80, len: 0.08, gain: 0.3, click: 0.3))
                }
            case .railBalanceWarning(let severity):
                if clock - lastWarning > 0.12 {
                    lastWarning = clock
                    let sev = Float(min(max(severity, 0), 1))
                    out.append(.tone(700 + 700 * sev, len: 0.05, gain: 0.05 + 0.06 * sev, duty: 0.125))
                    if !onBox {
                        out.append(.metal(900 + 500 * sev, len: 0.12, gain: 0.05 + 0.07 * sev))
                    }
                }
            case .railExit(let popped):
                if popped {
                    out.append(.noise(3000, to: 1800, q: 1.4, filter: .bandpass, len: 0.04, gain: 0.32, attack: 0.0005))
                    out.append(.thump(200, to: 95, len: 0.08, gain: 0.25, click: 0.4))
                } else {
                    out.append(.noise(1800, to: 600, q: 0.9, filter: .bandpass, len: 0.12, gain: 0.15, attack: 0.003))
                }

            case .trickAwarded(_, _, let combo, let q):
                trickChime(combo: combo, quality: q, delay: awardDelay, into: &out)
            case .comboUp(let n):
                let base = Self.semis(1046.5, Self.comboSteps[min(max(n, 1), 6) - 1])
                let d = awardDelay + 0.26
                out.append(.tone(base, len: 0.07, gain: 0.09, duty: 0.25, delay: d))
                out.append(.tone(Self.semis(base, 7), len: 0.14, gain: 0.09, duty: 0.25, delay: d + 0.06))
                out.append(.metal(Self.semis(base, 12), len: 0.35, gain: 0.04, delay: d + 0.06, toUI: true))
            case .perfectPop:
                // Nailed the lip: a bright "ting" on top of the pop.
                out.append(.metal(1568, len: 0.35, gain: 0.10, click: 0.3, toUI: true))
                out.append(.tone(2637, len: 0.08, gain: 0.06, duty: 0.25, delay: 0.03))
            case .slowMoEnd:
                // Time snaps back: rising whoosh.
                out.append(.noise(300, to: 3000, q: 1.2, filter: .bandpass, len: 0.35, gain: 0.16, attack: 0.22))
            case .edgeChange(let intensity):
                let i = Float(min(max(intensity, 0), 1))
                let pan = Float(min(max(feel.carve, -1), 1)) * 0.5
                out.append(.noise(2400, to: 1200, q: 0.9, filter: .bandpass, len: 0.10 + 0.08 * i,
                                  gain: 0.10 + 0.22 * i, attack: 0.004, texture: 0.8, pan: pan))
            case .speedBoost(let amount):
                let a = Float(min(max(amount / 4, 0), 1))
                out.append(.noise(500, to: 3800, q: 1.0, filter: .bandpass, len: 0.4, gain: 0.10 + 0.14 * a, attack: 0.12))
            case .namedCombo:
                namedComboJingle(delay: awardDelay + 0.4, into: &out)
            case .comboLost:
                out.append(.tone(392, len: 0.22, gain: 0.08, duty: 0, to: 300))
            case .bail(let severity):
                let sev = Float(min(max(severity, 0), 1))
                out.append(.thump(85, to: 28, len: 0.45, gain: 0.55 + 0.35 * sev, click: 0.8))
                out.append(.noise(2200, to: 260, q: 0.8, filter: .lowpass, len: 0.75, gain: 0.45 + 0.2 * sev,
                                  attack: 0.003, texture: 0.85))
                out.append(.thump(110, to: 40, len: 0.18, gain: 0.35 * sev + 0.1, click: 0.6, delay: 0.19))
                out.append(.thump(95, to: 40, len: 0.18, gain: 0.25 * sev + 0.08, click: 0.6, delay: 0.38))
                out.append(.tone(330, len: 0.35, gain: 0.05, duty: 0, to: 196, delay: 0.25))
            default:
                break
            }
        }
    }

    private func trickChime(combo: Int, quality: LandingQuality, delay: Float, into out: inout [AudioCue]) {
        let step = Self.comboSteps[min(max(combo, 1), 6) - 1]
        let root = Self.semis(523.25, step)
        if quality == .clean {
            var notes: [Float] = [0, 4, 7, 12]
            if combo >= 3 { notes.append(16) }
            if combo >= 5 { notes.append(19) }
            for (i, s) in notes.enumerated() {
                let last = i == notes.count - 1
                out.append(.tone(Self.semis(root, s), len: last ? 0.22 : 0.09, gain: 0.10,
                                 duty: 0.25, delay: delay + Float(i) * 0.05))
            }
            out.append(.tone(root / 2, len: 0.25, gain: 0.07, duty: 0, delay: delay))
        } else {
            out.append(.tone(root, len: 0.09, gain: 0.08, duty: 0, delay: delay))
            out.append(.tone(Self.semis(root, 3), len: 0.16, gain: 0.08, duty: 0, delay: delay + 0.07))
        }
    }

    private func namedComboJingle(delay: Float, into out: inout [AudioCue]) {
        let g5: Float = 783.99
        for (i, s) in ([0, 4, 7, 12, 7, 12] as [Float]).enumerated() {
            out.append(.tone(Self.semis(g5, s), len: i == 5 ? 0.3 : 0.07, gain: 0.09, duty: 0.25,
                             delay: delay + Float(i) * 0.045))
        }
        out.append(.metal(Self.semis(g5, 24), len: 0.6, gain: 0.05, delay: delay + 0.23, toUI: true))
    }

    private func finishFanfare(into out: inout [AudioCue]) {
        let c5: Float = 523.25
        let line: [Float] = [-5, 0, 4, 7]
        for (i, s) in line.enumerated() {
            out.append(.tone(Self.semis(c5, s), len: 0.13, gain: 0.11, duty: 0.25, hold: 0.5, delay: Float(i) * 0.11))
        }
        let t: Float = 0.46
        for s: Float in [12, 16, 19] {
            out.append(.tone(Self.semis(c5, s), len: 0.9, gain: 0.07, duty: 0.25, hold: 0.35, delay: t))
        }
        out.append(.tone(c5 / 2, len: 0.9, gain: 0.10, duty: 0, hold: 0.35, delay: t))
        out.append(.metal(2093, len: 1.0, gain: 0.05, delay: t, toUI: true))
    }
}

// MARK: - Cue builders

extension AudioCue {
    /// Chip pulse (duty > 0) or triangle (duty 0) on the UI bus.
    static func tone(_ freq: Float, len: Float, gain: Float, duty: Float = 0.5, hold: Float = 0,
                     to end: Float? = nil, delay: Float = 0) -> AudioCue {
        var c = AudioCue()
        c.kind = .tone
        c.toUI = true
        c.freq = freq
        c.freqEnd = end ?? freq
        c.length = len
        c.gain = gain
        c.duty = duty
        c.hold = hold
        c.attack = 0.002
        c.delay = delay
        return c
    }

    /// Pitch-dropping sine body with a noise click on the front.
    static func thump(_ freq: Float, to end: Float, len: Float, gain: Float, click: Float = 0.3,
                      delay: Float = 0) -> AudioCue {
        var c = AudioCue()
        c.kind = .thump
        c.freq = freq
        c.freqEnd = end
        c.length = len
        c.gain = gain
        c.texture = click
        c.attack = 0.001
        c.delay = delay
        return c
    }

    /// Filtered noise with a sweeping cutoff; `texture` adds crunchy grain gating.
    static func noise(_ cutoff: Float, to end: Float, q: Float, filter: Filter, len: Float, gain: Float,
                      attack: Float = 0.002, texture: Float = 0, delay: Float = 0, pan: Float = 0) -> AudioCue {
        var c = AudioCue()
        c.kind = .noise
        c.freq = cutoff
        c.freqEnd = end
        c.q = q
        c.filter = filter
        c.length = len
        c.gain = gain
        c.attack = attack
        c.texture = texture
        c.delay = delay
        c.pan = pan
        return c
    }

    /// Struck-bar inharmonic partials: rail clank, shimmer.
    static func metal(_ freq: Float, len: Float, gain: Float, click: Float = 0.2, delay: Float = 0,
                      toUI: Bool = false) -> AudioCue {
        var c = AudioCue()
        c.kind = .metal
        c.toUI = toUI
        c.freq = freq
        c.freqEnd = freq
        c.length = len
        c.gain = gain
        c.texture = click
        c.attack = 0.001
        c.delay = delay
        return c
    }
}
