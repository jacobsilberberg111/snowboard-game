import Foundation

/// All park coordinates are in the "slope frame": the run is a flat plane
/// (y = 0) and downhill is -z. The renderer tilts the whole park by `slopeAngle`.
struct Kicker {
    var x: Double
    var zStart: Double      // uphill end (where the ramp begins)
    var length: Double
    var width: Double
    var height: Double      // lip height above the slope

    var zLip: Double { zStart - length }
    var rampSlope: Double { height / length }

    func height(atX px: Double, z pz: Double) -> Double? {
        guard abs(px - x) <= width / 2, pz <= zStart, pz >= zLip else { return nil }
        return height * (zStart - pz) / length
    }
}

struct Rail {
    var x: Double
    var zStart: Double      // uphill end
    var zEnd: Double        // downhill end (zEnd < zStart)
    var height: Double      // top surface above the slope
    var width: Double       // 0.08 for a rail, ~0.7 for a box
    var isBox: Bool

    var length: Double { zStart - zEnd }
}

struct Course {
    var slopeAngle: Double = rad(13)
    var halfWidth: Double = 16
    var startZ: Double = 0
    var finishZ: Double = -260
    var kickers: [Kicker]
    var rails: [Rail]

    /// v1 park: one kicker, one rail, one box.
    static let standard = Course(
        finishZ: -260,
        kickers: [
            Kicker(x: 0, zStart: -70, length: 6, width: 7, height: 1.9),
        ],
        rails: [
            Rail(x: -5, zStart: -135, zEnd: -153, height: 0.6, width: 0.08, isBox: false),
            Rail(x: 5, zStart: -195, zEnd: -211, height: 0.45, width: 0.7, isBox: true),
        ]
    )

    /// Height of the riding surface (kickers only; the run itself is flat).
    func groundHeight(x: Double, z: Double) -> Double {
        var h = 0.0
        for k in kickers {
            if let kh = k.height(atX: x, z: z) { h = max(h, kh) }
        }
        return h
    }

    func kicker(atX x: Double, z: Double) -> Kicker? {
        kickers.first { $0.height(atX: x, z: z) != nil }
    }

    /// Visual height of the snow banks outside the run (physics never goes there).
    func bankHeight(x: Double) -> Double {
        let over = abs(x) - halfWidth
        guard over > 0 else { return 0 }
        return pow(over, 1.4) * 0.45
    }

    /// Uphill z of every feature, used for respawning before the thing you stacked on.
    var featureStarts: [Double] {
        (kickers.map(\.zStart) + rails.map(\.zStart)).sorted(by: >)
    }
}
