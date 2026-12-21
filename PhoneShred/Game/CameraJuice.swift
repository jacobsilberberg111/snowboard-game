import SceneKit
import simd
import UIKit

/// Short, small, event-driven camera effects layered on top of the locked chase cam:
/// trauma shake, FOV punches, a landing dip and carve roll. Everything decays fast
/// so the camera never feels floaty or nauseating.
struct CameraJuice {
    /// 0...1. Shake amplitude is trauma², so small hits barely move the view.
    private(set) var trauma: Float = 0
    /// Degrees added to the field of view; set instantly on a punch, eases back.
    private(set) var fovKick: Float = 0
    /// Metres the camera dips (spring), e.g. on a heavy landing.
    private(set) var dip: Float = 0
    private var dipVel: Float = 0
    /// Smoothed roll into carves (radians).
    private(set) var carveRoll: Float = 0
    private var time: Float = 0

    // Tuning
    static let maxPitch: Float = 1.3 * .pi / 180
    static let maxYaw: Float = 1.1 * .pi / 180
    static let maxRoll: Float = 2.0 * .pi / 180
    static let traumaDecay: Float = 2.2          // per second
    static let fovKickDecay: Float = 7           // 1/s
    static let maxCarveRoll: Float = 3.2 * .pi / 180

    mutating func addTrauma(_ amount: Float) {
        trauma = min(1, trauma + max(0, amount))
    }

    /// Hold trauma at at least `level` (for continuous warnings, so it never stacks up).
    mutating func holdTrauma(_ level: Float) {
        trauma = max(trauma, min(1, level))
    }

    /// Instant FOV punch in degrees (+ = wider / faster feel, - = zoom-in thump).
    mutating func punchFOV(_ degrees: Float) {
        fovKick = max(-12, min(fovKick + degrees, 16))
    }

    /// Kick the dip spring downward. amount ~0...1.
    mutating func kickDip(_ amount: Float) {
        dipVel -= 0.6 + 2.2 * max(0, min(amount, 1))
    }

    mutating func reset() {
        trauma = 0
        fovKick = 0
        dip = 0
        dipVel = 0
        carveRoll = 0
    }

    mutating func update(dt: Float, carve: Float, onGround: Bool) {
        guard dt > 0 else { return }
        time += dt
        trauma = max(0, trauma - Self.traumaDecay * dt)
        fovKick *= exp(-dt * Self.fovKickDecay)

        // Dip spring (stiff, slightly underdamped), sub-stepped for stability.
        let k: Float = 230
        let c: Float = 17
        var rem = dt
        while rem > 1e-5 {
            let h = min(rem, Float(1.0 / 120))
            dipVel += (-k * dip - c * dipVel) * h
            dip += dipVel * h
            rem -= h
        }
        dip = max(-0.35, min(dip, 0.2))

        // Bank into carves like the rider does (positive carve = right turn).
        let rollTarget = onGround ? -max(-1, min(carve, 1)) * Self.maxCarveRoll : 0
        carveRoll += (rollTarget - carveRoll) * (1 - exp(-dt * 6))
    }

    /// Small rotational shake to apply in the camera's local frame.
    var shakeRotation: simd_quatf {
        let s = trauma * trauma
        if s < 1e-4 { return simd_quatf(angle: 0, axis: SIMD3<Float>(0, 0, 1)) }
        let t = time
        // Cheap smooth noise: a few incommensurate sines per axis.
        let a1: Float = sin(t * 41.0) * 0.55
        let a2: Float = sin(t * 67.3 + 1.3) * 0.3
        let a3: Float = sin(t * 23.1 + 4.1) * 0.15
        let b1: Float = sin(t * 37.7 + 2.2) * 0.55
        let b2: Float = sin(t * 59.9 + 0.4) * 0.3
        let b3: Float = sin(t * 19.3 + 3.3) * 0.15
        let c1: Float = sin(t * 31.3 + 5.1) * 0.6
        let c2: Float = sin(t * 53.1 + 2.7) * 0.4
        let n1 = a1 + a2 + a3
        let n2 = b1 + b2 + b3
        let n3 = c1 + c2
        let qp = simd_quatf(angle: s * Self.maxPitch * n1, axis: SIMD3<Float>(1, 0, 0))
        let qy = simd_quatf(angle: s * Self.maxYaw * n2, axis: SIMD3<Float>(0, 1, 0))
        let qr = simd_quatf(angle: s * Self.maxRoll * n3, axis: SIMD3<Float>(0, 0, 1))
        return qy * qp * qr
    }
}

