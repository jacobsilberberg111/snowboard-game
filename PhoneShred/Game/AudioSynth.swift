import Foundation

// Pure-Swift procedural synth for Phone Shred. No Apple frameworks in this
// file, so it can be type-checked and offline-rendered on Linux.
//
// Real-time rules (render() runs on the Core Audio I/O thread):
// - no allocation, no locks, no Objective-C, no Swift arrays on the hot path;
//   voices and scratch buffers are raw pointers allocated once in init.
// - class-stored DSP state is copied into locals per chunk and written back,
//   so the inner loops don't pay for exclusivity checks.

/// One-shot sound description. The game side builds these (AudioDirector);
/// the audio thread just turns them into voices. Plain POD so it can sit in a
/// preallocated ring buffer.
struct AudioCue {
    enum Kind: UInt8 { case tone, thump, noise, metal }
    enum Filter: UInt8 { case lowpass, bandpass, highpass }

    var kind: Kind = .tone
    /// UI bus: bypasses the slow-mo lowpass and gets the chunkier crush.
    var toUI = false
    var delay: Float = 0          // seconds before it starts
    var length: Float = 0.1       // seconds
    var attack: Float = 0.002     // seconds
    var hold: Float = 0           // fraction of length held at full level before the decay
    var gain: Float = 0.2
    var pan: Float = 0            // -1 left ... 1 right
    var freq: Float = 440         // tone/thump/metal pitch, noise filter cutoff
    var freqEnd: Float = 440      // exponential glide target over the length
    var q: Float = 0.707          // noise filter resonance
    var filter: Filter = .lowpass // noise voices
    var duty: Float = 0.5         // tone pulse width; 0 = triangle
    var texture: Float = 0        // noise: crackle amount; thump/metal: attack click
}

/// Continuous targets, written by the game ~60 times a second.
struct AudioControls {
    var active = false          // false: every continuous layer fades out (paused / stopped)
    var ambience: Float = 0     // base mountain wind when standing still
    var speed01: Float = 0
    var carve: Float = 0        // -1...1
    var onGround = false
    var airborne = false
    var grinding = false
    var onBox = false
    var balance: Float = 0      // -1...1
    var timeScale: Float = 1    // 0 frozen ... 1 normal
    var tossing = false
    var rotationRate: Float = 0 // rider rotation speed on screen, deg/s
    var tumbling = false        // bailed, sliding on your back
    var chatter: Float = 0      // 0...1 edge chatter / skid buzz
    var skid: Float = 0         // 0...1 braking scrub
    var tuck: Float = 0         // 0...1
    var boost: Float = 0        // 0...1 decaying speed-boost kick
}

/// Zavalishin TPT state-variable filter: unconditionally stable, cheap.
struct SynthFilter {
    private var ic1: Float = 0
    private var ic2: Float = 0
    private var a1: Float = 1
    private var a2: Float = 0
    private var a3: Float = 0
    private(set) var k: Float = 1.414

    mutating func set(cutoff: Float, q: Float, sampleRate: Float) {
        let fc = min(max(cutoff, 20), sampleRate * 0.45)
        let g = tan(Float.pi * fc / sampleRate)
        k = 1 / max(q, 0.05)
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }

    /// Returns (lowpass, bandpass). Highpass = input - k*band - low.
    @inline(__always)
    mutating func tick(_ v0: Float) -> (low: Float, band: Float) {
        let v3 = v0 - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        return (v2, v1)
    }

    mutating func reset() {
        ic1 = 0
        ic2 = 0
    }
}

struct SynthVoice {
    var active = false
    var cue = AudioCue()
    var delaySamples = 0
    var age = 0
    var lengthSamples = 1
    var attackSamples = 1
    var holdEnd = 1
    var env: Float = 0
    var decayMul: Float = 1
    var freq: Float = 440
    var glide: Float = 1
    var phase: Float = 0
    var lp: Float = 0
    var grain: Float = 0
    var gainL: Float = 0
    var gainR: Float = 0
    var filter = SynthFilter()
    // metal partials
    var p1: Float = 0, p2: Float = 0, p3: Float = 0, p4: Float = 0
    var e2: Float = 1, e3: Float = 1, e4: Float = 1
    var d2: Float = 1, d3: Float = 1, d4: Float = 1
}

final class AudioSynth {
    static let chunk = 32
    static let maxVoices = 24

