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

/// A feature's riding line (centre x, extent along the run).
struct FeatureLine: Equatable {
    enum Kind: Equatable { case kicker, rail, box }
    var kind: Kind
    var index: Int          // into course.kickers or course.rails
    var x: Double
    var zStart: Double      // uphill end
    var zEnd: Double        // downhill end (lip for kickers)
    var halfWidth: Double
}

struct Course {
    var slopeAngle: Double = rad(15)
    var halfWidth: Double = 16
    var startZ: Double = 0
    var finishZ: Double = -380
    var kickers: [Kicker]
    var rails: [Rail]

    /// v1 park: one kicker, one rail, one box.
    static let standard = Course(
        finishZ: -380,
        kickers: [
            Kicker(x: 0, zStart: -90, length: 7, width: 7, height: 2.0),
        ],
        rails: [
            Rail(x: -5, zStart: -185, zEnd: -207, height: 0.6, width: 0.08, isBox: false),
            Rail(x: 5, zStart: -275, zEnd: -295, height: 0.45, width: 0.7, isBox: true),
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

    /// Everything worth lining up for, used by the steering assist.
    var featureLines: [FeatureLine] {
        var out: [FeatureLine] = []
        for (i, k) in kickers.enumerated() {
            out.append(FeatureLine(kind: .kicker, index: i, x: k.x, zStart: k.zStart, zEnd: k.zLip, halfWidth: k.width / 2))
        }
        for (i, r) in rails.enumerated() {
            out.append(FeatureLine(kind: r.isBox ? .box : .rail, index: i, x: r.x, zStart: r.zStart, zEnd: r.zEnd,
                                   halfWidth: max(r.width / 2, 0.04)))
        }
        return out
    }

    /// Nearest feature whose start is between `minAhead` and `maxAhead` metres
    /// downhill of `z`.
    func nextFeature(fromZ z: Double, minAhead: Double = 0, maxAhead: Double) -> FeatureLine? {
        featureLines
            .filter { z - $0.zStart >= minAhead && z - $0.zStart <= maxAhead }
            .min { z - $0.zStart < z - $1.zStart }
    }

    /// Uphill z of every feature, used for respawning before the thing you stacked on.
    var featureStarts: [Double] {
        (kickers.map(\.zStart) + rails.map(\.zStart)).sorted(by: >)
    }
}
