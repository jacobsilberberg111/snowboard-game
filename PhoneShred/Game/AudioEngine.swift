import AVFoundation
import Foundation
import os

/// Lock-guarded hand-off between the game (SceneKit render thread, writer)
/// and the Core Audio I/O thread (reader). The writer takes the lock briefly
/// ~60 times a second; the audio thread only ever *tries* the lock, so it can
/// never block — if the game holds it, the synth keeps last frame's controls
/// and picks the cues up on the next buffer (~5 ms later).
final class AudioMailbox {
    static let capacity = 128

    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private let ring: UnsafeMutablePointer<AudioCue>
    private var head = 0
    private var count = 0
    private var controls = AudioControls()
    private var accepting = false

    init() {
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        ring = .allocate(capacity: Self.capacity)
        ring.initialize(repeating: AudioCue(), count: Self.capacity)
    }

    deinit {
        ring.deinitialize(count: Self.capacity)
        ring.deallocate()
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    /// Game side. Cues are dropped while the engine isn't running, so nothing
    /// stale plays in a burst when it comes back.
    func post(_ c: AudioControls, cues: [AudioCue]) {
        os_unfair_lock_lock(lock)
        controls = c
        if accepting {
            for cue in cues where count < Self.capacity {
                ring[(head + count) % Self.capacity] = cue
                count += 1
            }
        }
        os_unfair_lock_unlock(lock)
    }

    func setAccepting(_ on: Bool) {
        os_unfair_lock_lock(lock)
        accepting = on
        if !on {
            head = 0
            count = 0
        }
        os_unfair_lock_unlock(lock)
    }

    /// Audio thread. Never blocks, never allocates.
    func drain(into synth: AudioSynth) {
        guard os_unfair_lock_trylock(lock) else { return }
        synth.setControls(controls)
        while count > 0 {
            synth.trigger(ring[head])
            head = (head + 1) % Self.capacity
            count -= 1
        }
        os_unfair_lock_unlock(lock)
    }
}

/// Fully procedural game audio: one AVAudioSourceNode running `AudioSynth`.
///
/// Session: `.ambient`. It mixes with whatever the player has playing (a lot
/// of people ride to their own music) and honours the silent switch, which is
/// what players expect from a game; `.playback + .mixWithOthers` would blare
/// through the silent switch on a bus. Nothing else in the app uses audio.
///
/// Threads: `start/stop/suspend/resume` are called on main and hop to a
/// private serial queue that owns the AVAudioEngine and AVAudioSession work.
/// `update` is called on the SceneKit render thread.
final class AudioEngine {
    private let control = DispatchQueue(label: "com.phoneshred.audio", qos: .userInitiated)
    private let mailbox = AudioMailbox()

    // Render-thread state.
    private let director = AudioDirector()
    private var cueScratch: [AudioCue] = []

    // Control-queue state.
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var wantRunning = false
    private var suspended = false
    private var sessionObservers: [NSObjectProtocol] = []
    private var engineObserver: NSObjectProtocol?

    init() {
        cueScratch.reserveCapacity(64)
    }

    deinit {
        for o in sessionObservers { NotificationCenter.default.removeObserver(o) }
        if let o = engineObserver { NotificationCenter.default.removeObserver(o) }
        engine?.stop()
    }

    // MARK: Lifecycle (any thread; work happens on `control`)

    func start() {
        control.async { [self] in
            wantRunning = true
            suspended = false
            installSessionObservers()
            startEngine()
        }
    }

    func stop() {
        control.async { [self] in
            wantRunning = false
            teardownEngine()
            removeSessionObservers()
        }
    }

    /// App went to the background.
    func suspend() {
        control.async { [self] in
            suspended = true
            mailbox.setAccepting(false)
            engine?.pause()
        }
    }

    /// App came back to the foreground.
    func resume() {
        control.async { [self] in
            suspended = false
            startEngine()
        }
    }

    // MARK: Per frame (SceneKit render thread)

