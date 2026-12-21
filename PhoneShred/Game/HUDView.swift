import SwiftUI

/// Chunky pixel HUD drawn over the 3D view. Only the buttons and overlays take
/// touches; everything else lets them through to the grab layer underneath.
struct HUDView: View {
    @ObservedObject var hud: HUDModel
    let controller: GameController
    let activeZone: GrabZone?
    var bottomInset: CGFloat = 0
    let exit: () -> Void

    private var snap: HUDSnapshot { hud.snapshot }
    private var fx: HUDFX { hud.fx }
    private var finished: Bool { snap.state == .finished }
    private var slowMo: Bool { snap.timeScale < 1 && !finished }

    var body: some View {
        ZStack {
            ZStack {
                if slowMo {
                    SlowMoOverlay()
                        .transition(.opacity.combined(with: .scale(scale: 1.25)))
                }
            }
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.18), value: slowMo)

            if snap.grabsAllowed && !finished {
                GrabZonesOverlay(goofy: snap.effectiveGoofy, active: activeZone)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            ScreenFlash(trigger: fx.flashSerial, strength: fx.flashStrength,
                        color: fx.flashIsBail ? Palette.hot : Color.white)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            mainLayer

            if finished {
                resultsPanel
            } else if hud.paused {
                pausePanel
            }
        }
    }

    // MARK: Main layer

    private var mainLayer: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            VStack(spacing: 18) {
                hintView
                if let deg = snap.trickDegrees, deg > 0 {
                    TrickCounter(degrees: deg, quality: snap.trickQuality)
                }
                popupStack
                if snap.isGrinding {
                    BalanceMeter(balance: snap.balance, time: snap.time)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(HUDAnim.pop, value: snap.isGrinding)
            .allowsHitTesting(false)
            Spacer(minLength: 0)
            if !finished {
                PixelText("\(snap.speedKmh) KM/H", pixel: 2.5, color: snap.speedKmh >= 85 ? Palette.gold : Palette.ice)
                    .allowsHitTesting(false)
                    .padding(.bottom, 10 + bottomInset)
            }
        }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 8) {
            if !finished {
                PixelButton(title: "II", pixel: 3) { controller.setPaused(true) }
                    .frame(width: 60, height: 46)
                PixelButton(title: "RE", pixel: 3) { controller.requestRecenter() }
                    .frame(width: 60, height: 46)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                ScorePunch(score: snap.score)
                ZStack(alignment: .trailing) {
                    if comboShowing {
                        ComboMeter(combo: snap.combo, fraction: snap.comboFraction, pulse: fx.comboPulse)
                            .transition(.slam)
                    }
                    if snap.time - fx.comboBreakTime < 0.7 {
                        ComboShatter(text: "X\(fx.comboBreakValue)")
                            .id(fx.comboBreak)
                    }
                }
                .animation(HUDAnim.slam, value: comboShowing)
            }
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private var comboShowing: Bool { snap.combo > 1 || snap.comboFraction > 0 }

    // MARK: Hint

    /// Every new hint (3, 2, 1, GO!, grab names...) slams in; the toss prompt carries a timer.
    private var hintView: some View {
        let goVisible = snap.hint == nil && snap.time - fx.goTime < 0.75 && snap.time >= fx.goTime
        return ZStack {
            if let hint = snap.hint {
                hintContent(hint)
                    .id(hint)
                    .transition(.slam)
            } else if goVisible {
                PixelText("GO!", pixel: 16, color: Palette.aurora)
                    .id("go-\(fx.goSerial)")
                    .transition(.slam)
            }
        }
        .animation(HUDAnim.slam, value: snap.hint)
        .animation(HUDAnim.slam, value: goVisible)
    }

    @ViewBuilder
    private func hintContent(_ hint: String) -> some View {
        let pulse = CGFloat(1 + 0.08 * sin(snap.time * 10))
        if hint == "TOSS IT!" {
            let total = max(0.05, fx.tossWindowMax)
            TossPrompt(fraction: (snap.tossWindow ?? 0) / total, time: snap.time)
        } else if !hint.isEmpty && hint.allSatisfy({ $0.isNumber }) {
            PixelText(hint, pixel: 16, color: Palette.snow)
        } else if hint == "POP!" {
            // Kicker lip coming up: big, urgent, can't miss it.
            PixelText(hint, pixel: 9, color: Palette.gold)
                .scaleEffect(CGFloat(1 + 0.1 * sin(snap.time * 24)))
        } else if hint == "HOLD STILL" {
            PixelText(hint, pixel: 5, color: Palette.ice)
                .scaleEffect(pulse)
        } else {
            PixelText(HUDText.wrap(hint, maxChars: 18), pixel: 3, color: Palette.snow)
        }
    }

    // MARK: Popups

    private var popupStack: some View {
        let age = snap.time - fx.stampTime
        let stampVisible = age >= 0 && age < 1.2
        return VStack(spacing: 10) {
            ForEach(snap.popups) { popup in
                PopupView(popup: popup)
                    .transition(.slam)
            }
        }
        .animation(HUDAnim.slam, value: snap.popups.map { $0.id })
        .overlay(alignment: .bottom) {
            ZStack {
                if stampVisible {
                    GradeStamp(grade: fx.stampGrade)
                        .opacity(age > 0.9 ? max(0, (1.2 - age) / 0.3) : 1)
                        .id(fx.stampSerial)
                        .transition(.slam)
                }
            }
            .animation(HUDAnim.slam, value: fx.stampSerial)
            .offset(y: 50)
        }
    }

    // MARK: Results

    private var resultsPanel: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                PixelText("FINISH", pixel: 7, color: Palette.gold)
                if hud.newBest {
                    PixelText("NEW BEST!", pixel: 3, color: Palette.aurora)
                }
                statRow("SCORE", "\(snap.score)")
                statRow("BEST", "\(hud.best)")
                statRow("TRICKS", "\(snap.tricksLanded)")
                VStack(spacing: 6) {
                    PixelText("BEST TRICK", pixel: 2, color: Palette.steelLight, outline: nil)
                    if let name = snap.bestTrickName {
                        PixelText(HUDText.wrap(name.uppercased(), maxChars: 18), pixel: 2.5, color: Palette.snow)
                        PixelText("+\(snap.bestTrickPoints)", pixel: 2.5, color: Palette.gold)
                    } else {
                        PixelText("NONE", pixel: 2.5, color: Palette.steelLight)
                    }
                }
                .padding(.top, 4)
                HStack(spacing: 12) {
                    PixelButton(title: "AGAIN", pixel: 3.5) { controller.requestRestart() }
                    PixelButton(title: "MENU", pixel: 3.5, action: exit)
                }
                .frame(height: 66)
                .padding(.top, 6)
            }
            .padding(22)
            .background(panelBackground)
            .padding(.horizontal, 20)
        }
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            PixelText(label, pixel: 2.5, color: Palette.steelLight, outline: nil)
            Spacer(minLength: 8)
            PixelText(value, pixel: 3.5, color: Palette.gold)
        }
        .frame(maxWidth: 270)
    }

    // MARK: Pause

    private var pausePanel: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
            VStack(spacing: 14) {
                PixelText("PAUSED", pixel: 6, color: Palette.snow)
                    .padding(.bottom, 6)
                PixelButton(title: "RESUME", pixel: 4) { controller.setPaused(false) }
                    .frame(width: 230, height: 62)
                PixelButton(title: "RESTART", pixel: 4) { controller.requestRestart() }
                    .frame(width: 230, height: 62)
                PixelButton(title: "MENU", pixel: 4, action: exit)
                    .frame(width: 230, height: 62)
            }
            .padding(24)
            .background(panelBackground)
        }
    }

    private var panelBackground: some View {
        SteppedRect(step: 12)
            .fill(Palette.night.opacity(0.92))
            .overlay(SteppedRect(step: 12).stroke(Palette.steelLight, lineWidth: 4))
    }
}

