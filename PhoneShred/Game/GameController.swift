import SceneKit
import SwiftUI
import UIKit

/// Owns the simulation and the 3D world. The sim is only ever touched on the
/// SceneKit render thread; the UI talks to it through lock-guarded requests.
final class GameController: NSObject, ObservableObject, SCNSceneRendererDelegate {
    let sim: GameSim
    let world: GameWorld
    let hud = HUDModel()

    /// Settings, read once when the run starts.
    let pixelScale: CGFloat
    let flipHorizonLock: Bool
    private let hapticsEnabled: Bool
    private let settings: GameSettings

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

    private var observingAppState = false

    init(settings: GameSettings) {
        self.settings = settings
        sim = GameSim(course: .standard, settings: settings.simSettings)
        world = GameWorld(course: .standard)
        pixelScale = settings.pixelSize.contentScale
        flipHorizonLock = settings.flipHorizonLock
        hapticsEnabled = settings.haptics
        super.init()
        hud.setBest(settings.bestScore, newBest: false)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Lifecycle (main thread)

    func start() {
        MotionInput.shared.start()
        UIApplication.shared.isIdleTimerDisabled = true
        if !observingAppState {
            observingAppState = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(appWillResignActive),
                name: UIApplication.willResignActiveNotification,
                object: nil
            )
        }
    }

    func stop() {
        MotionInput.shared.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        if observingAppState {
            observingAppState = false
            NotificationCenter.default.removeObserver(self, name: UIApplication.willResignActiveNotification, object: nil)
        }
    }

    @objc private func appWillResignActive() {
        setPaused(true)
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
        }

        world.sync(sim: sim, realDt: paused ? 0 : dt, flipHorizonLock: flipHorizonLock)

        var finishedScore: Int?
        if sim.state == .finished && !finishRecorded {
            finishRecorded = true
            finishedScore = sim.score
        }

        frameCount &+= 1
        let ids = sim.popups.map { $0.id }
        let popupsChanged = ids != lastPopupIDs
        lastPopupIDs = ids

        let shouldBuild = forcePublish || popupsChanged || !events.isEmpty
            || finishedScore != nil || frameCount % 3 == 0
        guard shouldBuild else { return }

        let snap = HUDSnapshot.make(from: sim, time: time)
        let toPlay: [FeelEvent] = hapticsEnabled ? events : []
        if !forcePublish, finishedScore == nil, toPlay.isEmpty, lastPublished == snap {
            return
        }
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
            for h in toPlay {
                GameController.play(h)
            }
        }
    }

    // MARK: Haptics (main thread)

    /// Placeholder mapping; replaced by the feedback engine.
    private static func play(_ e: FeelEvent) {
        switch e {
        case .ollie, .tossCatch, .grabStart:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .go, .kickerLaunch, .land, .railLock:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .bail:
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case .finish, .trickAwarded:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        default:
            break
        }
    }
}
