import SwiftUI

// Punchy, cheap HUD pieces. The HUD model publishes at ~20 Hz, so anything that has
// to *move* uses SwiftUI transitions / keyframe animations (which run at display rate)
// keyed on serials from `HUDFX`, rather than being recomputed from snapshot time.

enum HUDAnim {
    /// Springy overshoot for things slamming onto the screen.
    static let slam = Animation.spring(response: 0.3, dampingFraction: 0.5)
    /// Quicker, smaller pop.
    static let pop = Animation.spring(response: 0.22, dampingFraction: 0.55)
}

extension AnyTransition {
    /// Comes in huge and slams down to size (pair with `HUDAnim.slam` for the overshoot);
    /// leaves with a quick fade.
    static var slam: AnyTransition {
        .asymmetric(insertion: .scale(scale: 2.4).combined(with: .opacity),
                    removal: .opacity)
    }
}

/// Values for keyframe "punch" animations.
struct PunchValues {
    var scale: CGFloat = 1
    var angle: Double = 0
}

struct HUDFlashValue {
    var opacity: Double = 0
}

// MARK: - Full-screen flash

/// A one-shot colour flash each time `trigger` changes.
struct ScreenFlash: View {
    let trigger: Int
    let strength: Double
    let color: Color

    var body: some View {
        color
            .keyframeAnimator(initialValue: HUDFlashValue(), trigger: trigger) { content, value in
                content.opacity(value.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(strength)
                    LinearKeyframe(0, duration: 0.26)
                }
            }
    }
}

// MARK: - Score / combo

/// Score that punches every time it goes up.
struct ScorePunch: View {
    let score: Int

    var body: some View {
        PixelText("\(score)", pixel: 4, color: Palette.snow)
            .keyframeAnimator(initialValue: PunchValues(), trigger: score) { content, v in
                content.scaleEffect(v.scale, anchor: .trailing)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1.35, duration: 0.06)
                    SpringKeyframe(1.0, duration: 0.3, spring: .bouncy)
                }
            }
    }
}

/// Combo multiplier + decay bar. The number punches on every combo bump and gets
/// hotter the higher it goes.
struct ComboMeter: View {
    let combo: Int
    let fraction: Double
    let pulse: Int

    private var color: Color {
        switch combo {
        case ...1: return Palette.snow
        case 2: return Palette.gold
        case 3: return Palette.aurora
        default: return Palette.hot
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            PixelText("X\(combo)", pixel: 3.5, color: color)
                .keyframeAnimator(initialValue: PunchValues(), trigger: pulse) { content, v in
                    content
                        .scaleEffect(v.scale)
                        .rotationEffect(.degrees(v.angle))
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        CubicKeyframe(2.0, duration: 0.07)
                        SpringKeyframe(1.0, duration: 0.4, spring: .bouncy)
                    }
                    KeyframeTrack(\.angle) {
                        CubicKeyframe(-14, duration: 0.07)
                        SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                    }
                }
            ComboBar(fraction: fraction, urgent: fraction < 0.25)
        }
    }
}

/// The combo number breaking into pieces when the combo is lost.
struct ComboShatter: View {
    let text: String
    @State private var burst = false

    private static let slices: [(dx: CGFloat, dy: CGFloat, rot: Double)] = [
        (-24, -26, -38), (10, 30, 24), (30, -8, 55),
    ]
    private static let shards: [(dx: CGFloat, dy: CGFloat)] = [
        (-42, -8), (-22, 30), (6, -38), (34, 22), (46, -22), (-34, 24), (18, 40),
    ]

    var body: some View {
        ZStack {
            ForEach(0..<Self.slices.count, id: \.self) { i in
                PixelText(text, pixel: 3.5, color: Palette.hot)
                    .clipShape(SliceShape(index: i, count: Self.slices.count))
                    .rotationEffect(.degrees(burst ? Self.slices[i].rot : 0))
                    .offset(x: burst ? Self.slices[i].dx : 0, y: burst ? Self.slices[i].dy : 0)
            }
            ForEach(0..<Self.shards.count, id: \.self) { i in
                Rectangle()
                    .fill(i % 2 == 0 ? Palette.hot : Palette.gold)
                    .frame(width: 5, height: 5)
                    .offset(x: burst ? Self.shards[i].dx : 0, y: burst ? Self.shards[i].dy : 0)
            }
        }
        .animation(.easeOut(duration: 0.45), value: burst)
        .opacity(burst ? 0 : 1)
        .animation(.easeIn(duration: 0.6), value: burst)
        .onAppear { burst = true }
    }
}

/// One horizontal band of a view, for shattering text.
struct SliceShape: Shape {
    let index: Int
    let count: Int

    func path(in rect: CGRect) -> Path {
        let h = rect.height / CGFloat(max(1, count))
        return Path(CGRect(x: rect.minX - 4, y: rect.minY + h * CGFloat(index), width: rect.width + 8, height: h))
    }
}

struct ComboBar: View {
    let fraction: Double
    var urgent = false

    var body: some View {
        let lit = Int((max(0, min(1, fraction)) * 8).rounded(.up))
        HStack(spacing: 2) {
            ForEach(0..<8, id: \.self) { i in
                Rectangle()
                    .fill(i < lit ? (urgent ? Palette.hot : Palette.gold) : Palette.steelDark)
                    .frame(width: 7, height: 10)
            }
        }
        .padding(3)
        .background(Rectangle().fill(Palette.ink))
    }
}

// MARK: - Landing grade

