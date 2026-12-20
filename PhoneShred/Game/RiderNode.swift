import SceneKit
import simd
import UIKit

/// Low-poly blocky snowboarder built from primitives.
///
/// Hierarchy: root → trickNode → stanceNode → (board, bodyNode → legsNode, torsoNode → head, arm pivots)
/// root frame: +y = slope normal, travel = -z. In the stance frame the rider faces +x (toe side)
/// and regular stance puts the left (front) foot at the nose (-z).
final class RiderNode {
    let root = SCNNode()

    private let trickNode = SCNNode()
    private let stanceNode = SCNNode()
    private let bodyNode = SCNNode()
    private let legsNode = SCNNode()
    private let torsoNode = SCNNode()
    private let armFrontPivot = SCNNode()   // z < 0 (nose side in stance frame)
    private let armBackPivot = SCNNode()    // z > 0

    // Dimensions (metres)
    private static let boardTop: Float = 0.04
    private static let legHeight: Float = 0.85
    private static let shoulderY: Float = 0.52
    private static let shoulderZ: Float = 0.27
    private static let crouchLegScale: Float = 0.62

    // Smoothed state
    private var curCrouch: Float = 0
    private var curFrontArm = simd_quatf(angle: Float(rad(25)), axis: SIMD3<Float>(1, 0, 0))
    private var curBackArm = simd_quatf(angle: Float(rad(-25)), axis: SIMD3<Float>(1, 0, 0))
    private var curBodyDrop: Float = 0
    private static let smoothing: Float = 0.3

    // Palette
    private static let jacket = UIColor(red: 1.0, green: 0.45, blue: 0.2, alpha: 1)
    private static let pants = UIColor(red: 0.12, green: 0.16, blue: 0.38, alpha: 1)
    private static let skin = UIColor(red: 0.96, green: 0.78, blue: 0.62, alpha: 1)
    private static let beanie = UIColor(red: 0.1, green: 0.72, blue: 0.7, alpha: 1)
    private static let pompom = UIColor(white: 0.95, alpha: 1)
    private static let goggleStrap = UIColor(white: 0.1, alpha: 1)
    private static let goggleLens = UIColor(red: 1.0, green: 0.78, blue: 0.15, alpha: 1)
    private static let boardTopColor = UIColor(white: 0.13, alpha: 1)
    private static let boardBase = UIColor(red: 1.0, green: 0.18, blue: 0.55, alpha: 1)
    private static let boot = UIColor(white: 0.18, alpha: 1)
    private static let glove = UIColor(white: 0.15, alpha: 1)

    init() {
        root.name = "rider"
        root.addChildNode(trickNode)
        trickNode.addChildNode(stanceNode)
        buildBoard()
        stanceNode.addChildNode(bodyNode)
        bodyNode.simdPosition = SIMD3<Float>(0, Self.boardTop, 0)
        bodyNode.addChildNode(legsNode)
        bodyNode.addChildNode(torsoNode)
        buildLegs()
        buildTorso()
        torsoNode.simdPosition = SIMD3<Float>(0, Self.legHeight, 0)
        apply(pose: RiderPose(), heading: 0)
    }

    // MARK: - Construction

    private static func material(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .lambert
        return m
    }

