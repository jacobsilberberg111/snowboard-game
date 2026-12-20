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
    private var finished: Bool { snap.state == .finished }

    var body: some View {
        ZStack {
            if snap.timeScale < 1 && !finished {
                SlowMoVignette()
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if snap.grabsAllowed && !finished {
                GrabZonesOverlay(goofy: snap.effectiveGoofy, active: activeZone)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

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
                popupStack
                if snap.isGrinding {
                    BalanceMeter(balance: snap.balance)
                }
            }
            .allowsHitTesting(false)
            Spacer(minLength: 0)
            if !finished {
                PixelText("\(snap.speedKmh) KM/H", pixel: 2.5, color: Palette.ice)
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
                PixelText("\(snap.score)", pixel: 4, color: Palette.snow)
                if snap.combo > 1 || snap.comboFraction > 0 {
                    HStack(spacing: 6) {
                        PixelText("X\(snap.combo)", pixel: 3, color: Palette.gold)
                        ComboBar(fraction: snap.comboFraction)
                    }
                }
            }
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    // MARK: Hint

    @ViewBuilder
    private var hintView: some View {
        if let hint = snap.hint {
            let pulse = CGFloat(1 + 0.08 * sin(snap.time * 10))
            if hint == "TOSS IT!" {
                PixelText(hint, pixel: 7, color: Palette.gold)
                    .scaleEffect(pulse)
            } else if !hint.isEmpty && hint.allSatisfy({ $0.isNumber }) {
                let frac = snap.countdown - floor(snap.countdown)
                PixelText(hint, pixel: 14, color: Palette.snow)
                    .scaleEffect(CGFloat(1 + 0.3 * frac))
            } else if hint == "HOLD STILL" {
                PixelText(hint, pixel: 5, color: Palette.ice)
                    .scaleEffect(pulse)
            } else {
                PixelText(HUDText.wrap(hint, maxChars: 18), pixel: 3, color: Palette.snow)
            }
        }
    }

    // MARK: Popups

    private var popupStack: some View {
        VStack(spacing: 10) {
            ForEach(snap.popups) { popup in
                PopupView(popup: popup)
            }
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
        let appear = min(max(age / 0.15, 0), 1)
        let eased = 1 - (1 - appear) * (1 - appear)
        let scale = 1.5 - 0.5 * eased
        let fade = age < 1.3 ? 1.0 : max(0, 1 - (age - 1.3) / 0.5)
        let title = HUDText.wrap(popup.title, maxChars: 18)
        let titleLines: [String] = title.components(separatedBy: "\n")
        let longest: Int = titleLines.map { (line: String) -> Int in line.count }.max() ?? 0
        let titlePixel: CGFloat = longest <= 12 ? 4 : 3

        VStack(spacing: 6) {
            PixelText(title, pixel: titlePixel, color: color)
            if !popup.subtitle.isEmpty {
                PixelText(HUDText.wrap(popup.subtitle, maxChars: 22), pixel: 2.5, color: Palette.ice)
            }
        }
        .scaleEffect(CGFloat(scale))
        .opacity(fade)
        .offset(y: CGFloat(-age * 10))
    }
}

struct ComboBar: View {
    let fraction: Double

    var body: some View {
        let lit = Int((max(0, min(1, fraction)) * 8).rounded(.up))
        HStack(spacing: 2) {
            ForEach(0..<8, id: \.self) { i in
                Rectangle()
                    .fill(i < lit ? Palette.gold : Palette.steelDark)
                    .frame(width: 7, height: 10)
            }
        }
        .padding(3)
        .background(Rectangle().fill(Palette.ink))
    }
}

struct BalanceMeter: View {
    let balance: Double

    var body: some View {
        let w: CGFloat = 240
        let h: CGFloat = 16
        let x = CGFloat(clamp(balance / 25, -1, 1)) * (w / 2)
        VStack(spacing: 6) {
            PixelText("BALANCE", pixel: 2, color: Palette.snow)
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
                    .fill(Palette.snow)
                    .frame(width: 6, height: h + 12)
                    .overlay(Rectangle().stroke(Palette.ink, lineWidth: 2))
                    .offset(x: x)
            }
            .frame(width: w, height: h + 12)
            .padding(.horizontal, 3)
            .background(Rectangle().fill(Palette.ink).frame(height: h + 6))
        }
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

/// Cold tint around the edges while time is slowed for a trick.
struct SlowMoVignette: View {
    var body: some View {
        Rectangle()
            .strokeBorder(Palette.ice.opacity(0.35), lineWidth: 10)
            .background(Palette.ice.opacity(0.06))
    }
}