/// Radial speed lines parented to the camera: thin pixel streaks that fly past the
/// edges of the view when you're really moving (and on boosts / launches).
/// A fixed pool of nodes sharing one geometry, moved by hand every frame.
final class SpeedLines {
    let node = SCNNode()

    private struct Line {
        let node: SCNNode
        var x: Float = 0
        var y: Float = 0
        var z: Float = 0
        var len: Float = 1
    }
    private var lines: [Line] = []
    private var rng = SeededRandom(seed: 0x5EED_11E5)
    private var kick: Float = 0
    private var shown: Float = 0

    init(count: Int = 14) {
        node.name = "speedLines"
        let geo = SCNBox(width: 0.04, height: 0.04, length: 1, chamferRadius: 0)
        let m = SCNMaterial()
        m.diffuse.contents = UIColor(red: 0.93, green: 0.96, blue: 1.0, alpha: 1)
        m.lightingModel = .constant
        m.writesToDepthBuffer = false
        geo.materials = [m]
        for _ in 0..<count {
            let n = SCNNode(geometry: geo)
            n.castsShadow = false
            n.opacity = 0
            n.renderingOrder = 20
            node.addChildNode(n)
            var line = Line(node: n)
            respawn(&line, initial: true)
            lines.append(line)
        }
        node.isHidden = true
    }

    /// Momentary burst of lines (launch, boost). amount ~0...1.
    func burst(_ amount: Float) {
        kick = min(1, kick + max(0, amount))
    }

    func reset() {
        kick = 0
        shown = 0
        node.isHidden = true
    }

    /// `intensity` 0...1 from speed; `timeScale` hides them in slow-mo.
    func update(dt: Float, intensity: Float, timeScale: Float) {
        kick *= exp(-dt * 3.5)
        let target = max(0, min(1, max(intensity, kick))) * (timeScale >= 0.99 ? 1 : 0)
        shown += (target - shown) * (1 - exp(-dt * 8))
        if shown < 0.02 {
            if !node.isHidden { node.isHidden = true }
            return
        }
        if node.isHidden { node.isHidden = false }

        let v: Float = 24 + 30 * shown
        let alpha = CGFloat(0.5 * shown)
        for i in lines.indices {
            lines[i].z += v * dt
            if lines[i].z > 1.5 { respawn(&lines[i], initial: false) }
            let l = lines[i]
            l.node.simdPosition = SIMD3<Float>(l.x, l.y, l.z)
            l.node.simdScale = SIMD3<Float>(1, 1, l.len * (0.6 + 0.8 * shown))
            // Fade in as they approach, so they don't pop into existence.
            let fadeIn = max(0, min(1, (l.z + 16) / 6))
            l.node.opacity = alpha * CGFloat(fadeIn)
        }
    }

    private func respawn(_ l: inout Line, initial: Bool) {
        // Ellipse around the view axis (portrait: taller than wide), never through the
        // middle where the rider is.
        let a = Float(rng.range(0, 2 * Double.pi))
        let r = Float(rng.range(1.15, 1.9))
        l.x = cos(a) * r
        l.y = sin(a) * r * 1.7 + 0.4
        l.z = initial ? Float(rng.range(-16, 1)) : Float(rng.range(-17, -11))
        l.len = Float(rng.range(0.8, 2.0))
    }
}
