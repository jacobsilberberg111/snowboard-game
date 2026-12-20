import SceneKit
import simd
import UIKit

/// Pooled, event-driven world effects: carve spray, landing puffs and shock rings,
/// rail sparks and trick sparkles. Everything is built once in `init` and reused;
/// per frame we only move a few emitter nodes and change birth rates.
///
/// `node` lives under `worldRoot`, so positions are in the slope frame
/// (run = plane y = 0, downhill = -z). Particles themselves live in world space
/// (`isLocal = false`) so trails stay where they were kicked up.
///
/// Particle budget (worst case, all at once): spray ~120, sparks ~50, puff ~60,
/// sparkle ~30. Far below the ambient snowfall.
final class ParticlesFX {
    let node = SCNNode()

    private let sprayNode = SCNNode()
    private let spray: SCNParticleSystem
    private let sparkNode = SCNNode()
    private let sparks: SCNParticleSystem
    private let puffNode = SCNNode()
    private let puff: SCNParticleSystem
    private let sparkleNode = SCNNode()
    private let sparkle: SCNParticleSystem

    private struct Ring {
        let node: SCNNode
        var age: Float = 1
        var life: Float = 0.35
        var maxScale: Float = 2.4
        var alpha: Float = 0.7
    }
    private var rings: [Ring] = []
    private var nextRing = 0

    // One-frame bursts (emitted on the next update, then birth rate goes back to 0).
    private var puffPending: Float = 0
    private var sparklePending: Float = 0
    private var sparkBurstPending: Float = 0
    private var sprayBurstPending: Float = 0
    private var puffActive = false
    private var sparkleActive = false