    private static func box(_ w: Float, _ h: Float, _ l: Float, _ color: UIColor, chamfer: Float = 0) -> SCNNode {
        let g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(l), chamferRadius: CGFloat(chamfer))
        g.materials = [material(color)]
        return SCNNode(geometry: g)
    }

    private func buildBoard() {
        let board = SCNNode()
        // SceneKit clamps chamferRadius to half the smallest dimension, so build the deck
        // 10x taller with a 0.1 chamfer (rounded nose/tail) and squash it with scale.
        func layer(width: CGFloat, length: CGFloat, color: UIColor, y: Float) -> SCNNode {
            let g = SCNBox(width: width, height: 0.2, length: length, chamferRadius: 0.1)
            g.chamferSegmentCount = 3
            g.materials = [Self.material(color)]
            let n = SCNNode(geometry: g)
            n.simdScale = SIMD3<Float>(1, 0.1, 1)   // 0.02 tall
            n.simdPosition = SIMD3<Float>(0, y, 0)
            return n
        }
        board.addChildNode(layer(width: 0.285, length: 1.56, color: Self.boardBase, y: 0.01))
        board.addChildNode(layer(width: 0.28, length: 1.55, color: Self.boardTopColor, y: 0.03))
        stanceNode.addChildNode(board)
    }

    /// Box spanning from `a` to `b` (points in the parent's frame), thickness `t`.
    private static func limb(from a: SIMD3<Float>, to b: SIMD3<Float>, thickness t: Float, color: UIColor) -> SCNNode {
        let d = b - a
        let len = simd_length(d)
        let n = box(t, len, t, color)
        n.simdPosition = (a + b) * 0.5
        if len > 1e-5 {
            n.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: d / len)
        }
        return n
    }

    private func buildLegs() {
        for s: Float in [-1, 1] {
            let footZ = s * 0.26
            let hipZ = s * 0.12
            let bootNode = Self.box(0.26, 0.12, 0.14, Self.boot)
            bootNode.simdPosition = SIMD3<Float>(0.02, 0.06, footZ)
            legsNode.addChildNode(bootNode)
            let leg = Self.limb(from: SIMD3<Float>(0, 0.1, footZ),
                                to: SIMD3<Float>(0, Self.legHeight, hipZ),
                                thickness: 0.15, color: Self.pants)
            legsNode.addChildNode(leg)
        }
        // Hip block joining the legs.
        let hips = Self.box(0.2, 0.14, 0.38, Self.pants)
        hips.simdPosition = SIMD3<Float>(0, Self.legHeight - 0.05, 0)
        legsNode.addChildNode(hips)
    }

    private func buildTorso() {
        let chest = Self.box(0.26, 0.56, 0.44, Self.jacket)
        chest.simdPosition = SIMD3<Float>(0, 0.28, 0)
        torsoNode.addChildNode(chest)

        let head = SCNNode()
        head.simdPosition = SIMD3<Float>(0, 0.7, 0)
        torsoNode.addChildNode(head)
        let face = Self.box(0.22, 0.24, 0.2, Self.skin)
        head.addChildNode(face)
        let neck = Self.box(0.1, 0.06, 0.1, Self.skin)
        neck.simdPosition = SIMD3<Float>(0, -0.13, 0)
        head.addChildNode(neck)
        let hat = Self.box(0.24, 0.12, 0.22, Self.beanie)
        hat.simdPosition = SIMD3<Float>(0, 0.12, 0)
        head.addChildNode(hat)
        let pomGeo = SCNSphere(radius: 0.045)
        pomGeo.segmentCount = 8
        pomGeo.materials = [Self.material(Self.pompom)]
        let pom = SCNNode(geometry: pomGeo)
        pom.simdPosition = SIMD3<Float>(0, 0.2, 0)
        head.addChildNode(pom)
        let strap = Self.box(0.02, 0.07, 0.22, Self.goggleStrap)
        strap.simdPosition = SIMD3<Float>(0.11, 0.03, 0)
        head.addChildNode(strap)
        let lens = Self.box(0.02, 0.05, 0.16, Self.goggleLens)
        lens.simdPosition = SIMD3<Float>(0.122, 0.03, 0)
        head.addChildNode(lens)

        for (pivot, z) in [(armFrontPivot, -Self.shoulderZ), (armBackPivot, Self.shoulderZ)] {
            pivot.simdPosition = SIMD3<Float>(0, Self.shoulderY, z)
            let arm = Self.box(0.11, 0.56, 0.11, Self.jacket)
            arm.simdPosition = SIMD3<Float>(0, -0.28, 0)
            pivot.addChildNode(arm)
            let hand = Self.box(0.1, 0.1, 0.1, Self.glove)
            hand.simdPosition = SIMD3<Float>(0, -0.6, 0)
            pivot.addChildNode(hand)
            torsoNode.addChildNode(pivot)
        }
    }

    // MARK: - Per-frame pose

    /// Called every frame (render thread). Sets root yaw and all inner nodes from the pose.
    func apply(pose: RiderPose, heading: Double) {
        root.eulerAngles.y = Float(-heading)

        let xAxis = SIMD3<Float>(1, 0, 0)
        let yAxis = SIMD3<Float>(0, 1, 0)
        let zAxis = SIMD3<Float>(0, 0, 1)

        // Trick orientation.
        if pose.bailed {
            var axis = SIMD3<Float>(Float(pose.tumbleAxis.x), Float(pose.tumbleAxis.y), Float(pose.tumbleAxis.z))
            axis = simd_length(axis) > 1e-5 ? simd_normalize(axis) : xAxis
            trickNode.simdOrientation = simd_quatf(angle: Float(pose.tumbleAngle), axis: axis)
        } else {
            let qY = simd_quatf(angle: Float(rad(pose.spin + pose.slideYaw)), axis: yAxis)
            let qX = simd_quatf(angle: Float(rad(pose.flip)), axis: xAxis)
            let qRoll = simd_quatf(angle: Float(rad(-pose.roll)), axis: zAxis)
            let qLean = simd_quatf(angle: Float(rad(-pose.bodyLean)), axis: zAxis)
            trickNode.simdOrientation = qY * qX * qRoll * qLean
        }

        stanceNode.eulerAngles.y = pose.faceLeft ? .pi : 0

        // Crouch (grab forces full crouch, bail sprawls halfway).
        var crouchTarget = Float(clamp(pose.crouch, 0, 1))
        if pose.grab != nil && !pose.bailed { crouchTarget = max(crouchTarget, 1) }
        if pose.bailed { crouchTarget = 0.5 }
        curCrouch += (crouchTarget - curCrouch) * Self.smoothing
        let dropTarget: Float = pose.bailed ? 0.12 : 0
        curBodyDrop += (dropTarget - curBodyDrop) * Self.smoothing

        let legScale = 1 - (1 - Self.crouchLegScale) * curCrouch
        legsNode.simdScale = SIMD3<Float>(1, legScale, 1)
        bodyNode.simdPosition = SIMD3<Float>(0, Self.boardTop - curBodyDrop, 0)
        torsoNode.simdPosition = SIMD3<Float>(0, Self.legHeight * legScale, 0)
        let torsoRot = simd_quatf(angle: -curCrouch * 0.45, axis: zAxis)
        torsoNode.simdOrientation = torsoRot

        // Arms.
        let lean = Float(min(abs(pose.bodyLean), 60))
        let spread = Float(rad(25)) + Float(rad(Double(lean))) * 0.5
        var frontTarget = simd_quatf(angle: spread, axis: xAxis)     // toward -z
        var backTarget = simd_quatf(angle: -spread, axis: xAxis)     // toward +z

        if pose.bailed {
            // Flail: arms flung wide.
            frontTarget = simd_quatf(angle: Float(rad(80)), axis: xAxis)
            backTarget = simd_quatf(angle: Float(rad(-80)), axis: xAxis)
        } else if let grab = pose.grab {
            // Direction in trick frame (screen sides).
            var dx: Float = 0, dz: Float = 0
            switch grab {
            case .nose: dz = -1
            case .tail: dz = 1
            case .right: dx = 1
            case .left: dx = -1
            }
            // Into stance frame (stance is yawed by π when facing left).
            if pose.faceLeft { dx = -dx; dz = -dz }

            let useFront: Bool
            var targetZ: Float
            if dz != 0 {
                useFront = dz < 0
                targetZ = dz * 0.7
            } else {
                useFront = dx < 0                 // heel side → front arm, toe side → back arm
                targetZ = useFront ? 0.25 : -0.25 // reach in toward the middle of the board
            }
            var target = SIMD3<Float>(dx * 0.6, -1, targetZ)
            target = simd_normalize(target)
            // Express in torso-local space (arm pivots live inside the leaning torso).
            let local = simd_normalize(torsoRot.inverse.act(target))
            let reach = simd_quatf(from: SIMD3<Float>(0, -1, 0), to: local)
            if useFront { frontTarget = reach } else { backTarget = reach }
        }

        curFrontArm = simd_slerp(curFrontArm, frontTarget, Self.smoothing)
        curBackArm = simd_slerp(curBackArm, backTarget, Self.smoothing)
        armFrontPivot.simdOrientation = curFrontArm
        armBackPivot.simdOrientation = curBackArm
    }
}
