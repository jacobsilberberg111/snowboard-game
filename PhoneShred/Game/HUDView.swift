import SwiftUI

/// Chunky pixel HUD drawn over the 3D view. Only the buttons and overlays take
/// touches; everything else lets them through to the grab layer underneath.
///
/// Layout (see `HUDLayout`): top corners = pause / recenter / speed and score / combo;
/// the middle of the screen stays clear for the rider and the feature ahead; every
/// trick reaction lives in one bottom band (headline, prompt, two-line trick feed).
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
                        .transition(.opacity)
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
        ZStack {
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                if !finished {
                    bottomBand
                        .padding(.bottom, 6 + bottomInset)
                }
            }
            countdownCue
                .allowsHitTesting(false)
        }
    }

    private var topBar: some View {
        HStack(alignment: .top, spacing: 8) {
            if !finished {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        PixelButton(title: "II", pixel: 2.5) { controller.setPaused(true) }
                            .frame(width: 50, height: 40)
                        PixelButton(title: "RE", pixel: 2.5) { controller.requestRecenter() }
                            .frame(width: 50, height: 40)
                    }
                    PixelText("\(snap.speedKmh) KM/H", pixel: 2,
                              color: snap.speedKmh >= 85 ? Palette.gold : Palette.ice)
                        .allowsHitTesting(false)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                ScorePunch(score: snap.score)
                ZStack(alignment: .trailing) {
                    if comboShowing {
                        ComboMeter(combo: snap.combo, fraction: snap.comboFraction, pulse: fx.comboPulse)
                            .transition(.pop)
                    }
                    if snap.time - fx.comboBreakTime < 0.7 {
                        ComboShatter(text: "X\(fx.comboBreakValue)")
                            .id(fx.comboBreak)
                    }
                }
                .animation(HUDAnim.pop, value: comboShowing)
            }
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private var comboShowing: Bool { snap.combo > 1 || snap.comboFraction > 0 }

    // MARK: Countdown (the only thing allowed in the middle, and only before the run)

    private var countdownCue: some View {
        let cue: String? = snap.state == .countdown ? snap.hint : nil
        let goVisible = cue == nil && snap.time - fx.goTime < 0.6 && snap.time >= fx.goTime
        return ZStack {
            if let cue {
                countdownContent(cue)
                    .id(cue)
                    .transition(.slam)
            } else if goVisible {
                PixelText("GO!", pixel: 10, color: Palette.aurora)
                    .id("go-\(fx.goSerial)")
                    .transition(.slam)
            }
        }
        .animation(HUDAnim.slam, value: cue)
        .animation(HUDAnim.slam, value: goVisible)
    }

    @ViewBuilder
    private func countdownContent(_ hint: String) -> some View {
        if !hint.isEmpty && hint.allSatisfy({ $0.isNumber }) {
            PixelText(hint, pixel: 14, color: Palette.snow)
        } else if hint == "HOLD STILL" {
            PixelText(hint, pixel: 4, color: Palette.ice)
                .scaleEffect(CGFloat(1 + 0.06 * sin(snap.time * 10)))
        } else {
            PixelText(HUDText.wrap(HUDText.clean(hint), maxChars: 18), pixel: 3, color: Palette.snow)
        }
    }

    // MARK: Bottom band

    private var bottomBand: some View {
        VStack(spacing: 4) {
            headlineSlot
                .frame(height: HUDLayout.headlineHeight)
            promptSlot
                .frame(height: HUDLayout.promptHeight)
            feedSlot
                .frame(height: HUDLayout.feedHeight, alignment: .bottom)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .allowsHitTesting(false)
    }

    /// Rotation counter while a trick plays back; otherwise a brief big-moment flash.
    private var headlineSlot: some View {
        let big = HUDLayout.headline(snap.popups)
        let degrees = snap.trickDegrees ?? 0
        let counting = degrees > 0
        return ZStack {
            if counting {
                TrickCounter(degrees: degrees, quality: snap.trickQuality)
                    .transition(.opacity)
            } else if let big {
                BigMoment(popup: big)
                    .id(big.id)
                    .transition(.pop)
            }
        }
        .animation(HUDAnim.pop, value: big?.id)
        .animation(.easeOut(duration: 0.12), value: counting)
    }

    /// Riding prompts: POP!, TOSS IT!, grab / rail names, REGRIP, plus the balance meter.
    private var promptSlot: some View {
        let hint: String? = snap.state == .countdown ? nil : snap.hint
        return VStack(spacing: 6) {
            ZStack {
                if let hint {
                    promptContent(hint)
                        .id(hint)
                        .transition(.pop)
                }
            }
            .animation(HUDAnim.pop, value: hint)
            if snap.isGrinding {
                BalanceMeter(balance: snap.balance, time: snap.time)
                    .transition(.opacity)
            }
        }
        .animation(HUDAnim.pop, value: snap.isGrinding)
    }

    @ViewBuilder
    private func promptContent(_ hint: String) -> some View {
        if hint == "TOSS IT!" {
            let total = max(0.05, fx.tossWindowMax)
            TossPrompt(fraction: (snap.tossWindow ?? 0) / total, time: snap.time)
        } else if hint == "POP!" {
            // Kicker lip coming up: urgent, but small and below the rider.
            PixelText(hint, pixel: 5, color: Palette.gold)
                .scaleEffect(CGFloat(1 + 0.08 * sin(snap.time * 24)))
        } else {
            let text = HUDText.clean(hint)
            PixelText(HUDText.wrap(text, maxChars: 22), pixel: text.count <= 12 ? 3 : 2.5, color: promptColor(text))
        }
    }

    private func promptColor(_ text: String) -> Color {
        if text == "REGRIP" { return Palette.hot }
        if text == "HOLD TO GRAB" { return Palette.ice }
        if snap.feel.grabbing { return Palette.gold }
        return Palette.snow
    }

    /// The last two tricks / events, newest at the bottom, older one dimmed.
    private var feedSlot: some View {
        let lines = HUDLayout.feed(snap.popups)
        let newestID = lines.last?.id
        return VStack(spacing: 4) {
            ForEach(lines) { p in
                FeedLine(popup: p, newest: p.id == newestID)
                    .transition(.feed)
            }
        }
        .animation(HUDAnim.pop, value: lines.map { $0.id })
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

    /// Upper-cased, with characters the pixel font doesn't have swapped for ones it does.
    static func clean(_ s: String) -> String {
        s.uppercased().replacingOccurrences(of: "&", with: "+")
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

/// Grab zones while airborne. The touch zones are big (see `GameView.zone`), but all
/// that's drawn is a thin bar on each screen edge with a small label hugging it, so the
/// landing stays visible. The zone you're holding lights up.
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
                if let a = active {
                    let r = Self.rect(a, w: w, h: h, band: band, side: side)
                    Rectangle()
                        .fill(Palette.ice.opacity(0.08))
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                }
                edgeBar(.nose, horizontal: true, length: w * 0.5)
                    .position(x: w / 2, y: 3)
                edgeBar(.tail, horizontal: true, length: w * 0.5)
                    .position(x: w / 2, y: h - 3)
                edgeBar(.left, horizontal: false, length: h * 0.3)
                    .position(x: 3, y: h / 2)
                edgeBar(.right, horizontal: false, length: h * 0.3)
                    .position(x: w - 3, y: h / 2)

                label(.nose, "NOSE")
                    .position(x: w / 2, y: max(70, band * 0.38))
                label(.tail, "TAIL")
                    .position(x: w / 2, y: h - 14)
                label(.left, Self.vertical(TrickBook.grabName(.left, goofy: goofy)))
                    .position(x: 16, y: h / 2)
                label(.right, Self.vertical(TrickBook.grabName(.right, goofy: goofy)))
                    .position(x: w - 16, y: h / 2)
            }
        }
    }

    private func edgeBar(_ z: GrabZone, horizontal: Bool, length: CGFloat) -> some View {
        let on = active == z
        let thick: CGFloat = on ? 6 : 4
        return Rectangle()
            .fill(on ? Palette.gold : Palette.ice.opacity(0.4))
            .frame(width: horizontal ? length : thick, height: horizontal ? thick : length)
    }

    private func label(_ z: GrabZone, _ text: String) -> some View {
        let on = active == z
        return PixelText(text, pixel: 2, color: on ? Palette.gold : Palette.snow)
            .opacity(on ? 1 : 0.55)
    }

    /// Stacks the letters so a side label hugs the screen edge.
    static func vertical(_ name: String) -> String {
        HUDText.clean(name).filter { $0 != " " }.map { String($0) }.joined(separator: "\n")
    }

    static func rect(_ z: GrabZone, w: CGFloat, h: CGFloat, band: CGFloat, side: CGFloat) -> CGRect {
        switch z {
        case .nose: return CGRect(x: 0, y: 0, width: w, height: band)
        case .tail: return CGRect(x: 0, y: h - band, width: w, height: band)
        case .left: return CGRect(x: 0, y: band, width: side, height: max(0, h - band * 2))
        case .right: return CGRect(x: w - side, y: band, width: side, height: max(0, h - band * 2))
        }
    }
}
