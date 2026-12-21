import SwiftUI

enum PixelSize: Int, CaseIterable {
    case chunky, classic, sharp

    var label: String {
        switch self {
        case .chunky: return "CHUNKY"
        case .classic: return "CLASSIC"
        case .sharp: return "SHARP"
        }
    }

    /// Render resolution relative to screen points (1.0 = one pixel per point).
    var contentScale: CGFloat {
        switch self {
        case .chunky: return 0.42
        case .classic: return 0.6
        case .sharp: return 1.0
        }
    }
}

enum Sensitivity: Int, CaseIterable {
    case low, medium, high

    var label: String {
        switch self {
        case .low: return "LOW"
        case .medium: return "MED"
        case .high: return "HIGH"
        }
    }

    var multiplier: Double {
        switch self {
        case .low: return 0.7
        case .medium: return 1.0
        case .high: return 1.4
        }
    }
}

final class GameSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var goofy: Bool { didSet { defaults.set(goofy, forKey: "goofy") } }
    @Published var invertSteer: Bool { didSet { defaults.set(invertSteer, forKey: "invertSteer") } }
    @Published var flipHorizonLock: Bool { didSet { defaults.set(flipHorizonLock, forKey: "flipHorizonLock") } }
    @Published var sensitivity: Sensitivity { didSet { defaults.set(sensitivity.rawValue, forKey: "sensitivity") } }
    @Published var pixelSize: PixelSize { didSet { defaults.set(pixelSize.rawValue, forKey: "pixelSize") } }
    @Published var bestScore: Int { didSet { defaults.set(bestScore, forKey: "bestScore") } }
    @Published var haptics: Bool { didSet { defaults.set(haptics, forKey: "haptics") } }
    @Published var sound: Bool { didSet { defaults.set(sound, forKey: "sound") } }
    /// Set once the player has opened the Trick Lab (hides the "try it" hint on the menu).
    @Published var seenTrickLab: Bool { didSet { defaults.set(seenTrickLab, forKey: "seenTrickLab") } }

    init() {
        goofy = defaults.bool(forKey: "goofy")
        invertSteer = defaults.bool(forKey: "invertSteer")
        flipHorizonLock = defaults.bool(forKey: "flipHorizonLock")
        sensitivity = Sensitivity(rawValue: defaults.object(forKey: "sensitivity") as? Int ?? 1) ?? .medium
        pixelSize = PixelSize(rawValue: defaults.object(forKey: "pixelSize") as? Int ?? 1) ?? .classic
        bestScore = defaults.integer(forKey: "bestScore")
        haptics = defaults.object(forKey: "haptics") as? Bool ?? true
        sound = defaults.object(forKey: "sound") as? Bool ?? true
        seenTrickLab = defaults.bool(forKey: "seenTrickLab")
    }

    var simSettings: SimSettings {
        SimSettings(goofy: goofy, sensitivity: sensitivity.multiplier, invertSteer: invertSteer)
    }

    func record(score: Int) {
        if score > bestScore { bestScore = score }
    }
}