    func update(events: [FeelEvent], feel: FeelState, rider: RiderState, paused: Bool, dt: Double) {
        let c = director.controls(feel: feel, rider: rider, paused: paused)
        cueScratch.removeAll(keepingCapacity: true)
        director.cues(for: events, feel: feel, dt: dt, into: &cueScratch)
        mailbox.post(c, cues: cueScratch)
    }

    // MARK: Engine (control queue)

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient, mode: .default, options: [])
            // ~5 ms buffers keep pops and thuds tight against the haptics.
            try? session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
        } catch {
            NSLog("PhoneShred audio session error: \(error)")
        }
    }

    private func startEngine() {
        guard wantRunning, !suspended else { return }
        configureSession()
        if engine == nil { buildEngine() }
        guard let e = engine else { return }
        if e.isRunning {
            mailbox.setAccepting(true)
            return
        }
        do {
            e.prepare()
            try e.start()
            mailbox.setAccepting(true)
        } catch {
            // Formats can go stale after route changes; rebuild once.
            teardownEngine()
            buildEngine()
            do {
                try engine?.start()
                mailbox.setAccepting(true)
            } catch {
                NSLog("PhoneShred audio engine failed to start: \(error)")
                teardownEngine()
            }
        }
    }

    private func buildEngine() {
        let e = AVAudioEngine()
        let hw = e.outputNode.outputFormat(forBus: 0)
        let rate = hw.sampleRate > 0 ? hw.sampleRate : 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }

        let synth = AudioSynth(sampleRate: rate)
        let mailbox = self.mailbox
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList -> OSStatus in
            mailbox.drain(into: synth)
            let abl = UnsafeMutableAudioBufferListPointer(bufferList)
            guard abl.count > 0, let left = abl[0].mData?.assumingMemoryBound(to: Float.self) else {
                return noErr
            }
            let right: UnsafeMutablePointer<Float>? = abl.count > 1
                ? abl[1].mData?.assumingMemoryBound(to: Float.self)
                : nil
            synth.render(frameCount: Int(frameCount), left: left, right: right)
            return noErr
        }
        e.attach(node)
        e.connect(node, to: e.mainMixerNode, format: format)
        e.mainMixerNode.outputVolume = 1

        engineObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: e, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            // Output format changed (headphones, Bluetooth...). The engine has
            // stopped; rebuild at the new hardware rate.
            self.control.async {
                self.teardownEngine()
                self.startEngine()
            }
        }
        engine = e
        sourceNode = node
    }

    private func teardownEngine() {
        mailbox.setAccepting(false)
        if let o = engineObserver {
            NotificationCenter.default.removeObserver(o)
            engineObserver = nil
        }
        if let e = engine {
            e.stop()
            if let n = sourceNode { e.detach(n) }
        }
        engine = nil
        sourceNode = nil
    }

    // MARK: Session notifications

    private func installSessionObservers() {
        guard sessionObservers.isEmpty else { return }
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        sessionObservers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: nil
        ) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            self.control.async {
                switch type {
                case .began:
                    // System already stopped the engine (call, Siri, alarm...).
                    self.mailbox.setAccepting(false)
                case .ended:
                    self.startEngine()
                @unknown default:
                    break
                }
            }
        })

        sessionObservers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.control.async {
                // Usually handled by the configuration-change rebuild; this
                // catches routes that stop the engine without one.
                if let e = self.engine, !e.isRunning { self.startEngine() }
            }
        })

        sessionObservers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.control.async {
                // Every audio object is invalid now: start from scratch.
                if let o = self.engineObserver {
                    NotificationCenter.default.removeObserver(o)
                    self.engineObserver = nil
                }
                self.engine = nil
                self.sourceNode = nil
                self.mailbox.setAccepting(false)
                self.startEngine()
            }
        })
    }

    private func removeSessionObservers() {
        for o in sessionObservers { NotificationCenter.default.removeObserver(o) }
        sessionObservers.removeAll()
    }
}