struct GradeStamp: View {
    let grade: TrickGrade

    private var text: String {
        switch grade {
        case .perfect: return "PERFECT!"
        case .clean: return "CLEAN"
        case .sketchy: return "SKETCHY"
        }
    }

    private var color: Color {
        switch grade {
        case .perfect: return Palette.gold
        case .clean: return Palette.aurora
        case .sketchy: return Palette.hot
        }
    }

    var body: some View {
        PixelText(text, pixel: grade == .perfect ? 4.5 : 3.5, color: color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(SteppedRect(step: 5).fill(Palette.ink.opacity(0.85)))
            .overlay(SteppedRect(step: 5).stroke(color, lineWidth: 3))
            .rotationEffect(.degrees(grade == .sketchy ? 5 : -4))
    }
}

// MARK: - Toss window

/// "TOSS IT!" with a draining segmented timer for the slow-mo trick window.
struct TossPrompt: View {
    let fraction: Double     // 1 → 0
    let time: Double

    var body: some View {
        let f = max(0, min(1, fraction))
        let urgent = f < 0.35
        let pulse = CGFloat(1 + (urgent ? 0.1 : 0.06) * sin(time * (urgent ? 22 : 12)))
        VStack(spacing: 12) {
            PixelText("TOSS IT!", pixel: 7, color: urgent ? Palette.hot : Palette.gold)
                .scaleEffect(pulse)
            TossTimerBar(fraction: f, urgent: urgent)
        }
    }
}

struct TossTimerBar: View, Equatable {
    let fraction: Double
    let urgent: Bool

    private static let segments = 12

    var body: some View {
        let lit = Int((fraction * Double(Self.segments)).rounded(.up))
        HStack(spacing: 3) {
            ForEach(0..<Self.segments, id: \.self) { i in
                Rectangle()
                    .fill(i < lit ? (urgent ? Palette.hot : Palette.gold) : Palette.steelDark)
                    .frame(width: 13, height: 13)
            }
        }
        .padding(4)
        .background(Rectangle().fill(Palette.ink))
    }
}

// MARK: - Rotation counter

/// Live rotation readout while the rider plays back your toss ("180", "360"...).
/// Punches every time it passes another half turn.
struct TrickCounter: View {
    let degrees: Int
    let quality: LandingQuality?

    private var color: Color {
        switch quality {
        case .some(.bail): return Palette.hot
        case .some(.sketchy): return Palette.gold
        default: return Palette.aurora
        }
    }

    var body: some View {
        PixelText("\(degrees)", pixel: 9, color: color)
            .keyframeAnimator(initialValue: PunchValues(), trigger: degrees / 180) { content, v in
                content.scaleEffect(v.scale)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1.45, duration: 0.05)
                    SpringKeyframe(1.0, duration: 0.3, spring: .bouncy)
                }
            }
    }
}

// MARK: - Rails

struct BalanceMeter: View {
    let balance: Double      // degrees, ±railStackLimit = stack it
    let time: Double

    var body: some View {
        let w: CGFloat = 240
        let h: CGFloat = 16
        let b = clamp(balance / GameSim.railStackLimit, -1, 1)
        let danger = max(0, (abs(b) - 0.5) / 0.5)        // 0...1 over the outer half
        let x = CGFloat(b) * (w / 2)
        let shakeX = CGFloat(sin(time * 61) * 6 * danger)
        let shakeY = CGFloat(cos(time * 47) * 2.5 * danger)
        let hot = danger > 0.55
        VStack(spacing: 6) {
            PixelText(hot ? "BALANCE!" : "BALANCE", pixel: 2, color: hot ? Palette.hot : Palette.snow)
            ZStack {
                HStack(spacing: 0) {
                    Rectangle().fill(Palette.hot).frame(width: w * 0.14)
                    Rectangle().fill(Palette.gold).frame(width: w * 0.16)
                    Rectangle().fill(Palette.aurora).frame(width: w * 0.40)
                    Rectangle().fill(Palette.gold).frame(width: w * 0.16)
                    Rectangle().fill(Palette.hot).frame(width: w * 0.14)
                }
                .frame(width: w, height: h)
                Rectangle()
                    .fill(Palette.ink.opacity(0.6))
                    .frame(width: 2, height: h)
                Rectangle()
                    .fill(hot ? Palette.hot : Palette.snow)
                    .frame(width: 6, height: h + 12)
                    .overlay(Rectangle().stroke(Palette.ink, lineWidth: 2))
                    .offset(x: x)
                    // Interpolate between 20 Hz HUD updates so the needle glides.
                    .animation(.linear(duration: 0.06), value: x)
            }
            .frame(width: w, height: h + 12)
            .padding(.horizontal, 3)
            .background(Rectangle().fill(Palette.ink).frame(height: h + 6))
        }
        .scaleEffect(1 + 0.06 * CGFloat(danger))
        .offset(x: shakeX, y: shakeY)
    }
}

// MARK: - Slow-mo

/// Cinematic bars + cold edge tint while time is slowed for a trick.
struct SlowMoOverlay: View {
    var body: some View {
        ZStack {
            Rectangle()
                .strokeBorder(Palette.ice.opacity(0.35), lineWidth: 10)
                .background(Palette.ice.opacity(0.06))
                .ignoresSafeArea()
            VStack(spacing: 0) {
                Color.black.opacity(0.8)
                    .frame(height: 40)
                    .ignoresSafeArea(edges: .top)
                Spacer(minLength: 0)
                Color.black.opacity(0.8)
                    .frame(height: 40)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }
}
