import SceneKit
import SwiftUI
import UIKit

/// Owns the simulation and the 3D world. The sim is only ever touched on the
/// SceneKit render thread; the UI talks to it through lock-guarded requests.
///
/// Feedback: every frame the sim's `[FeelEvent]` + `FeelState` go straight from
/// the render thread to the haptics and audio engines (each does its own
/// thread hand-off), and are accumulated for the HUD so it sees every event
/// exactly once even though it's published at a lower rate.
final class GameController: NSObject, ObservableObject, SCNSceneRendererDelegate {
    let sim: GameSim
    let world: GameWorld
    let hud = HUDModel()

    /// Settings, read once when the run starts.
    let pixelScale: CGFloat
    let flipHorizonLock: Bool
    private let settings: GameSettings

    /// Feedback engines; nil when switched off in settings.
    private let haptics: HapticsEngine?
    private let audio: AudioEngine?

    // Requests from the main thread (guarded by `lock`).
    private let lock = NSLock()
    private var pendingGrabZone: GrabZone?
    private var pendingRecenter = false
    private var pendingPaused = false
    private var pendingRestart = false

    // Render-thread state.
    private var lastTime: TimeInterval?
    private var frameCount = 0
    private var lastPopupIDs: [Int] = []
    private var finishRecorded = false
    private var lastPublished: HUDSnapshot?
    /// Events since the last HUD publish.
    private var hudEvents: [FeelEvent] = []

    // Main-thread state.
    private var observingAppState = false
    private var feedbackRunning = false

    init(settings: GameSettings) {
        self.settings = settings
        sim = GameSim(course: .standard, settings: settings.simSettings)
        world = GameWorld(course: .standard)
        pixelScale = settings.pixelSize.contentScale
        flipHorizonLock = settings.flipHorizonLock
        haptics = settings.haptics ? HapticsEngine() : nil
        audio = settings.sound ? AudioEngine() : nil
        super.init()
        hud.setBest(settings.bestScore, newBest: false)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        haptics?.stop()
        audio?.stop()
    }

    // MARK: Lifecycle (main thread)

    func start() {
        MotionInput.shared.start()
        UIApplication.shared.isIdleTimerDisabled = true
        if !feedbackRunning {
            feedbackRunning = true
            haptics?.start()
            audio?.start()
        }
        if !observingAppState {
            observingAppState = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(appWillResignActive),
                               name: UIApplication.willResignActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(appDidEnterBackground),
                               name: UIApplication.didEnterBackgroundNotification, object: nil)
            center.addObserver(self, selector: #selector(appWillEnterForeground),
                               name: UIApplication.willEnterForegroundNotification, object: nil)
        }
    }

    func stop() {
        MotionInput.shared.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        if feedbackRunning {
            feedbackRunning = false
            haptics?.stop()
            audio?.stop()
        }
        if observingAppState {
            observingAppState = false
            let center = NotificationCenter.default
            center.removeObserver(self, name: UIApplication.willResignActiveNotification, object: nil)
            center.removeObserver(self, name: UIApplication.didEnterBackgroundNotification, object: nil)
            center.removeObserver(self, name: UIApplication.willEnterForegroundNotification, object: nil)
        }
    }

    @objc private func appWillResignActive() {
        setPaused(true)
    }

    @objc private func appDidEnterBackground() {
        guard feedbackRunning else { return }
        haptics?.suspend()
        audio?.suspend()
    }

    @objc private func appWillEnterForeground() {
        guard feedbackRunning else { return }
        haptics?.resume()
        audio?.resume()
    }

    // MARK: Requests (main thread)

    func setGrabZone(_ zone: GrabZone?) {
        lock.lock()
        pendingGrabZone = zone
        lock.unlock()
    }

    func requestRecenter() {
        lock.lock()
        pendingRecenter = true
        lock.unlock()
    }

    func setPaused(_ paused: Bool) {
        lock.lock()
        pendingPaused = paused
        lock.unlock()
        hud.setPaused(paused)
    }

    func requestRestart() {
        lock.lock()
        pendingRestart = true
        pendingPaused = false
        pendingRecenter = false
        lock.unlock()
        hud.setPaused(false)
        hud.setBest(settings.bestScore, newBest: false)
    }

    // MARK: Render loop (SceneKit render thread)

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        var dt = 1.0 / 60.0
        if let last = lastTime {
            dt = max(0, min(time - last, 0.25))
        }
        lastTime = time

        lock.lock()
        let paused = pendingPaused
        let restart = pendingRestart
        pendingRestart = false
        let zone = pendingGrabZone
        var recenter = false
        if !paused {
            recenter = pendingRecenter
            pendingRecenter = false
        }
        lock.unlock()

        // Always drain, so gestures made while paused don't fire on resume.
        let motion = MotionInput.shared.read()

        var forcePublish = false
        if restart {
            sim.restart()
            finishRecorded = false
            forcePublish = true
            hudEvents.removeAll()
        }

        var events: [FeelEvent] = []
        if !paused {
            var input = SimInput()
            input.gravity = motion.gravity
            input.yawSinceLift = motion.yawSinceLift
            input.inFreefall = motion.inFreefall
            input.events = motion.events
            input.grabZone = zone
            input.recenter = recenter
            input.liftStrength = motion.liftStrength
            input.tossLive = motion.tossLive
            input.rotationRate = motion.rotationRate
            events = sim.step(realDt: dt, input: input)
            // Keep the detector's own tilt neutral in step with the sim's calibration.
            if recenter || events.contains(.go) {
                MotionInput.shared.recalibrate()
            }
        }

        world.sync(sim: sim, realDt: paused ? 0 : dt, flipHorizonLock: flipHorizonLock)

        // Feedback first, every frame, before any HUD throttling.
        let feel = sim.feelState
        let rider = sim.state
        haptics?.update(events: events, feel: feel, rider: rider, paused: paused, dt: dt)
        audio?.update(events: events, feel: feel, rider: rider, paused: paused, dt: dt)
        hudEvents.append(contentsOf: events)

        var finishedScore: Int?
        if sim.state == .finished && !finishRecorded {
            finishRecorded = true
            finishedScore = sim.score
        }

        frameCount &+= 1
        let ids = sim.popups.map { $0.id }
        let popupsChanged = ids != lastPopupIDs
        lastPopupIDs = ids

        let hasEvents = !hudEvents.isEmpty
        let shouldBuild = forcePublish || popupsChanged || hasEvents
            || finishedScore != nil || frameCount % 3 == 0
        guard shouldBuild else { return }

        var snap = HUDSnapshot.make(from: sim, time: time)
        // Exactly the events since the last publish (never a stale batch while paused).
        snap.events = hudEvents
        if !forcePublish, finishedScore == nil, !hasEvents, lastPublished == snap {
            return
        }
        hudEvents.removeAll(keepingCapacity: true)
        lastPublished = snap

        let hud = self.hud
        let settings = self.settings
        DispatchQueue.main.async {
            hud.apply(snap)
            if let score = finishedScore {
                let previousBest = settings.bestScore
                settings.record(score: score)
                hud.setBest(settings.bestScore, newBest: score > previousBest && score > 0)
            }
        }
    }
}
