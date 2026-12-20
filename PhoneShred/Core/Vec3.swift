import Foundation

/// Tiny double-precision vector so the game logic has no Apple-only dependencies.
struct Vec3: Equatable {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double = 0, _ y: Double = 0, _ z: Double = 0) {
        self.x = x
        self.y = y
        self.z = z
    }

    static let zero = Vec3()
    static let unitX = Vec3(1, 0, 0)
    static let unitY = Vec3(0, 1, 0)
    static let unitZ = Vec3(0, 0, 1)

    static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    static func * (s: Double, a: Vec3) -> Vec3 { a * s }
    static func += (a: inout Vec3, b: Vec3) { a = a + b }
    static func -= (a: inout Vec3, b: Vec3) { a = a - b }
    static prefix func - (a: Vec3) -> Vec3 { Vec3(-a.x, -a.y, -a.z) }

    func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }

    func cross(_ b: Vec3) -> Vec3 {
        Vec3(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x)
    }

    var length: Double { sqrt(dot(self)) }

    var normalized: Vec3 {
        let l = length
        return l > 1e-9 ? self * (1 / l) : self
    }
}

@inline(__always) func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
    min(max(v, lo), hi)
}

@inline(__always) func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
    a + (b - a) * t
}

@inline(__always) func deg(_ radians: Double) -> Double { radians * 180 / .pi }
@inline(__always) func rad(_ degrees: Double) -> Double { degrees * .pi / 180 }

/// Moves `current` toward `target` at a frame-rate independent rate.
@inline(__always) func approach(_ current: Double, _ target: Double, rate: Double, dt: Double) -> Double {
    lerp(current, target, 1 - exp(-rate * dt))
}

/// Small deterministic RNG so the park (trees etc.) looks the same every run.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
}