    let sampleRate: Float
    private let invSR: Float

    private let voices: UnsafeMutablePointer<SynthVoice>
    private let worldL: UnsafeMutablePointer<Float>
    private let worldR: UnsafeMutablePointer<Float>
    private let uiBus: UnsafeMutablePointer<Float>

    private var controls = AudioControls()
    private var rng: UInt32 = 0x9E37_79B9

    // Smoothing coefficients (per chunk).
    private let aFast: Float
    private let aMed: Float
    private let aSlow: Float
    private let toneLPa: Float
    private let grainDecay: Float

    // Smoothed continuous state.
    private var windGain: Float = 0
    private var windCut: Float = 400
    private var carveGain: Float = 0
    private var carveCut: Float = 2000
    private var carvePan: Float = 0
    private var bodyGain: Float = 0
    private var grindGain: Float = 0
    private var rough: Float = 0
    private var rotGain: Float = 0
    private var rotCut: Float = 600
    private var pitch: Float = 1
    private var masterCut: Float = 18000
    private var gustPhase1: Float = 0
    private var gustPhase2: Float = 0.37
    private var rotPhase: Float = 0
    private var carveGrain: Float = 0
    private var chatter: Float = 1
    private var chatterTarget: Float = 1
    private var chatterCount = 0
    private var uiHeld: Float = 0
    private var holdCount = 0

    private var windFL = SynthFilter()
    private var windFR = SynthFilter()
    private var carveF = SynthFilter()
    private var bodyF = SynthFilter()
    private var grind1 = SynthFilter()
    private var grind2 = SynthFilter()
    private var grind3 = SynthFilter()
    private var scrapeF = SynthFilter()
    private var rotF = SynthFilter()
    private var masterFL = SynthFilter()
    private var masterFR = SynthFilter()

    /// Overall output level.
    var masterGain: Float = 0.85

    init(sampleRate: Double) {
        let sr = Float(max(8000, sampleRate))
        self.sampleRate = sr
        invSR = 1 / sr
        let chunkDur = Float(Self.chunk) / sr
        aFast = 1 - exp(-chunkDur / 0.025)
        aMed = 1 - exp(-chunkDur / 0.07)
        aSlow = 1 - exp(-chunkDur / 0.16)
        toneLPa = 1 - exp(-2 * Float.pi * 5500 / sr)
        grainDecay = exp(-1 / (0.003 * sr))

        voices = .allocate(capacity: Self.maxVoices)
        voices.initialize(repeating: SynthVoice(), count: Self.maxVoices)
        worldL = .allocate(capacity: Self.chunk)
        worldL.initialize(repeating: 0, count: Self.chunk)
        worldR = .allocate(capacity: Self.chunk)
        worldR.initialize(repeating: 0, count: Self.chunk)
        uiBus = .allocate(capacity: Self.chunk)
        uiBus.initialize(repeating: 0, count: Self.chunk)
        masterFL.set(cutoff: masterCut, q: 0.707, sampleRate: sr)
        masterFR.set(cutoff: masterCut, q: 0.707, sampleRate: sr)
    }

    deinit {
        voices.deinitialize(count: Self.maxVoices)
        voices.deallocate()
        worldL.deallocate()
        worldR.deallocate()
        uiBus.deallocate()
    }

    // MARK: Control (audio thread, called while draining the mailbox)

    func setControls(_ c: AudioControls) {
        controls = c
    }

