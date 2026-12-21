import SceneKit
import simd
import UIKit

/// Builds the 3D park (terrain, features, trees, lights, sky, snow) and keeps the
/// rider, blob shadow and chase camera in sync with the simulation.
///
/// Coordinates: everything park-related lives under `worldRoot` in the "slope frame"
/// (run = plane y = 0, downhill = -z). `worldRoot` is tilted by the slope angle so the
/// park points downhill in the real world. The camera lives in world space.
final class GameWorld {
    let scene: SCNScene
    let worldRoot: SCNNode
    let cameraNode: SCNNode
    let rider: RiderNode

    private let course: Course
    private let shadowNode: SCNNode
    private let snowNode: SCNNode
    private let snowSystem: SCNParticleSystem

    // Smoothed camera state (world space).
    private var camPos = SIMD3<Float>(0, 0, 0)
    private var camDir = SIMD3<Float>(0, 0, -1)
    private var swingBlend: Float = 0
    private var slowBlend: Float = 0      // eased 0...1 for slow-mo zoom / dutch angle
    private var camLook = SIMD3<Float>(0, 0, -1)
    private var hasCameraState = false
    private var baseFov: Double = 62

    // Game-feel layers (all pooled, built once).
    private let fx = ParticlesFX()
    private let speedLines = SpeedLines()
    private var juice = CameraJuice()
    private var lastState: RiderState = .countdown
    /// Smoothed "up" the rider stands on (tilts with ramps, landings, rollers, banks).
    private var riderUp = SIMD3<Float>(0, 1, 0)

    init(course: Course) {
        self.course = course
        scene = SCNScene()
        worldRoot = SCNNode()
        cameraNode = SCNNode()
        rider = RiderNode()
        shadowNode = GameWorld.makeShadow()
        snowSystem = GameWorld.makeSnowSystem()
        snowNode = SCNNode()

        worldRoot.name = "worldRoot"
        worldRoot.eulerAngles = SCNVector3(-Float(course.slopeAngle), 0, 0)
        scene.rootNode.addChildNode(worldRoot)

        // Park geometry: chunked terrain shaped by the course, features, props.
        worldRoot.addChildNode(ParkScene.build(course))

        // Rider + shadow + effects.
        worldRoot.addChildNode(shadowNode)
        worldRoot.addChildNode(rider.root)
        worldRoot.addChildNode(fx.node)

        setupEnvironment()
        setupCamera()
    }

    // MARK: - Per-frame sync

