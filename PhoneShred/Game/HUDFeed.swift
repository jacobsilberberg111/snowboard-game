import SwiftUI

/// Where things sit on the in-game HUD and how long they stay.
///
/// Portrait chase cam: the rider sits a little below the middle and the next jump / rail
/// is just above it, so roughly 18%...72% of the screen height is kept clear while riding.
/// Persistent readouts (pause, recenter, speed, score, combo) live in the top corners;
/// everything that reacts to what you just did lives in one bottom band, in three
/// fixed-height slots so nothing jumps around:
///
///     headline  rotation counter while a trick plays back / brief PERFECT! / big combo
///     prompt    POP!, TOSS IT! + timer, grab + rail names, balance meter
///     feed      the last two tricks, one line each: grade badge, name, points
enum HUDLayout {
    static let headlineHeight: CGFloat = 58
    static let promptHeight: CGFloat = 62
    static let feedHeight: CGFloat = 50
    static let maxFeedLines = 2
    /// Widest a feed line may get before it drops to the small font / wraps.
    static let feedMaxWidth: CGFloat = 350
    /// How long a headline flash stays up.
    static let headlineLife = 1.2

    /// Seconds a popup stays in the feed.
    static func life(of p: Popup) -> Double {
        switch p.weight {
        case .minor: return 0.9
        case .normal, .big: return p.style == .bail ? 1.6 : 1.25
        }
    }

    /// Feed lines, oldest first, at most two. Big info moments (named combos, finish)
    /// only show as a headline; big tricks show both (headline = grade, feed = details).
    static func feed(_ popups: [Popup]) -> [Popup] {
        let live = popups.filter { p in
            !(p.weight == .big && p.style == .info) && p.age < life(of: p)
        }
        return Array(live.suffix(maxFeedLines))
    }

    static func headline(_ popups: [Popup]) -> Popup? {
        popups.last { $0.weight == .big && $0.age < headlineLife }
    }

    /// 1 until the last `tail` seconds of `life`, then fades to 0.
    static func fade(age: Double, life: Double, tail: Double = 0.25) -> Double {
        let left = life - age
        return left >= tail ? 1 : max(0, left / tail)
    }

    /// Approximate on-screen width of a single line of pixel text.
    static func textWidth(_ chars: Int, pixel: CGFloat) -> CGFloat {
        CGFloat(max(0, chars * 6 + 1)) * pixel
    }
}

/// One line of the trick feed: `[GRADE] TRICK NAME +POINTS`.
struct FeedLine: View {
    let popup: Popup
    let newest: Bool

    private var isScored: Bool { popup.points > 0 }

    private var name: String {
        var t = popup.title
        if popup.style == .sketchy && isScored && t.hasPrefix("SKETCHY ") {
            t = String(t.dropFirst(8))     // the badge says it
        }
        return HUDText.clean(t)
    }

    private var badge: (text: String, color: Color)? {
        guard isScored else { return nil }
        switch popup.style {
        case .trick: return popup.perfect ? ("PERFECT", Palette.gold) : ("CLEAN", Palette.aurora)
        case .sketchy: return ("SKETCHY", Palette.hot)
        case .info: return ("COMBO", Palette.aurora)
        case .bail: return nil
        }
    }

    private var nameColor: Color {
        switch popup.style {
        case .trick: return Palette.snow
        case .sketchy: return isScored ? Palette.snow : Palette.gold
        case .bail: return Palette.hot
        case .info:
            if popup.title.hasPrefix("PERFECT") { return Palette.gold }
            return popup.weight == .minor ? Palette.ice : Palette.aurora
        }
    }

    /// Small trailing note: bail reason, or REPEAT on a repeated trick.
    private var note: String {
        if popup.style == .bail { return HUDText.clean(popup.subtitle) }
        if isScored && popup.repeated { return "REPEAT" }
        if !isScored && popup.style != .info { return HUDText.clean(popup.subtitle) }
        return ""
    }

    /// Font size and wrapped title so the whole line fits across the screen.
    private func layout(points: String, badge b: (text: String, color: Color)?, note n: String)
        -> (pixel: CGFloat, title: String) {
        var fixed: CGFloat = 0
        if let b { fixed += HUDLayout.textWidth(b.text.count, pixel: 2) + 8 + 7 }
        if !n.isEmpty { fixed += HUDLayout.textWidth(n.count, pixel: 2) + 7 }
        if !points.isEmpty { fixed += 7 }
        let big: CGFloat = popup.weight == .minor ? 2 : 2.5
        let fits = fixed + HUDLayout.textWidth(name.count + points.count, pixel: big) <= HUDLayout.feedMaxWidth
        let px: CGFloat = fits ? big : 2
        let room = (HUDLayout.feedMaxWidth - fixed - HUDLayout.textWidth(points.count, pixel: px)) / (6 * px)
        return (px, HUDText.wrap(name, maxChars: max(8, Int(room))))
    }

    var body: some View {
        let fade = HUDLayout.fade(age: popup.age, life: HUDLayout.life(of: popup))
        let points = isScored ? "+\(popup.points)" : ""
        let b = badge
        let n = note
        let fit = layout(points: points, badge: b, note: n)
        let px = fit.pixel
        let title = fit.title

        HStack(alignment: .center, spacing: 7) {
            if let b {
                GradeBadge(text: b.text, color: b.color)
            }
            PixelText(title, pixel: px, color: nameColor)
            if !points.isEmpty {
                PixelText(points, pixel: px, color: Palette.gold)
            }
            if !n.isEmpty {
                PixelText(n, pixel: 2, color: popup.style == .bail ? Palette.ice : Palette.steelLight)
            }
        }
        .opacity(fade * (newest ? 1 : 0.6))
        .scaleEffect(newest ? 1 : 0.88)
    }
}

/// Small boxed grade tag at the start of a feed line.
struct GradeBadge: View, Equatable {
    let text: String
    let color: Color

    var body: some View {
        PixelText(text, pixel: 2, color: color, outline: nil)
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background(SteppedRect(step: 3).fill(Palette.ink.opacity(0.8)))
            .overlay(SteppedRect(step: 3).stroke(color, lineWidth: 2))
    }
}

/// Brief, slightly see-through headline for the few moments that deserve it:
/// a PERFECT landing on a big trick, a big named combo, the finish.
struct BigMoment: View {
    let popup: Popup

    var body: some View {
        let fade = HUDLayout.fade(age: popup.age, life: HUDLayout.headlineLife, tail: 0.3)
        let isTrick = popup.style == .trick || popup.style == .sketchy
        let title = isTrick ? "PERFECT!" : HUDText.clean(popup.title)
        let sub = isTrick ? "" : HUDText.clean(popup.subtitle)
        VStack(spacing: 4) {
            PixelText(title, pixel: title.count <= 10 ? 4 : 3.5, color: isTrick ? Palette.gold : Palette.aurora)
            if !sub.isEmpty {
                PixelText(sub, pixel: 2, color: Palette.gold)
            }
        }
        .opacity(0.88 * fade)
    }
}