    func trigger(_ cue: AudioCue) {
        // Free slot, else steal the quietest voice that has already started.
        var slot = -1
        var quietest: Float = .greatestFiniteMagnitude
        for i in 0..<Self.maxVoices {
            let v = voices[i]
            if !v.active { slot = i; break }
            let level = v.delaySamples > 0 ? Float.greatestFiniteMagnitude / 2 : v.env * v.cue.gain
            if level < quietest { quietest = level; slot = i }
        }
        guard slot >= 0 else { return }

        var v = SynthVoice()
        v.active = true
        v.cue = cue
        v.delaySamples = max(0, Int(cue.delay * sampleRate))
        v.lengthSamples = max(16, Int(cue.length * sampleRate))
        v.attackSamples = min(v.lengthSamples - 1, max(1, Int(cue.attack * sampleRate)))
        v.holdEnd = max(v.attackSamples, min(v.lengthSamples - 1, Int(cue.hold * Float(v.lengthSamples))))
        let decaySamples = Float(max(1, v.lengthSamples - v.holdEnd))
        v.decayMul = exp(log(Float(0.003)) / decaySamples)      // -50 dB at the end
        v.freq = max(10, cue.freq)
        let end = max(10, cue.freqEnd)
        v.glide = exp(log(end / v.freq) / Float(v.lengthSamples))
        let pan = min(max(cue.pan, -1), 1)
        v.gainL = cue.gain * (0.5 * (1 - pan)).squareRoot() * 1.414
        v.gainR = cue.gain * (0.5 * (1 + pan)).squareRoot() * 1.414
        v.d2 = pow(v.decayMul, 1.8)
        v.d3 = pow(v.decayMul, 2.7)
        v.d4 = pow(v.decayMul, 3.6)
        v.filter.set(cutoff: v.freq, q: cue.q, sampleRate: sampleRate)
        voices[slot] = v
    }

    /// Kills every one-shot voice (e.g. after an engine restart).
    func silenceVoices() {
        for i in 0..<Self.maxVoices { voices[i].active = false }
    }

    // MARK: Render (audio thread)

    /// Renders `frameCount` frames. `right` nil = mono output into `left`.
    func render(frameCount: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?) {
        var done = 0
        while done < frameCount {
            let n = min(Self.chunk, frameCount - done)
            renderChunk(n: n, outL: left + done, outR: right.map { $0 + done })
            done += n
        }
    }

    @inline(__always)
    private static func xorshift(_ s: inout UInt32) -> Float {
        s ^= s << 13
        s ^= s >> 17
        s ^= s << 5
        return Float(Int32(bitPattern: s)) * (1.0 / 2_147_483_648.0)
    }

    @inline(__always)
    private static func unit(_ s: inout UInt32) -> Float {
        s ^= s << 13
        s ^= s >> 17
        s ^= s << 5
        return Float(s >> 8) * (1.0 / 16_777_216.0)
    }

