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

        // Park geometry.
        worldRoot.addChildNode(GameWorld.makeTerrain(course))
        for k in course.kickers {
            worldRoot.addChildNode(GameWorld.makeKicker(k))
        }
        for r in course.rails {
            worldRoot.addChildNode(GameWorld.makeRail(r))
        }
        worldRoot.addChildNode(GameWorld.makeScenery(course))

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

        var y = Float(ground) + 0.02
        var q = simd_quatf(angle: -Float(sim.heading), axis: SIMD3<Float>(0, 1, 0))
        // Lay the blob along the ramp when we're over a kicker.
        if !sim.isGrinding, let k = course.kicker(atX: p.x, z: p.z) {
            let tilt = simd_quatf(angle: Float(atan(k.rampSlope)), axis: SIMD3<Float>(1, 0, 0))
            q = tilt * q
            y += 0.03
        }
        let s = Float(max(0.45, 1 - above * 0.09))
        shadowNode.simdPosition = SIMD3<Float>(Float(p.x), y, Float(p.z))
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
                h = r.height
            }
        } else {
            // Boxes are wide enough to catch the shadow when flying over them.
            for r in course.rails where r.isBox && z <= r.zStart && z >= r.zEnd && abs(x - r.x) < r.width / 2 {
                h = max(h, r.height)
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
        let back = 3.9 + min(speed, 28) * 0.04
        var targetPos = riderWorld - camDir * back + up * 1.55
        var targetLook = riderWorld + camDir * 4 + up * 0.5

        if sim.timeScale < 0.6 {
            // Slow-mo trick moment: swing out to a three-quarter side angle.
            let side = simd_normalize(simd_cross(camDir, up))
            targetPos = riderWorld - camDir * 2.2 + side * 3.5 + up * 1.3
            targetLook = riderWorld + camDir * 0.8 + up * 0.3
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
        cam.zFar = 400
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

    // MARK: - Terrain

    private static func makeTerrain(_ course: Course) -> SCNNode {
        let xs = Array(stride(from: -40.0, through: 40.0, by: 2.5))
        let zs = Array(stride(from: 30.0, through: course.finishZ - 60, by: -2.5))
        var rng = SeededRandom(seed: 0x51_0E_5E)

        // Shared heights per grid point (vertices are unshared per triangle for flat shading).
        var heights = [[Double]](repeating: [Double](repeating: 0, count: xs.count), count: zs.count)
        for j in zs.indices {
            for i in xs.indices {
                let x = xs[i]
                let onRun = abs(x) <= course.halfWidth
                // Run noise is biased downward so the board never clips into bumps.
                let noise = onRun ? rng.range(-0.04, 0.015) : rng.range(-0.35, 0.35)
                heights[j][i] = course.bankHeight(x: x) + noise
            }
        }

        var mesh = Mesh()
        for j in 0..<(zs.count - 1) {
            for i in 0..<(xs.count - 1) {
                let x0 = Float(xs[i]), x1 = Float(xs[i + 1])
                let z0 = Float(zs[j]), z1 = Float(zs[j + 1])
                let p00 = SIMD3<Float>(x0, Float(heights[j][i]), z0)
                let p10 = SIMD3<Float>(x1, Float(heights[j][i + 1]), z0)
                let p01 = SIMD3<Float>(x0, Float(heights[j + 1][i]), z1)
                let p11 = SIMD3<Float>(x1, Float(heights[j + 1][i + 1]), z1)

                let cx = (xs[i] + xs[i + 1]) / 2
                let cz = (zs[j] + zs[j + 1]) / 2
                let c1 = terrainColor(course, cx: cx, cz: cz, i: i, j: j, rng: &rng)
                let c2 = terrainColor(course, cx: cx, cz: cz, i: i, j: j, rng: &rng)

                // Alternate the diagonal for a less regular low-poly look.
                if (i + j) % 2 == 0 {
                    mesh.upTri(p00, p10, p11, color: c1)
                    mesh.upTri(p00, p11, p01, color: c2)
                } else {
                    mesh.upTri(p00, p10, p01, color: c1)
                    mesh.upTri(p10, p11, p01, color: c2)
                }
            }
        }

        let m = SCNMaterial()
        m.diffuse.contents = UIColor.white
        m.lightingModel = .lambert
        m.isDoubleSided = true
        let node = SCNNode(geometry: mesh.geometry(material: m))
        node.name = "terrain"
        return node
    }

    private static func terrainColor(_ course: Course, cx: Double, cz: Double, i: Int, j: Int,
                                     rng: inout SeededRandom) -> SIMD3<Float> {
        let hw = course.halfWidth
        let v = Float(rng.range(-0.03, 0.03))
        let checker: Float = (i + j) % 2 == 0 ? 0.975 : 1.0

        // Pale-blue dye line marking the edge of the run.
        if abs(abs(cx) - hw) < 1.25 {
            return SIMD3<Float>(0.55 + v, 0.70 + v, 1.0)
        }
        if abs(cx) < hw {
            // Red finish line.
            if cz < course.finishZ && cz > course.finishZ - 2.5 {
                return SIMD3<Float>(0.85 + v, 0.16, 0.2)
            }
            return SIMD3<Float>(0.86 + v, 0.90 + v, 1.0) * checker
        }
        // Banks: bluer and a touch darker, with stronger variation.
        let bv = Float(rng.range(-0.05, 0.05))
        return SIMD3<Float>(0.74 + bv, 0.81 + bv, 0.97 + bv * 0.5) * checker
    }

    // MARK: - Features

    private static func makeKicker(_ k: Kicker) -> SCNNode {
        let w2 = Float(k.width / 2)
        let x = Float(k.x)
        let h = Float(k.height)
        let zs = Float(k.zStart)
        let zl = Float(k.zLip)

        let a = SIMD3<Float>(x - w2, 0, zs)   // uphill left (ramp foot)
        let b = SIMD3<Float>(x + w2, 0, zs)   // uphill right
        let c = SIMD3<Float>(x - w2, h, zl)   // lip left
        let d = SIMD3<Float>(x + w2, h, zl)   // lip right
        let e = SIMD3<Float>(x - w2, 0, zl)   // base of back face, left
        let f = SIMD3<Float>(x + w2, 0, zl)   // base of back face, right

        let top = SIMD3<Float>(0.92, 0.95, 1.0)
        let side = SIMD3<Float>(0.62, 0.68, 0.88)
        let back = SIMD3<Float>(0.55, 0.60, 0.82)

        var mesh = Mesh()
        let topNormal = simd_normalize(SIMD3<Float>(0, Float(k.length), h))
        mesh.quad(a, b, d, c, normal: topNormal, color: top)
        mesh.tri(a, c, e, normal: SIMD3<Float>(-1, 0, 0), color: side)
        mesh.tri(b, d, f, normal: SIMD3<Float>(1, 0, 0), color: side)
        mesh.quad(e, c, d, f, normal: SIMD3<Float>(0, 0, -1), color: back)

        let m = SCNMaterial()
        m.diffuse.contents = UIColor.white
        m.lightingModel = .lambert
        m.isDoubleSided = true
        let node = SCNNode(geometry: mesh.geometry(material: m))
        node.name = "kicker"

        // Bright lip stripe lying on the ramp right at the lip.
        let stripe = SCNNode(geometry: SCNBox(width: CGFloat(k.width) + 0.02, height: 0.05, length: 0.3, chamferRadius: 0))
        stripe.geometry?.materials = [flat(1.0, 0.5, 0.1)]
        stripe.eulerAngles = SCNVector3(Float(atan(k.rampSlope)), 0, 0)
        stripe.simdPosition = SIMD3<Float>(x, h - 0.02, zl + 0.15)
        node.addChildNode(stripe)

        // Blue trim along the top of the back face.
        let trim = SCNNode(geometry: SCNBox(width: CGFloat(k.width) + 0.02, height: 0.12, length: 0.04, chamferRadius: 0))
        trim.geometry?.materials = [flat(0.15, 0.35, 0.95)]
        trim.simdPosition = SIMD3<Float>(x, h - 0.08, zl - 0.01)
        node.addChildNode(trim)
        return node
    }

    private static func makeRail(_ r: Rail) -> SCNNode {
        let group = SCNNode()
        group.name = r.isBox ? "box" : "rail"
        group.simdPosition = SIMD3<Float>(Float(r.x), 0, Float((r.zStart + r.zEnd) / 2))
        let len = CGFloat(r.length)
        let height = Float(r.height)

        if r.isBox {
            let slab = SCNNode(geometry: SCNBox(width: CGFloat(r.width), height: 0.06, length: len, chamferRadius: 0))
            slab.geometry?.materials = [flat(0.98, 0.95, 0.78)]
            slab.simdPosition = SIMD3<Float>(0, height - 0.03, 0)
            group.addChildNode(slab)

            let bodyH = max(0.02, height - 0.06)
            let body = SCNNode(geometry: SCNBox(width: CGFloat(r.width) * 0.9, height: CGFloat(bodyH),
                                                length: len * 0.98, chamferRadius: 0))
            body.geometry?.materials = [flat(0.12, 0.16, 0.42)]
            body.simdPosition = SIMD3<Float>(0, bodyH / 2, 0)
            group.addChildNode(body)
        } else {
            let steel = flat(0.7, 0.75, 0.85)
            let bar = SCNNode(geometry: SCNBox(width: CGFloat(r.width), height: 0.08, length: len, chamferRadius: 0))
            bar.geometry?.materials = [steel]
            bar.simdPosition = SIMD3<Float>(0, height - 0.04, 0)
            group.addChildNode(bar)

            let half = Float(r.length / 2) - 0.6
            let legGeo = SCNCylinder(radius: 0.035, height: CGFloat(height))
            legGeo.radialSegmentCount = 6
            legGeo.materials = [flat(0.35, 0.38, 0.5)]
            for lz in [-half, 0, half] {
                let leg = SCNNode(geometry: legGeo)
                leg.simdPosition = SIMD3<Float>(0, height / 2, lz)
                group.addChildNode(leg)
            }
        }
        return group
    }

    // MARK: - Scenery (trees, poles, finish arch) — flattened into one node

    private static func makeScenery(_ course: Course) -> SCNNode {
        let container = SCNNode()
        let slope = Float(course.slopeAngle)
        let tree = makeTreeTemplate()
        var rng = SeededRandom(seed: 0x7EE5)

        for _ in 0..<120 {
            let sideSign: Double = rng.unit() < 0.5 ? -1 : 1
            let x = sideSign * rng.range(19, 40)
            let z = rng.range(course.finishZ - 50, 20)
            let s = Float(rng.range(0.7, 1.4))
            let yaw = Float(rng.range(0, 2 * Double.pi))
            let t = tree.clone()
            t.simdPosition = SIMD3<Float>(Float(x), Float(course.bankHeight(x: x)) - 0.4, Float(z))
            t.simdScale = SIMD3<Float>(repeating: s)
            // +slope cancels worldRoot's tilt so trees stand vertical in the world.
            t.eulerAngles = SCNVector3(slope, yaw, 0)
            container.addChildNode(t)
        }

        // Orange edge poles every 25 m on both sides of the run.
        let poleGeo = SCNCylinder(radius: 0.06, height: 1.8)
        poleGeo.radialSegmentCount = 6
        poleGeo.materials = [flat(1.0, 0.48, 0.1)]
        let poleX = course.halfWidth + 0.5
        for z in stride(from: course.startZ, through: course.finishZ, by: -25.0) {
            for sx in [-poleX, poleX] {
                let pole = SCNNode(geometry: poleGeo)
                pole.eulerAngles = SCNVector3(slope, 0, 0)
                // Offset along the (world-vertical) pole axis so its base sits on the bank.
                let base = SIMD3<Float>(Float(sx), Float(course.bankHeight(x: sx)) - 0.1, Float(z))
                let axis = SIMD3<Float>(0, cos(slope), sin(slope))
                pole.simdPosition = base + axis * 0.9
                container.addChildNode(pole)
            }
        }

        container.addChildNode(makeFinishArch(course))
        let flattened = container.flattenedClone()
        flattened.name = "scenery"
        return flattened
    }

    private static func makeTreeTemplate() -> SCNNode {
        let root = SCNNode()
        let trunk = SCNCylinder(radius: 0.18, height: 1.0)
        trunk.radialSegmentCount = 5
        trunk.materials = [flat(ArtGenerator.trunk)]
        let trunkNode = SCNNode(geometry: trunk)
        trunkNode.simdPosition = SIMD3<Float>(0, 0.5, 0)
        root.addChildNode(trunkNode)

        let pine = flat(ArtGenerator.pine)
        let pineDark = flat(ArtGenerator.pineDark)
        let snow = flat(0.9, 0.93, 1.0)
        // (bottom radius, height, center y)
        let tiers: [(Float, Float, Float)] = [(1.5, 2.0, 2.0), (1.15, 1.7, 3.0), (0.8, 1.4, 3.9)]
        for (idx, tier) in tiers.enumerated() {
            let (r, h, y) = tier
            let cone = SCNCone(topRadius: 0, bottomRadius: CGFloat(r), height: CGFloat(h))
            cone.radialSegmentCount = 6
            cone.heightSegmentCount = 1
            cone.materials = [idx % 2 == 0 ? pineDark : pine]
            let coneNode = SCNNode(geometry: cone)
            coneNode.simdPosition = SIMD3<Float>(0, y, 0)
            root.addChildNode(coneNode)

            // Snow cap: a similar, slightly larger cone covering the top of the tier.
            let capFrac: Float = 0.45
            let cap = SCNCone(topRadius: 0, bottomRadius: CGFloat(r * capFrac * 1.06), height: CGFloat(h * capFrac))
            cap.radialSegmentCount = 6
            cap.heightSegmentCount = 1
            cap.materials = [snow]
            let capNode = SCNNode(geometry: cap)
            capNode.simdPosition = SIMD3<Float>(0, y + h / 2 - h * capFrac / 2 + 0.03, 0)
            root.addChildNode(capNode)
        }
        return root
    }

    private static func makeFinishArch(_ course: Course) -> SCNNode {
        let arch = SCNNode()
        arch.simdPosition = SIMD3<Float>(0, 0, Float(course.finishZ))
        arch.eulerAngles = SCNVector3(Float(course.slopeAngle), 0, 0)

        let postX = Float(course.halfWidth + 1.2)
        let postGeo = SCNBox(width: 0.5, height: 6.5, length: 0.5, chamferRadius: 0)
        postGeo.materials = [flat(0.2, 0.22, 0.35)]
        for sx in [-postX, postX] {
            let post = SCNNode(geometry: postGeo)
            post.simdPosition = SIMD3<Float>(sx, 3.25, 0)
            arch.addChildNode(post)
        }

        let span = CGFloat(postX * 2 + 0.6)
        let banner = SCNNode(geometry: SCNBox(width: span, height: 1.3, length: 0.3, chamferRadius: 0))
        banner.geometry?.materials = [flat(0.9, 0.12, 0.18)]
        banner.simdPosition = SIMD3<Float>(0, 5.8, 0)
        arch.addChildNode(banner)

        let trimGeo = SCNBox(width: span, height: 0.15, length: 0.34, chamferRadius: 0)
        trimGeo.materials = [flat(0.95, 0.95, 1.0)]
        for ty: Float in [5.1, 6.5] {
            let trim = SCNNode(geometry: trimGeo)
            trim.simdPosition = SIMD3<Float>(0, ty, 0)
            arch.addChildNode(trim)
        }
        return arch
    }

    // MARK: - Helpers

    private static func uiColor(_ c: RGB) -> UIColor {
        UIColor(red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }

    private static func flat(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = UIColor(red: r, green: g, blue: b, alpha: 1)
        m.lightingModel = .lambert
        return m
    }

    private static func flat(_ c: RGB) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = uiColor(c)
        m.lightingModel = .lambert
        return m
    }

    /// Flat-shaded triangle soup with per-vertex (per-face) colours.
    private struct Mesh {
        var positions: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var colors: [Float] = []

        /// Adds a triangle with an explicit face normal; winding is fixed up to match it.
        mutating func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                          normal n: SIMD3<Float>, color: SIMD3<Float>) {
            var b = b
            var c = c
            if simd_dot(simd_cross(b - a, c - a), n) < 0 { swap(&b, &c) }
            for v in [a, b, c] {
                positions.append(SCNVector3(v.x, v.y, v.z))
                normals.append(SCNVector3(n.x, n.y, n.z))
                colors.append(contentsOf: [color.x, color.y, color.z, 1])
            }
        }

        /// Adds a triangle whose normal is computed and flipped to point up (y > 0).
        mutating func upTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, color: SIMD3<Float>) {
            let cr = simd_cross(b - a, c - a)
            let l = simd_length(cr)
            var n = l > 1e-8 ? cr / l : SIMD3<Float>(0, 1, 0)
            if n.y < 0 { n = -n }
            tri(a, b, c, normal: n, color: color)
        }

        mutating func quad(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
                           normal n: SIMD3<Float>, color: SIMD3<Float>) {
            tri(a, b, c, normal: n, color: color)
            tri(a, c, d, normal: n, color: color)
        }

        func geometry(material: SCNMaterial) -> SCNGeometry {
            let vertexSource = SCNGeometrySource(vertices: positions)
            let normalSource = SCNGeometrySource(normals: normals)
            let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
            let colorSource = SCNGeometrySource(data: colorData,
                                                semantic: .color,
                                                vectorCount: positions.count,
                                                usesFloatComponents: true,
                                                componentsPerVector: 4,
                                                bytesPerComponent: MemoryLayout<Float>.size,
                                                dataOffset: 0,
                                                dataStride: MemoryLayout<Float>.size * 4)
            let indices = (0..<UInt32(positions.count)).map { $0 }
            let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            let geo = SCNGeometry(sources: [vertexSource, normalSource, colorSource], elements: [element])
            geo.materials = [material]
            return geo
        }
    }
}