    /// Last rider transform (slope frame), so bursts can be placed from event handlers.
    private var lastRiderPos = SIMD3<Float>(0, 0, 0)
    private var riderYaw = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))

    init() {
        node.name = "fx"
        spray = ParticlesFX.makeSpray()
        sparks = ParticlesFX.makeSparks()
        puff = ParticlesFX.makePuff()
        sparkle = ParticlesFX.makeSparkle()

        sprayNode.addParticleSystem(spray)
        sparkNode.addParticleSystem(sparks)
        puffNode.addParticleSystem(puff)
        sparkleNode.addParticleSystem(sparkle)
        for n in [sprayNode, sparkNode, puffNode, sparkleNode] {
            node.addChildNode(n)
        }

        // Shock rings: flat low-poly tubes that scale out and fade.
        let ringGeo = SCNTube(innerRadius: 0.82, outerRadius: 1.0, height: 0.02)
        ringGeo.radialSegmentCount = 10
        let m = SCNMaterial()
        m.diffuse.contents = UIColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 1)
        m.lightingModel = .constant
        m.writesToDepthBuffer = false
        ringGeo.materials = [m]
        for _ in 0..<3 {
            let n = SCNNode(geometry: ringGeo)
            n.isHidden = true
            n.castsShadow = false
            n.renderingOrder = 11
            node.addChildNode(n)
            rings.append(Ring(node: n))
        }
    }

    // MARK: Triggers (called from GameWorld's event handling)

    /// Call before triggering effects each frame so bursts spawn at the current rider spot.
    func track(riderPos: SIMD3<Float>, heading: Float) {
        lastRiderPos = riderPos
        riderYaw = simd_quatf(angle: -heading, axis: SIMD3<Float>(0, 1, 0))
    }

    /// Landing / bail snow puff at the rider's feet. amount 0...1.
    func landPuff(_ amount: Float) {
        let a = max(0, min(amount, 1))
        puffPending += 14 + 40 * a
    }

    /// Small kick of snow (ollie pop, rail exit).
    func popPuff() {
        puffPending += 10
    }

    /// Flat shock ring on the snow under the rider.
    func ring(strength: Float, gold: Bool = false) {
        let s = max(0, min(strength, 1))
        let idx = nextRing
        nextRing = (nextRing + 1) % rings.count
        rings[idx].age = 0
        rings[idx].life = 0.28 + 0.14 * s
        rings[idx].maxScale = 1.4 + 1.8 * s
        rings[idx].alpha = 0.45 + 0.4 * s
        let n = rings[idx].node
        n.simdPosition = lastRiderPos + SIMD3<Float>(0, 0.05, 0)
        n.simdScale = SIMD3<Float>(0.35, 1, 0.35)
        n.opacity = CGFloat(rings[idx].alpha)
        n.isHidden = false
        // Rings share one material; a gold tint on a perfect landing tints any ring still
        // fading out too, which is fine.
        n.geometry?.firstMaterial?.diffuse.contents = gold ? ParticlesFX.goldColor : ParticlesFX.ringColor
    }

    /// Celebration sparkle around the rider (landed trick). amount 0...1.
    func trickSparkle(_ amount: Float) {
        let a = max(0, min(amount, 1))
        sparklePending += 10 + 22 * a
    }

    /// Snow slash: an extra burst of carve spray (snappy edge-to-edge change). amount 0...1.
    func sprayBurst(_ amount: Float) {
        let a = max(0, min(amount, 1))
        sprayBurstPending += 8 + 22 * a
    }

    /// Burst of sparks when locking onto a rail.
    func sparkBurst() {
        sparkBurstPending += 18
    }

    // MARK: Per frame

    struct FrameInput {
        var riderPos = SIMD3<Float>(0, 0, 0)    // slope frame
        var heading: Float = 0
        var carve: Float = 0                    // -1...1
        var skid: Float = 0                     // 0...1 braking scrub
        var speed01: Float = 0
        var onGround = false
        var grindingRail = false                // metal rail (sparks)
        var grindingBox = false                 // box (snow dust)
        var timeScale: Float = 1
        var dt: Float = 1.0 / 60
    }

    func update(_ f: FrameInput) {
        lastRiderPos = f.riderPos
        riderYaw = simd_quatf(angle: -f.heading, axis: SIMD3<Float>(0, 1, 0))
        let dt = max(f.dt, 1.0 / 120)
        let slow = CGFloat(max(0.03, f.timeScale))
        // Bursts are counts, not rates: undo the slow-mo emission scaling so a burst
        // fired during an eased slow-down still spawns all its particles.
        let burstDt = dt * Float(slow)

        // --- Carve spray: thrown off the tail, outward from the turn, harder with
        // edge angle and speed. A little always kicks up when you're moving fast.
        var sprayRate: Float = 0
        if f.onGround || f.grindingBox {
            let carve = abs(f.carve)
            let carveSpray = carve * (0.35 + 0.9 * f.speed01) + 0.12 * f.speed01
            let intensity = f.grindingBox ? 0.25 : min(1, max(carveSpray, f.skid * (0.4 + 0.6 * f.speed01)))
            sprayRate = intensity > 0.04 ? 30 + 240 * intensity : 0
            if sprayBurstPending > 0 {
                sprayRate += sprayBurstPending / burstDt
            }
            // Emit from just behind the boots, angled out of the turn and up.
            let local = SIMD3<Float>(-f.carve * 1.1, 0.75, 0.55 + (1 - carve) * 0.6)
            let dir = simd_normalize(local)
            sprayNode.simdPosition = f.riderPos + riderYaw.act(SIMD3<Float>(0, 0.06, 0.45))
            sprayNode.simdOrientation = riderYaw * simd_quatf(from: SIMD3<Float>(0, 1, 0), to: dir)
            spray.particleVelocity = CGFloat(2.5 + 4.5 * intensity)
        }
        sprayBurstPending = 0
        spray.birthRate = CGFloat(sprayRate)
        spray.speedFactor = slow

        // --- Rail sparks: continuous while grinding metal, plus a lock-on burst.
        var sparkRate: Float = 0
        if f.grindingRail {
            sparkRate = 70 + 90 * f.speed01
        }
        if sparkBurstPending > 0 {
            sparkRate += sparkBurstPending / burstDt
            sparkBurstPending = 0
        }
        if sparkRate > 0 {
            sparkNode.simdPosition = f.riderPos + riderYaw.act(SIMD3<Float>(0, 0.02, 0.35))
            sparkNode.simdOrientation = riderYaw * simd_quatf(from: SIMD3<Float>(0, 1, 0),
                                                             to: simd_normalize(SIMD3<Float>(0, 0.8, 0.6)))
        }
        sparks.birthRate = CGFloat(sparkRate)
        sparks.speedFactor = slow

        // --- One-frame bursts.
        if puffPending > 0 {
            puffNode.simdPosition = f.riderPos + SIMD3<Float>(0, 0.05, 0)
            puff.birthRate = CGFloat(puffPending / burstDt)
            puffPending = 0
            puffActive = true
        } else if puffActive {
            puff.birthRate = 0
            puffActive = false
        }
        puff.speedFactor = slow

        if sparklePending > 0 {
            sparkleNode.simdPosition = f.riderPos + SIMD3<Float>(0, 1.0, 0)
            sparkle.birthRate = CGFloat(sparklePending / burstDt)
            sparklePending = 0
            sparkleActive = true
        } else if sparkleActive {
            sparkle.birthRate = 0
            sparkleActive = false
        }
        sparkle.speedFactor = slow

        // --- Shock rings.
        let ringDt = f.dt * max(0.25, f.timeScale)
        for i in rings.indices where rings[i].age < rings[i].life {
            rings[i].age += ringDt
            let t = min(1, rings[i].age / rings[i].life)
            if t >= 1 {
                rings[i].node.isHidden = true
                continue
            }
            let e = 1 - (1 - t) * (1 - t) * (1 - t)      // ease-out cubic
            let s = 0.35 + (rings[i].maxScale - 0.35) * e
            rings[i].node.simdScale = SIMD3<Float>(s, 1, s)
            rings[i].node.opacity = CGFloat(rings[i].alpha * (1 - t))
        }
    }

    /// Paused: stop emitting and (nearly) freeze particles already in flight.
    func freeze() {
        spray.birthRate = 0
        sparks.birthRate = 0
        puff.birthRate = 0
        sparkle.birthRate = 0
        puffActive = false
        sparkleActive = false
        for ps in [spray, sparks, puff, sparkle] {
            ps.speedFactor = 0.03
        }
    }

    /// Kill everything immediately (restart / respawn).
    func reset() {
        spray.birthRate = 0
        sparks.birthRate = 0
        puff.birthRate = 0
        sparkle.birthRate = 0
        puffPending = 0
        sparklePending = 0
        sparkBurstPending = 0
        sprayBurstPending = 0
        for i in rings.indices {
            rings[i].age = rings[i].life
            rings[i].node.isHidden = true
        }
    }

    // MARK: Systems

    private static let ringColor = UIColor(red: 0.92, green: 0.96, blue: 1.0, alpha: 1)
    private static let goldColor = UIColor(red: 1.0, green: 0.82, blue: 0.3, alpha: 1)

    /// Solid 4x4 white square: at the game's low render resolution every particle
    /// reads as a chunky pixel block instead of a soft blob.
    static let pixelImage: UIImage = {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        let r = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: fmt)
        return r.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }()

    /// Opacity over a particle's life: solid, then a quick fade at the end.
    private static func fadeOut(holdUntil: Double) -> SCNParticlePropertyController {
        let anim = CAKeyframeAnimation()
        anim.values = [1.0, 1.0, 0.0]
        anim.keyTimes = [0, NSNumber(value: holdUntil), 1]
        return SCNParticlePropertyController(animation: anim)
    }

    private static func base() -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.particleImage = pixelImage
        ps.loops = true
        ps.emissionDuration = 1
        ps.idleDuration = 0
        ps.birthRate = 0
        ps.birthLocation = .surface
        ps.birthDirection = .constant
        ps.emittingDirection = SCNVector3(0, 1, 0)
        ps.isLocal = false
        ps.isLightingEnabled = false
        ps.blendMode = .alpha
        ps.sortingMode = .none
        ps.orientationMode = .billboardScreenAligned
        return ps
    }

    private static func makeSpray() -> SCNParticleSystem {
        let ps = base()
        ps.particleLifeSpan = 0.42
        ps.particleLifeSpanVariation = 0.15
        ps.spreadingAngle = 22
        ps.particleVelocity = 4
        ps.particleVelocityVariation = 1.6
        ps.acceleration = SCNVector3(0, -9.0, 0)
        ps.dampingFactor = 1.2
        ps.particleSize = 0.065
        ps.particleSizeVariation = 0.03
        ps.particleColor = UIColor(red: 0.93, green: 0.96, blue: 1.0, alpha: 1)
        ps.particleColorVariation = SCNVector4(0, 0, 0.08, 0)
        ps.propertyControllers = [.opacity: fadeOut(holdUntil: 0.55)]
        return ps
    }

    private static func makeSparks() -> SCNParticleSystem {
        let ps = base()
        ps.particleLifeSpan = 0.26
        ps.particleLifeSpanVariation = 0.1
        ps.spreadingAngle = 38
        ps.particleVelocity = 4.2
        ps.particleVelocityVariation = 1.8
        ps.acceleration = SCNVector3(0, -14, 0)
        ps.particleSize = 0.035
        ps.particleSizeVariation = 0.012
        ps.particleColor = UIColor(red: 1.0, green: 0.78, blue: 0.25, alpha: 1)
        ps.particleColorVariation = SCNVector4(0.04, 0.2, 0, 0)
        ps.propertyControllers = [.opacity: fadeOut(holdUntil: 0.7)]
        return ps
    }

    private static func makePuff() -> SCNParticleSystem {
        let ps = base()
        ps.particleLifeSpan = 0.55
        ps.particleLifeSpanVariation = 0.2
        ps.spreadingAngle = 82
        ps.particleVelocity = 3.2
        ps.particleVelocityVariation = 1.6
        ps.acceleration = SCNVector3(0, -4, 0)
        ps.dampingFactor = 2.5
        ps.particleSize = 0.11
        ps.particleSizeVariation = 0.05
        ps.particleColor = UIColor(red: 0.9, green: 0.94, blue: 1.0, alpha: 1)
        ps.propertyControllers = [.opacity: fadeOut(holdUntil: 0.4)]
        return ps
    }

    private static func makeSparkle() -> SCNParticleSystem {
        let ps = base()
        ps.emitterShape = SCNSphere(radius: 0.55)
        ps.birthLocation = .surface
        ps.birthDirection = .surfaceNormal
        ps.particleLifeSpan = 0.6
        ps.particleLifeSpanVariation = 0.2
        ps.particleVelocity = 2.6
        ps.particleVelocityVariation = 1.0
        ps.acceleration = SCNVector3(0, -2.5, 0)
        ps.dampingFactor = 1.5
        ps.particleSize = 0.07
        ps.particleSizeVariation = 0.03
        ps.particleColor = goldColor
        ps.particleColorVariation = SCNVector4(0.05, 0.25, 0, 0)
        ps.propertyControllers = [.opacity: fadeOut(holdUntil: 0.6)]
        return ps
    }
}