    private func renderChunk(n: Int, outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>?) {
        let sr = sampleRate
        let fn = Float(n)
        let invN = 1 / fn
        let chunkDur = fn * invSR
        for i in 0..<n {
            worldL[i] = 0
            worldR[i] = 0
            uiBus[i] = 0
        }

        // ---- Continuous targets -------------------------------------------------
        let c = controls
        let s = min(max(c.speed01, 0), 1)
        let ts = min(max(c.timeScale, 0), 1)
        let absCarve = min(abs(c.carve), 1)
        let on = c.active

        let pitchT: Float = 0.45 + 0.55 * ts
        let masterCutT: Float = 380 * pow(48, ts)     // 380 Hz frozen ... ~18 kHz normal
        var windT: Float = 0
        if on {
            windT = c.ambience + 0.02 + 0.55 * pow(s, 1.5) + 0.12 * c.tuck * s + 0.25 * c.boost
            if c.airborne { windT += 0.10 + 0.25 * s }
            if c.tossing { windT *= 0.35 }
        }
        let windCutT = (320 + 2400 * pow(s, 1.3) + (c.airborne ? 900 : 0) + 1200 * c.boost) * pitch
        let ground = on && c.onGround
        let edgeBuzz = min(max(c.chatter, 0), 1)
        let skid = min(max(c.skid, 0), 1)
        let carveT: Float = ground
            ? (0.10 + 0.30 * s + 0.95 * absCarve * s.squareRoot() + 0.5 * edgeBuzz) * min(1, s * 5)
                + 0.55 * skid * min(1, s * 3)
            : 0
        let carveCutT = (1400 + 2600 * absCarve + 1600 * s) * (1 - 0.35 * skid) * pitch
        let bodyT: Float = (ground || (on && c.tumbling)) ? (0.25 + 0.75 * s) * min(1, s * 6) : 0
        let grindT: Float = on && c.grinding ? 0.75 + 0.35 * s : 0
        let roughT = pow(min(abs(c.balance), 1), 1.5)
        let rot01 = min(max(c.rotationRate / 720, 0), 1.3)
        let rotT: Float = on && c.airborne ? rot01 : 0

        // ---- Smooth (one-pole per chunk, linear ramp within the chunk) ----------
        let w0 = windGain, c0 = carveGain, b0 = bodyGain, g0 = grindGain, r0 = rotGain
        windGain += (windT - windGain) * aMed
        carveGain += (carveT - carveGain) * (carveT < carveGain ? aFast : aMed)
        bodyGain += (bodyT - bodyGain) * (bodyT < bodyGain ? aFast : aMed)
        grindGain += (grindT - grindGain) * aFast
        rotGain += (rotT - rotGain) * aMed
        rough += (roughT - rough) * aMed
        pitch += (pitchT - pitch) * aSlow
        masterCut += (masterCutT - masterCut) * aMed
        windCut += (windCutT - windCut) * aMed
        carveCut += (carveCutT - carveCut) * aMed
        carvePan += (c.carve * 0.55 - carvePan) * aMed
        rotCut += ((500 + 1700 * min(rot01, 1)) * pitch - rotCut) * aMed

        var r = rng

        // ---- Wind (stereo, decorrelated, slow gusts) -----------------------------
        if windGain > 0.0005 || w0 > 0.0005 {
            gustPhase1 += chunkDur * 0.17
            gustPhase2 += chunkDur * 0.43
            if gustPhase1 > 1 { gustPhase1 -= 1 }
            if gustPhase2 > 1 { gustPhase2 -= 1 }
            let gust = 0.78 + 0.16 * sin(2 * Float.pi * gustPhase1) + 0.08 * sin(2 * Float.pi * gustPhase2)
            var fl = windFL, fr = windFR
            fl.set(cutoff: windCut * (0.95 + 0.1 * gust), q: 1.1, sampleRate: sr)
            fr.set(cutoff: windCut * (1.05 - 0.1 * gust), q: 1.1, sampleRate: sr)
            let ga = w0 * gust * 0.35, gb = windGain * gust * 0.35
            for i in 0..<n {
                let g = ga + (gb - ga) * Float(i) * invN
                worldL[i] += fl.tick(Self.xorshift(&r)).low * g
                worldR[i] += fr.tick(Self.xorshift(&r)).low * g
            }
            windFL = fl
            windFR = fr
        }

        // ---- Carve hiss + crunchy snow grains ------------------------------------
        if carveGain > 0.0005 || c0 > 0.0005 {
            var f = carveF
            f.set(cutoff: carveCut, q: 0.9, sampleRate: sr)
            let k = f.k
            var grain = carveGrain
            let density = (60 + 700 * absCarve * s + 120 * s + 1100 * edgeBuzz + 500 * skid) * invSR
            let gd = grainDecay
            let pan = min(max(carvePan, -1), 1)
            let pl = (0.5 * (1 - pan)).squareRoot() * 1.414
            let pr = (0.5 * (1 + pan)).squareRoot() * 1.414
            let ga = c0 * 0.22, gb = carveGain * 0.22
            for i in 0..<n {
                if Self.unit(&r) < density { grain = 0.4 + 0.6 * Self.unit(&r) }
                grain *= gd
                let x = f.tick(Self.xorshift(&r)).band * k * (0.6 + 1.1 * grain)
                let g = (ga + (gb - ga) * Float(i) * invN) * x
                worldL[i] += g * pl
                worldR[i] += g * pr
            }
            carveF = f
            carveGrain = grain
        }

        // ---- Low snow roar (board on snow body) ----------------------------------
        if bodyGain > 0.0005 || b0 > 0.0005 {
            var f = bodyF
            f.set(cutoff: 140 + 120 * s, q: 0.8, sampleRate: sr)
            let ga = b0 * 0.9, gb = bodyGain * 0.9
            for i in 0..<n {
                let x = f.tick(Self.xorshift(&r)).low * (ga + (gb - ga) * Float(i) * invN)
                worldL[i] += x
                worldR[i] += x
            }
            bodyF = f
        }

        // ---- Grind: resonant metal (or woody box) scrape with balance chatter -----
        if grindGain > 0.0005 || g0 > 0.0005 {
            var f1 = grind1, f2 = grind2, f3 = grind3, fs = scrapeF
            let sm = (0.92 + 0.16 * s) * pitch
            let box = c.onBox
            if box {
                f1.set(cutoff: 230 * sm, q: 5, sampleRate: sr)
                f2.set(cutoff: 540 * sm, q: 5, sampleRate: sr)
                f3.set(cutoff: 1180 * sm, q: 4, sampleRate: sr)
                fs.set(cutoff: 1300 * pitch, q: 0.7, sampleRate: sr)
            } else {
                f1.set(cutoff: 1240 * sm, q: 22, sampleRate: sr)
                f2.set(cutoff: 2790 * sm, q: 26, sampleRate: sr)
                f3.set(cutoff: 4180 * sm, q: 24, sampleRate: sr)
                fs.set(cutoff: 5200 * pitch, q: 0.8, sampleRate: sr)
            }
            let k1 = f1.k, k2 = f2.k, k3 = f3.k, ks = fs.k
            let resMix: Float = box ? 1.4 : 2.9
            let scrapeMix: Float = (box ? 0.35 : 0.16) * (1 + 1.5 * rough)
            let rateHz = 40 + 40 * rough
            let period = max(1, Int(sr / rateHz))
            var count = chatterCount
            var target = chatterTarget
            var ch = chatter
            let depth = min(0.95, 0.12 + 0.85 * rough)
            let ga = g0, gb = grindGain
            for i in 0..<n {
                count -= 1
                if count <= 0 {
                    count = period
                    target = 1 - depth * Self.unit(&r)
                }
                ch += (target - ch) * 0.02
                let w = Self.xorshift(&r)
                let res = f1.tick(w).band * k1 + f2.tick(w).band * k2 * 0.8 + f3.tick(w).band * k3 * 0.6
                let sc: Float
                if box {
                    sc = fs.tick(w).low
                } else {
                    let t = fs.tick(w)
                    sc = t.band * ks
                }
                let x = (res * resMix + sc * scrapeMix) * ch * (ga + (gb - ga) * Float(i) * invN) * 0.5
                worldL[i] += x
                worldR[i] += x
            }
            grind1 = f1; grind2 = f2; grind3 = f3; scrapeF = fs
            chatterCount = count
            chatterTarget = target
            chatter = ch
        }

        // ---- Rotation whoosh (swells twice per revolution) -----------------------
        if rotGain > 0.0005 || r0 > 0.0005 {
            rotPhase += chunkDur * max(c.rotationRate, 0) / 180
            rotPhase -= rotPhase.rounded(.down)
            let am = 0.3 + 0.7 * (0.5 + 0.5 * sin(2 * Float.pi * rotPhase))
            var f = rotF
            f.set(cutoff: rotCut, q: 1.3, sampleRate: sr)
            let k = f.k
            let ga = r0 * am * 0.5, gb = rotGain * am * 0.5
            for i in 0..<n {
                let x = f.tick(Self.xorshift(&r)).band * k * (ga + (gb - ga) * Float(i) * invN)
                worldL[i] += x
                worldR[i] += x
            }
            rotF = f
        }
        rng = r

        // ---- One-shot voices -----------------------------------------------------
        for vi in 0..<Self.maxVoices where voices[vi].active {
            renderVoice(voices + vi, n: n)
        }

        // ---- Master: slow-mo lowpass on the world bus, crushed UI bus, clip ----
        var ml = masterFL, mr = masterFR
        ml.set(cutoff: masterCut, q: 0.75, sampleRate: sr)
        mr.set(cutoff: masterCut, q: 0.75, sampleRate: sr)
        let mg = masterGain
        var held = uiHeld
        var hc = holdCount
        let worldQ: Float = 2048    // ~12-bit
        let uiQ: Float = 256        // ~9-bit, sample-and-hold at half rate
        for i in 0..<n {
            let l = ml.tick(worldL[i] + 1e-20).low
            let rr = mr.tick(worldR[i] + 1e-20).low
            if hc & 1 == 0 { held = (uiBus[i] * uiQ).rounded() / uiQ }
            hc &+= 1
            var yl = (l + held) * mg
            var yr = (rr + held) * mg
            yl = Self.softClip((yl * worldQ).rounded() / worldQ)
            yr = Self.softClip((yr * worldQ).rounded() / worldQ)
            if let outR {
                outL[i] = yl
                outR[i] = yr
            } else {
                outL[i] = 0.5 * (yl + yr)
            }
        }
        masterFL = ml
        masterFR = mr
        uiHeld = held
        holdCount = hc & 0xFFFF
    }