// MARK: - Pieces

enum HUDText {
    /// Word-wraps for the pixel font so lines stay narrow enough for the screen.
    static func wrap(_ s: String, maxChars: Int) -> String {
        guard s.count > maxChars else { return s }
        var lines: [String] = []
        var current = ""
        for word in s.split(separator: " ") {
            let w = String(word)
            if current.isEmpty {
                current = w
            } else if current.count + 1 + w.count <= maxChars {
                current += " " + w
            } else {
                lines.append(current)
                current = w
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines.joined(separator: "\n")
    }

    /// Character count of the longest line.
    static func longestLine(_ s: String) -> Int {
        var best = 0
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            best = max(best, line.count)
        }
        return best
    }
}

struct PopupView: View {
    let popup: Popup

    private var color: Color {
        switch popup.style {
        case .trick: return Palette.snow
        case .sketchy: return Palette.gold
        case .bail: return Palette.hot
        case .info: return Palette.aurora
        }
    }

    var body: some View {
        let age = popup.age
        let fade = age < 1.3 ? 1.0 : max(0, 1 - (age - 1.3) / 0.5)
        let title = HUDText.wrap(popup.title, maxChars: 18)
        let longest = HUDText.longestLine(title)
        let titlePixel: CGFloat = longest <= 12 ? 4 : 3

        VStack(spacing: 6) {
            PixelText(title, pixel: titlePixel, color: color)
            if !popup.subtitle.isEmpty {
                PixelText(HUDText.wrap(popup.subtitle, maxChars: 22), pixel: 2.5,
                          color: popup.style == .trick || popup.style == .sketchy ? Palette.gold : Palette.ice)
            }
        }
        .opacity(fade)
        .offset(y: CGFloat(-max(0, age - 0.25) * 12))
    }
}

/// Faint, labelled edge zones you press and hold to grab.
struct GrabZonesOverlay: View {
    let goofy: Bool
    let active: GrabZone?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let band = h * 0.25
            let side = w * 0.35
            ZStack {
                zone(.nose, "NOSE")
                    .frame(width: w, height: band)
                    .position(x: w / 2, y: band / 2)
                zone(.tail, "TAIL")
                    .frame(width: w, height: band)
                    .position(x: w / 2, y: h - band / 2)
                zone(.left, TrickBook.grabName(.left, goofy: goofy).uppercased())
                    .frame(width: side, height: max(0, h - band * 2))
                    .position(x: side / 2, y: h / 2)
                zone(.right, TrickBook.grabName(.right, goofy: goofy).uppercased())
                    .frame(width: side, height: max(0, h - band * 2))
                    .position(x: w - side / 2, y: h / 2)
            }
        }
    }

    private func zone(_ z: GrabZone, _ label: String) -> some View {
        let on = active == z
        return ZStack {
            Rectangle()
                .fill(Palette.ice.opacity(on ? 0.22 : 0.07))
            Rectangle()
                .strokeBorder(Palette.ice.opacity(on ? 0.7 : 0.25), style: StrokeStyle(lineWidth: 3, dash: [9, 6]))
            PixelText(label, pixel: 3, color: on ? Palette.gold : Palette.snow.opacity(0.8))
        }
    }
}