    /// Called every frame on the SceneKit render thread.
    func sync(sim: GameSim, realDt: Double, flipHorizonLock: Bool) {
        let p = sim.position
        let riderLocal = SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z))
        rider.root.simdPosition = riderLocal
        let feel = sim.feelState
        let dt = Float(clamp(realDt, 0, 0.1))
        fx.track(riderPos: riderLocal, heading: Float(sim.heading))

        // Teleports (restart / respawn after a bail): drop lingering effects.
        if (sim.state == .countdown && lastState != .countdown) || (lastState == .bailed && sim.state == .riding) {
            fx.reset()
            juice.reset()
            speedLines.reset()
        }
        lastState = sim.state

        // Discrete moments. `frameEvents` persists while paused (step isn't called), so
        // only react when time actually moved this frame.
        if realDt > 0 {
            for e in sim.frameEvents {
                handle(e, sim: sim)
            }
        }

        // Rider animation runs on (mostly) real time so it stays snappy, but eases
        // down with deep slow-mo so the toss moment reads as frozen.
        var motion = RiderMotion()
        motion.carve = feel.onGround ? Float(feel.carve) : 0
        motion.speed01 = Float(feel.speed01)
        motion.grinding = feel.grinding
        motion.balance01 = Float(feel.balance01)
        motion.airborne = feel.airborne
        motion.anticipation = Float(feel.popAnticipation)
        let animDt = dt * Float(max(0.3, min(1, sim.timeScale)))
        rider.apply(pose: sim.pose, heading: sim.heading, motion: motion, dt: animDt)
        tiltRider(sim: sim, dt: dt)

        // Continuous particles.
        var fxIn = ParticlesFX.FrameInput()
        fxIn.riderPos = riderLocal
        fxIn.heading = Float(sim.heading)
        fxIn.carve = Float(feel.carve)
        fxIn.skid = Float(feel.skid)
        fxIn.speed01 = Float(feel.speed01)
        fxIn.onGround = feel.onGround && sim.state == .riding
        if feel.grinding {
            let onBox = isOnBox(sim: sim)
            fxIn.grindingRail = !onBox
            fxIn.grindingBox = onBox
        }
        fxIn.timeScale = Float(sim.timeScale)
        fxIn.dt = dt
        if dt > 0 { fx.update(fxIn) } else { fx.freeze() }

        juice.update(dt: dt, carve: Float(feel.carve), onGround: feel.onGround)
        if feel.edgeChatter > 0.05 {
            juice.holdTrauma(Float(clamp(feel.edgeChatter, 0, 1)) * 0.3)
        }
        let speedIntensity = Float(max(clamp((sim.speed - 17) / 11, 0, 1), feel.speedBoost))
        speedLines.update(dt: dt, intensity: sim.state == .riding || sim.state == .air ? speedIntensity : 0,
                          timeScale: Float(sim.timeScale))

        updateShadow(sim: sim)
        updateCamera(sim: sim, riderLocal: riderLocal, realDt: realDt, flipHorizonLock: flipHorizonLock,
                     slowMoBlend: Float(feel.slowMoBlend))

        // Snow follows the camera (yaw only, so it always falls straight down) and
        // slows down with the sim during slow-mo trick moments.
        var flatFwd = camLook - camPos
        flatFwd.y = 0
        let len = simd_length(flatFwd)
        flatFwd = len > 1e-4 ? flatFwd / len : SIMD3<Float>(0, 0, -1)
        snowNode.simdPosition = camPos + flatFwd * 8 + SIMD3<Float>(0, 6, 0)
        snowSystem.speedFactor = CGFloat(max(0.03, sim.timeScale))
    }

    // MARK: - Event juice

    private func handle(_ e: FeelEvent, sim: GameSim) {
        switch e {
        case .go:
            juice.punchFOV(6)
            speedLines.burst(0.6)
        case .ollie(let strength):
            let s = Float(clamp(strength, 0, 1))
            rider.impulsePop(s)
            juice.punchFOV(2.5 + 3 * s)
            fx.popPuff()
        case .kickerLaunch(let speed):
            let s = Float(clamp(speed / 25, 0, 1))
            rider.impulsePop(1)
            juice.punchFOV(5 + 4 * s)
            juice.addTrauma(0.12)
            speedLines.burst(0.5 + 0.5 * s)
            fx.popPuff()
        case .tossCatch(let quality):
            juice.punchFOV(quality == .bail ? 1 : 4)
        case .land(let quality, let impact):
            let i = Float(clamp(impact, 0, 1))
            rider.impulseLand(i)
            juice.addTrauma(0.14 + 0.36 * i + (quality == .sketchy ? 0.1 : 0))
            juice.kickDip(i)
            juice.punchFOV(-1.5 - 2.5 * i)
            fx.landPuff(i)
            fx.ring(strength: i)
        case .perfectLanding:
            juice.punchFOV(3)
            fx.ring(strength: 1, gold: true)
            fx.trickSparkle(1)
        case .grabStart:
            juice.punchFOV(1.5)
        case .railLock(_, let onBox):
            rider.impulseLand(0.35)
            juice.addTrauma(0.16)
            juice.kickDip(0.2)
            if !onBox { fx.sparkBurst() } else { fx.landPuff(0.1) }
        case .railBalanceWarning(let severity):
            // Continuous warning: hold a tiny tremble, never stack it up.
            juice.holdTrauma(Float(clamp(severity, 0, 1)) * 0.22)
        case .railExit(let popped):
            if popped {
                rider.impulsePop(0.8)
                juice.punchFOV(3.5)
                fx.popPuff()
            }
        case .trickAwarded(_, let points, _, let quality):
            if quality != .sketchy {
                fx.trickSparkle(Float(clamp(Double(points) / 1500, 0, 1)))
            }
        case .perfectPop:
            juice.punchFOV(3)
            speedLines.burst(0.6)
            fx.ring(strength: 0.4, gold: true)
        case .edgeChange(let intensity):
            fx.sprayBurst(Float(clamp(intensity, 0, 1)))
        case .speedBoost(let amount):
            let a = Float(clamp(amount / 3, 0.2, 1))
            juice.punchFOV(3 + 4 * a)
            speedLines.burst(0.5 + 0.5 * a)
        case .namedCombo:
            fx.trickSparkle(1)
            juice.punchFOV(2)
        case .bail(let severity):
            let s = Float(clamp(severity, 0, 1))
            juice.addTrauma(0.4 + 0.3 * s)
            juice.kickDip(0.6 * s)
            juice.punchFOV(-3)
            fx.landPuff(0.6 + 0.4 * s)
            fx.ring(strength: 0.5)
        default:
            break
        }
    }

    /// Stands the rider on the surface: pitched up a ramp, down a landing, leaned
    /// into a bank. In the air it eases back upright.
    private func tiltRider(sim: GameSim, dt: Float) {
        let worldUpLocal = SIMD3<Float>(0, 1, 0)
        let target: SIMD3<Float>
        let rate: Float
        switch sim.state {
        case .riding, .grind, .countdown, .finished:
            let u = sim.surfaceUp
            target = SIMD3<Float>(Float(u.x), Float(u.y), Float(u.z))
            rate = 30
        case .air:
            target = worldUpLocal
            rate = 2.5
        case .bailed:
            target = worldUpLocal
            rate = 6
        }
        let len = simd_length(target)
        let t = len > 1e-4 ? target / len : worldUpLocal
        riderUp = simd_normalize(riderUp + (t - riderUp) * (1 - exp(-dt * rate)))
        let yaw = simd_quatf(angle: Float(-sim.heading), axis: worldUpLocal)
        rider.root.simdOrientation = simd_quatf(from: worldUpLocal, to: riderUp) * yaw
    }

    private func isOnBox(sim: GameSim) -> Bool {
        let p = sim.position
        var best = Double.greatestFiniteMagnitude
        var box = false
        for r in course.rails where p.z <= r.zStart + 0.5 && p.z >= r.zEnd - 0.5 {
            let d = abs(p.x - r.x)
            if d < best {
                best = d
                box = r.isBox
            }
        }
        return box
    }

    private func updateShadow(sim: GameSim) {
        let p = sim.position
        let ground = surfaceHeight(x: p.x, z: p.z, grinding: sim.isGrinding)
        let above = max(0, p.y - ground)

        let up = SIMD3<Float>(0, 1, 0)
        var q = simd_quatf(angle: -Float(sim.heading), axis: up)
        var lift: Float = 0.03
        // Lay the blob along whatever is under it: ramps, landings, rollers, banks.
        if !sim.isGrinding {
            let n = course.surfaceNormal(x: p.x, z: p.z, eps: 0.3)
            let nf = simd_normalize(SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z)))
            q = simd_quatf(from: up, to: nf) * q
            if nf.y < 0.995 { lift = 0.06 }
        }
        let s = Float(max(0.45, 1 - above * 0.09))
        shadowNode.simdPosition = SIMD3<Float>(Float(p.x), Float(ground) + lift, Float(p.z))
        shadowNode.simdOrientation = q
        shadowNode.simdScale = SIMD3<Float>(s, 1, 2.2 * s)
        shadowNode.opacity = CGFloat(0.35 * max(0.4, 1 - above * 0.08))
    }

    /// Height of whatever the shadow should land on below (x, z).
    private func surfaceHeight(x: Double, z: Double, grinding: Bool) -> Double {
        var h = course.groundHeight(x: x, z: z)
        if grinding {
            // Use the nearest rail/box that spans this z.
            var bestDist = Double.greatestFiniteMagnitude
            for r in course.rails where z <= r.zStart && z >= r.zEnd && abs(x - r.x) < bestDist {
                bestDist = abs(x - r.x)
                h = r.height(atZ: z)
            }
        } else {
            // Boxes are wide enough to catch the shadow when flying over them.
            for r in course.rails where r.isBox && z <= r.zStart && z >= r.zEnd && abs(x - r.x) < r.width / 2 {
                h = max(h, r.height(atZ: z))
            }
        }
        return h
    }

    private func updateCamera(sim: GameSim, riderLocal: SIMD3<Float>, realDt: Double, flipHorizonLock: Bool,
                              slowMoBlend: Float) {
        let dt = Float(clamp(realDt, 0, 0.1))
        let h = sim.heading
        let dirLocal = SIMD3<Float>(Float(sin(h)), 0, Float(-cos(h)))

        let riderWorld = worldRoot.simdConvertPosition(riderLocal, to: nil)
        let dirWorld = simd_normalize(worldRoot.simdConvertVector(dirLocal, to: nil))
        let up = SIMD3<Float>(0, 1, 0)

        // Only the camera's DIRECTION is smoothed; its position stays locked to the
        // rider. Smoothing position made the camera trail metres behind at speed,
        // which felt laggy and mushy.
        if !hasCameraState || simd_distance(camPos, riderWorld) > 30 {
            camDir = dirWorld
        } else {
            let dirRate: Float = sim.state == .bailed ? 2 : 9
            camDir = simd_normalize(camDir + (dirWorld - camDir) * (1 - exp(-dt * dirRate)))
        }

        // Low, close chase cam; it pulls back a little as you go faster.
        let speed = Float(sim.speed)
        // (Vector maths kept to one operator per term: long SIMD expressions with
        // literals are very slow for the type checker.)
        let back: Float = 3.9 + min(speed, 28) * 0.04
        var targetPos: SIMD3<Float> = riderWorld - camDir * back
        targetPos += up * Float(1.55)
        var targetLook: SIMD3<Float> = riderWorld + camDir * Float(4)
        targetLook += up * Float(0.5)

        if sim.timeScale < 0.6 {
            // Slow-mo trick moment: swing out to a three-quarter side angle.
            let side = simd_normalize(simd_cross(camDir, up))
            var swingPos: SIMD3<Float> = riderWorld - camDir * Float(2.2)
            swingPos += side * Float(3.5)
            swingPos += up * Float(1.3)
            targetPos = swingPos
            var swingLook: SIMD3<Float> = riderWorld + camDir * Float(0.8)
            swingLook += up * Float(0.3)
            targetLook = swingLook
        }

        if !hasCameraState || simd_distance(camPos, targetPos) > 30 {
            camPos = targetPos
            camLook = targetLook
            hasCameraState = true
        } else if sim.timeScale < 0.6 || swingBlend > 0.01 {
            // Ease in/out of the slow-mo side angle only.
            swingBlend = sim.timeScale < 0.6 ? 1 : swingBlend * exp(-dt * 6)
            let k = 1 - exp(-dt * 5)
            camPos += (targetPos - camPos) * k
            camLook += (targetLook - camLook) * k
            if sim.timeScale >= 0.6 {
                camPos = camPos + (targetPos - camPos) * (1 - swingBlend)
                camLook = camLook + (targetLook - camLook) * (1 - swingBlend)
            }
        } else {
            camPos = targetPos
            camLook = targetLook
        }

        // Widen the view with speed: the cheapest way to feel fast. Event punches sit
        // on top un-smoothed (they're already shaped), and slow-mo zooms in.
        let fovTarget = 64 + Double(min(speed, 28)) * 0.75
        baseFov += (fovTarget - baseFov) * Double(1 - exp(-dt * 4))
        // The sim eases slow-mo in/out; follow it quickly (it's already smooth).
        let slowTarget = max(0, min(slowMoBlend, 1))
        slowBlend += (slowTarget - slowBlend) * (1 - exp(-dt * 10))
        let slowZoom = Double(slowBlend) * 9
        let fov = clamp(baseFov + Double(juice.fovKick) - slowZoom, 45, 100)
        if let cam = cameraNode.camera {
            cam.fieldOfView = CGFloat(fov)
        }

        // Fresh orientation every frame so roll/shake never accumulate.
        let dipOffset = up * juice.dip
        cameraNode.simdPosition = camPos + dipOffset
        cameraNode.simdLook(at: camLook + dipOffset * 0.6, up: up, localFront: SIMD3<Float>(0, 0, -1))
        let rollSign: Float = flipHorizonLock ? -1 : 1
        let dutch = slowBlend * Float(rad(5))      // slight dutch angle in slow-mo
        let roll = Float(rad(sim.cameraRoll)) * rollSign + juice.carveRoll + dutch
        cameraNode.simdLocalRotate(by: simd_quatf(angle: roll, axis: SIMD3<Float>(0, 0, 1)))
        if juice.trauma > 0.001 {
            cameraNode.simdLocalRotate(by: juice.shakeRotation)
        }
    }

    // MARK: - Environment / camera setup

    private func setupEnvironment() {
        // Sky panorama (equirectangular 2:1), crisp pixels.
        scene.background.contents = PixelImages.sky
        scene.background.magnificationFilter = .nearest
        scene.background.minificationFilter = .nearest
        scene.background.mipFilter = .none

        // Fog fades the park into the sky's horizon haze.
        scene.fogStartDistance = 50
        scene.fogEndDistance = 240
        scene.fogDensityExponent = 1
        scene.fogColor = GameWorld.uiColor(ArtGenerator.fog)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.color = UIColor(red: 0.45, green: 0.5, blue: 0.75, alpha: 1)
        ambient.intensity = 1000
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let moon = SCNLight()
        moon.type = .directional
        moon.color = UIColor(red: 0.85, green: 0.9, blue: 1.0, alpha: 1)
        moon.intensity = 800
        moon.castsShadow = false
        let moonNode = SCNNode()
        moonNode.light = moon
        // Directional lights shine along their local -z: tilt it down and off to one side.
        moonNode.eulerAngles = SCNVector3(-0.9, 0.6, 0)
        scene.rootNode.addChildNode(moonNode)
    }

    private func setupCamera() {
        let cam = SCNCamera()
        cam.fieldOfView = 62
        cam.zNear = 0.1
        cam.zFar = 300
        cam.automaticallyAdjustsZRange = false
        cameraNode.camera = cam
        cameraNode.name = "camera"
        scene.rootNode.addChildNode(cameraNode)

        // Speed lines ride along with the camera.
        cameraNode.addChildNode(speedLines.node)

        // Falling snow: emitter is moved with the camera in `sync`, particles live in world space.
        snowNode.addParticleSystem(snowSystem)
        scene.rootNode.addChildNode(snowNode)

        // Reasonable starting pose before the first sync.
        let start = worldRoot.simdConvertPosition(SIMD3<Float>(0, 0, Float(course.startZ)), to: nil)
        cameraNode.simdPosition = start + SIMD3<Float>(0, 2.4, 5.2)
        cameraNode.simdLook(at: start, up: SIMD3<Float>(0, 1, 0), localFront: SIMD3<Float>(0, 0, -1))
    }

    private static func makeSnowSystem() -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.particleImage = PixelImages.snowflake
        ps.loops = true
        ps.birthRate = 260
        ps.emissionDuration = 1
        ps.particleLifeSpan = 5
        ps.particleLifeSpanVariation = 1
        ps.emitterShape = SCNBox(width: 30, height: 1, length: 30, chamferRadius: 0)
        ps.birthLocation = .volume
        ps.birthDirection = .constant
        ps.emittingDirection = SCNVector3(0, -1, 0)
        ps.spreadingAngle = 12
        ps.particleVelocity = 2.2
        ps.particleVelocityVariation = 0.8
        ps.acceleration = SCNVector3(0.3, 0, 0)
        ps.particleSize = 0.06
        ps.particleSizeVariation = 0.02
        ps.particleColor = .white
        ps.isLightingEnabled = false
        ps.isLocal = false
        ps.blendMode = .alpha
        return ps
    }

    private static func makeShadow() -> SCNNode {
        let cyl = SCNCylinder(radius: 0.55, height: 0.01)
        cyl.radialSegmentCount = 12
        let m = SCNMaterial()
        m.diffuse.contents = UIColor(red: 0.02, green: 0.03, blue: 0.1, alpha: 1)
        m.lightingModel = .constant
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = true
        cyl.materials = [m]
        let node = SCNNode(geometry: cyl)
        node.name = "blobShadow"
        node.opacity = 0.35
        node.renderingOrder = 10
        node.castsShadow = false
        return node
    }

    // MARK: - Helpers

    private static func uiColor(_ c: RGB) -> UIColor {
        UIColor(red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }
}