    /// Padé tanh, flat to about ±0.5, saturating smoothly to ±1.
    @inline(__always)
    static func softClip(_ x: Float) -> Float {
        let c = min(max(x, -3), 3)
        let c2 = c * c
        return c * (27 + c2) / (27 + 9 * c2)
    }

    private func renderVoice(_ v: UnsafeMutablePointer<SynthVoice>, n: Int) {
        var start = 0
        if v.pointee.delaySamples > 0 {
            if v.pointee.delaySamples >= n {
                v.pointee.delaySamples -= n
                return
            }
            start = v.pointee.delaySamples
            v.pointee.delaySamples = 0
        }

        var voice = v.pointee
        let cue = voice.cue
        let outL = cue.toUI ? uiBus : worldL
        let outR = cue.toUI ? uiBus : worldR
        let gl = cue.toUI ? cue.gain : voice.gainL
        let gr = cue.toUI ? 0 : voice.gainR
        let invSR = self.invSR
        let twoPi = 2 * Float.pi
        var r = rng

        if cue.kind == .noise {
            voice.filter.set(cutoff: voice.freq, q: cue.q, sampleRate: sampleRate)
        }
        let k = voice.filter.k
        let clickLen = max(1, Int(0.004 * sampleRate))
        let grainDensity: Float = 700 * invSR
        let gd = grainDecay
        let tla = toneLPa

        var i = start
        while i < n {
            // Envelope: linear attack, hold, exponential decay.
            if voice.age < voice.attackSamples {
                voice.env = Float(voice.age + 1) / Float(voice.attackSamples)
            } else if voice.age >= voice.holdEnd {
                voice.env *= voice.decayMul
            }
            voice.age += 1

            var x: Float
            switch cue.kind {
            case .tone:
                voice.phase += voice.freq * invSR
                if voice.phase >= 1 { voice.phase -= 1 }
                let raw: Float
                if cue.duty > 0 {
                    raw = voice.phase < cue.duty ? 1 : -1
                } else {
                    raw = 4 * abs(voice.phase - 0.5) - 1
                }
                voice.lp += (raw - voice.lp) * tla
                x = voice.lp
            case .thump:
                voice.phase += voice.freq * invSR
                if voice.phase >= 1 { voice.phase -= 1 }
                x = sin(twoPi * voice.phase)
                if voice.age < clickLen {
                    x += Self.xorshift(&r) * cue.texture * (1 - Float(voice.age) / Float(clickLen))
                }
            case .noise:
                let w = Self.xorshift(&r)
                var mod: Float = 1
                if cue.texture > 0 {
                    if Self.unit(&r) < grainDensity { voice.grain = 0.3 + 0.7 * Self.unit(&r) }
                    voice.grain *= gd
                    mod = (1 - cue.texture) + cue.texture * voice.grain * 1.8
                }
                let t = voice.filter.tick(w * mod)
                switch cue.filter {
                case .lowpass: x = t.low
                case .bandpass: x = t.band * k
                case .highpass: x = w * mod - k * t.band - t.low
                }
            case .metal:
                let f = voice.freq * invSR
                voice.p1 += f
                voice.p2 += f * 2.756
                voice.p3 += f * 5.404
                voice.p4 += f * 8.933
                voice.p1 -= voice.p1.rounded(.down)
                voice.p2 -= voice.p2.rounded(.down)
                voice.p3 -= voice.p3.rounded(.down)
                voice.p4 -= voice.p4.rounded(.down)
                if voice.age > voice.holdEnd {
                    voice.e2 *= voice.d2
                    voice.e3 *= voice.d3
                    voice.e4 *= voice.d4
                }
                x = sin(twoPi * voice.p1)
                x += 0.7 * voice.e2 * sin(twoPi * voice.p2)
                x += 0.45 * voice.e3 * sin(twoPi * voice.p3)
                x += 0.3 * voice.e4 * sin(twoPi * voice.p4)
                x *= 0.42
                if voice.age < clickLen {
                    x += Self.xorshift(&r) * cue.texture * (1 - Float(voice.age) / Float(clickLen))
                }
            }
            voice.freq *= voice.glide

            let y = x * voice.env
            outL[i] += y * gl
            if gr != 0 { outR[i] += y * gr }

            if voice.age >= voice.lengthSamples
                || (voice.age > voice.holdEnd && voice.env < 0.0004) {
                voice.active = false
                break
            }
            i += 1
        }
        rng = r
        v.pointee = voice
    }
}
