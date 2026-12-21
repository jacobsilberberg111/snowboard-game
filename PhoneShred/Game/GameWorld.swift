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
    /// Chunked park geometry (terrain, features, props); finishes building in the background.
    let park: ParkRenderer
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
    /// Transition camera: eased 0...1 weights for pipe mode / walls / big air, the
    /// pipe (shape index) it follows, the smoothed direction and anchor height (slope
    /// frame) and the terrain-clip lift.
    private var pipeBlend: Float = 0
    private var pipeShape: Int?
    private var transitionBlend: Float = 0
    private var bigAirBlend: Float = 0
    private var camDirLocal = SIMD3<Float>(0, 0, -1)
    private var camAnchor = SIMD3<Float>(0, 0, 0)
    private var anchorY: Float = 0
    private var clipLift: Float = 0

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
        // Chunks near the start are built now, the rest stream in from background threads.
        park = ParkRenderer(course: course)
        worldRoot.addChildNode(park.root)

        // Rider + shadow + effects.
        worldRoot.addChildNode(shadowNode)
        worldRoot.addChildNode(rider.root)
        worldRoot.addChildNode(fx.node)

        setupEnvironment()
        setupCamera()
    }

    deinit { park.cancel() }

    // MARK: - Per-frame sync

    /// Called every frame on the SceneKit render thread.
    func sync(sim: GameSim, realDt: Double, flipHorizonLock: Bool) {
        park.update()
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

    /// The rail / box being ground (from the sim's current feature, else the nearest).
    private func grindRail(sim: GameSim) -> Rail? {
        if let f = sim.currentFeature, f.source == .rail, f.index >= 0, f.index < course.rails.count {
            return course.rails[f.index]
        }
        let p = sim.position
        var best: (d: Double, i: Int)?
        for i in course.rails(nearX: p.x, z: p.z, radius: 3) {
            let d = course.rails[i].closestPlan(x: p.x, z: p.z).dist
            if best == nil || d < best!.d { best = (d, i) }
        }
        return best.map { course.rails[$0.i] }
    }

    private func isOnBox(sim: GameSim) -> Bool { grindRail(sim: sim)?.isBox ?? false }

    private func updateShadow(sim: GameSim) {
        let p = sim.position
        let ground = surfaceHeight(sim: sim, x: p.x, z: p.z)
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
    private func surfaceHeight(sim: GameSim, x: Double, z: Double) -> Double {
        if sim.isGrinding, let r = grindRail(sim: sim) {
            return r.point(at: r.closestPlan(x: x, z: z).s).y
        }
        var h = course.groundHeight(x: x, z: z)
        // Boxes are wide enough to catch the shadow when flying over them.
        for i in course.rails(nearX: x, z: z, radius: 3) where course.rails[i].isBox {
            let r = course.rails[i]
            let c = r.closestPlan(x: x, z: z)
            if c.dist < r.width / 2 && c.before <= 0 && c.after <= 0 { h = max(h, r.point(at: c.s).y) }
        }
        return h
    }

    /// The pipe / bowl the camera is following (index into `course.shapes`), if any.
    private func updatePipeShape(sim: GameSim) {
        let p = sim.position
        if let f = sim.currentFeature, f.source == .shape, f.index >= 0, f.index < course.shapes.count {
            let k = course.shapes[f.index].kind
            if k == .halfpipe || k == .bowl {
                pipeShape = f.index
                return
            }
            if sim.state != .air { pipeShape = nil }
            return
        }
        guard let i = pipeShape else { return }
        let s = course.shapes[i]
        let inside = p.x > s.minX - 4 && p.x < s.maxX + 4 && p.z > s.minZ - 4 && p.z < s.maxZ + 4
        // Airs out of the pipe keep the pipe camera; riding away from it ends it.
        if !inside || (sim.state != .air && sim.onTransition < 0.02) || sim.state == .bailed { pipeShape = nil }
    }

    private func updateCamera(sim: GameSim, riderLocal: SIMD3<Float>, realDt: Double, flipHorizonLock: Bool,
                              slowMoBlend: Float) {
        let dt = Float(clamp(realDt, 0, 0.1))
        func ease(_ rate: Float) -> Float { 1 - exp(-dt * rate) }
        let h = sim.heading
        let headingLocal = SIMD3<Float>(Float(sin(h)), 0, Float(-cos(h)))
        let up = SIMD3<Float>(0, 1, 0)
        // World up seen from the slope frame (the park is tilted by the slope angle).
        let upLocal = simd_normalize(worldRoot.simdConvertVector(up, from: nil))
        let speed = Float(sim.speed)
        let airborne = sim.state == .air

        // --- Transition state ---
        updatePipeShape(sim: sim)
        let inPipe = pipeShape != nil && sim.state != .bailed && sim.state != .finished
        pipeBlend += ((inPipe ? 1 : 0) - pipeBlend) * ease(inPipe ? 2.5 : 1.6)
        let onTrans = airborne ? transitionBlend : Float(clamp(sim.onTransition, 0, 1))
        transitionBlend += (onTrans - transitionBlend) * ease(5)
        let big: Float = sim.isBigAir ? 1 : 0
        bigAirBlend += (big - bigAirBlend) * ease(big > bigAirBlend ? 2.2 : 1.4)

        // --- Direction (slope frame, horizontal) ---
        var dirTarget = headingLocal
        // On a wall / bank / quarterpipe, drop the part of the heading that climbs
        // the wall: the camera keeps looking along the feature instead of swinging
        // up the face and back round again.
        let su = sim.surfaceUp
        var nh = SIMD3<Float>(Float(su.x), 0, Float(su.z))
        let nl = simd_length(nh)
        if nl > 0.08 && !airborne {
            nh /= nl
            let climb = -simd_dot(dirTarget, nh)
            if climb > 0 { dirTarget += nh * (climb * min(1, transitionBlend * 1.5)) }
        }
        var fallBias = SIMD3<Float>(0, 0, -1)
        fallBias *= 0.35 * transitionBlend
        dirTarget += fallBias
        if let i = pipeShape {
            let s = course.shapes[i]
            let axis = SIMD3<Float>(Float(sin(s.yaw)), 0, Float(-cos(s.yaw)))
            var lateral: SIMD3<Float> = headingLocal - axis * simd_dot(headingLocal, axis)
            lateral *= 0.22
            let pipeDir: SIMD3<Float> = axis + lateral
            dirTarget = dirTarget + (simd_normalize(pipeDir) - dirTarget) * pipeBlend
        }
        if simd_length(dirTarget) < 0.15 { dirTarget = camDirLocal }
        dirTarget = simd_normalize(dirTarget)

        let reset = !hasCameraState || simd_distance(camAnchor, riderLocal) > 30
        if reset {
            camDirLocal = dirTarget
            anchorY = riderLocal.y
            clipLift = 0
            bigAirBlend = 0
            if pipeShape == nil { pipeBlend = 0 }
        } else {
            var dirRate: Float = sim.state == .bailed ? 2 : 9
            dirRate -= 6 * max(transitionBlend, pipeBlend)
            if airborne { dirRate = min(dirRate, 3) }
            camDirLocal = simd_normalize(camDirLocal + (dirTarget - camDirLocal) * ease(max(dirRate, 1.5)))
            // Height lags a little in the air (jumps read as height), stays locked on the snow.
            let rate: Float
            if airborne { rate = riderLocal.y > anchorY ? 4 : 8 }
            else if sim.isGrinding { rate = 20 }
            else { rate = 30 - 18 * max(transitionBlend, pipeBlend) }
            anchorY += (riderLocal.y - anchorY) * ease(rate)
            // Never let it trail more than a few metres.
            anchorY = clampf(anchorY, riderLocal.y - 3, riderLocal.y + 2)
        }
        camAnchor = riderLocal
        let dir = camDirLocal
        let anchor = SIMD3<Float>(riderLocal.x, anchorY, riderLocal.z)

        // --- Normal chase cam (slope frame): low and close; pulls back with speed and on big air. ---
        let back: Float = 3.9 + min(speed, 28) * 0.04 + 3.2 * bigAirBlend
        var posN: SIMD3<Float> = anchor - dir * back
        posN += upLocal * (1.55 + 1.7 * bigAirBlend)
        var lookN: SIMD3<Float> = anchor + dir * (4 + 4 * bigAirBlend)
        lookN += upLocal * (0.5 - 1.1 * bigAirBlend)

        // --- Pipe cam: sits nearer the middle of the pipe, behind along the axis,
        //     looking up at the rider on the wall. ---
        var targetLocal = posN
        var lookLocal = lookN
        if let i = pipeShape, pipeBlend > 0.001 {
            let s = course.shapes[i]
            let l = s.local(x: Double(riderLocal.x), z: Double(riderLocal.z))
            let c = s.point(s: l.s, t: l.t * 0.42)
            var posP = SIMD3<Float>(Float(c.x), 0, Float(c.z))
            posP -= dir * (back + 1.2)
            let g = Float(park.context.ground(Double(posP.x), Double(posP.z)))
            let above = max(0, anchorY - g - 2.2)
            posP.y = g + 2.2 + above * 0.55
            var lookP: SIMD3<Float> = riderLocal + dir * 2.5
            lookP += upLocal * 0.4
            targetLocal = posN + (posP - posN) * pipeBlend
            lookLocal = lookN + (lookP - lookN) * pipeBlend
        }

        var targetPos = worldRoot.simdConvertPosition(targetLocal, to: nil)
        var targetLook = worldRoot.simdConvertPosition(lookLocal, to: nil)
        let riderWorld = worldRoot.simdConvertPosition(riderLocal, to: nil)
        let camDir = simd_normalize(worldRoot.simdConvertVector(dir, to: nil))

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

        if reset || simd_distance(camPos, targetPos) > 30 {
            camPos = targetPos
            camLook = targetLook
            hasCameraState = true
        } else if sim.timeScale < 0.6 || swingBlend > 0.01 {
            // Ease in/out of the slow-mo side angle only.
            swingBlend = sim.timeScale < 0.6 ? 1 : swingBlend * exp(-dt * 6)
            let k = ease(5)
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

        // --- Keep the camera out of the snow: above the ground under it, and with
        //     a clear line of sight to the rider over walls, knuckles and rollers. ---
        let camL = worldRoot.simdConvertPosition(camPos, from: nil)
        func ground(_ p: SIMD3<Float>) -> Float { Float(park.context.ground(Double(p.x), Double(p.z))) }
        var need = ground(camL) + 0.9 - camL.y
        var eye: SIMD3<Float> = riderLocal
        eye.y += 0.8
        for u: Float in [0.3, 0.55, 0.8] {
            let p: SIMD3<Float> = camL + (eye - camL) * u
            need = max(need, (ground(p) + 0.3 - p.y) / (1 - u))
        }
        let liftTarget = clampf(need, 0, 6)
        clipLift += (liftTarget - clipLift) * ease(liftTarget > clipLift ? 25 : 3)

        // Widen the view with speed: the cheapest way to feel fast. Event punches sit
        // on top un-smoothed (they're already shaped), and slow-mo zooms in.
        let fovTarget = 64 + Double(min(speed, 28)) * 0.75 + Double(bigAirBlend) * 5
        baseFov += (fovTarget - baseFov) * Double(ease(4))
        // The sim eases slow-mo in/out; follow it quickly (it's already smooth).
        let slowTarget = max(0, min(slowMoBlend, 1))
        slowBlend += (slowTarget - slowBlend) * ease(10)
        let slowZoom = Double(slowBlend) * 9
        let fov = clamp(baseFov + Double(juice.fovKick) - slowZoom, 45, 100)
        if let cam = cameraNode.camera {
            cam.fieldOfView = CGFloat(fov)
        }

        // Fresh orientation every frame so roll/shake never accumulate. Always world
        // up: the horizon stays level whatever the rider is doing on a wall.
        let dipOffset = up * juice.dip
        let lift = up * clipLift
        cameraNode.simdPosition = camPos + dipOffset + lift
        var look: SIMD3<Float> = camLook + dipOffset * 0.6
        look += lift * 0.35
        cameraNode.simdLook(at: look, up: up, localFront: SIMD3<Float>(0, 0, -1))
        let rollSign: Float = flipHorizonLock ? -1 : 1
        let dutch = slowBlend * Float(rad(5))      // slight dutch angle in slow-mo
        let roll = Float(rad(sim.cameraRoll)) * rollSign + juice.carveRoll * (1 - 0.6 * pipeBlend) + dutch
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
        scene.fogStartDistance = 60
        scene.fogEndDistance = 280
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
        cam.zFar = 340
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
