import SwiftUI
import UIKit
import QuartzCore

// MARK: - Model

/// One finished trick in the lab's history.
struct LabEntry: Identifiable {
    let id = UUID()
    let name: String
    let quality: LandingQuality
    let residual: Double
    let rotation: TossRotation
    let airTime: Double
}

/// Polls MotionInput at display rate and turns it into things the lab screen can draw.
final class TrickLabModel: ObservableObject {
    // Settings mirrored from GameSettings (set by the view).
    var goofy = false
    var haptics = true

    // Live values.
    @Published var now: Double = CACurrentMediaTime()
    @Published var carve: Double = 0          // degrees, + = right edge down
    @Published var pitch: Double = 0          // degrees, - = top tipped away (tuck)
    @Published var flat = false
    @Published var popTime: Double = -10
    @Published var popStrength: Double = 0
    @Published var inToss = false
    @Published var tossStartTime: Double = 0
    @Published var readout = TossRotation()   // live rotation, or the last caught one
    @Published var displayRot = TossRotation() // what the board graphic shows
    @Published var result: LabEntry?
    @Published var resultTime: Double = -10
    @Published var cancelTime: Double = -10
    @Published var history: [LabEntry] = []

    // Coaching progress.
    @Published var didFlat = false
    @Published var didPop = false
    @Published var didSpin = false
    @Published var didFlip = false
    @Published var didCatch = false

    private var tiltFrame: TiltFrame?
    private var startTime = 0.0
    private var flatSince: Double?
    private var link: CADisplayLink?
    private let proxy = LabDisplayLinkProxy()
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let notify = UINotificationFeedbackGenerator()

    /// How long the board freezes on the caught rotation so you can see what the game saw.
    static let holdTime = 1.4

    deinit {
        // Safety net if the view went away without onDisappear: the run loop would
        // otherwise keep the display link (and its proxy) firing forever.
        link?.invalidate()
    }

    func start() {
        MotionInput.shared.start()
        UIApplication.shared.isIdleTimerDisabled = true
        startTime = CACurrentMediaTime()
        tiltFrame = nil
        light.prepare(); medium.prepare(); heavy.prepare(); notify.prepare()
        guard link == nil else { return }
        proxy.handler = { [weak self] in self?.tick() }
        let l = CADisplayLink(target: proxy, selector: #selector(LabDisplayLinkProxy.fire))
        l.add(to: .main, forMode: .common)
        link = l
    }

    func stop() {
        link?.invalidate()
        link = nil
        proxy.handler = nil
        MotionInput.shared.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func recenter() {
        let f = MotionInput.shared.read()
        tiltFrame = TiltFrame(gravity: f.gravity)
        if haptics { light.impactOccurred() }
    }

    // MARK: Per frame

    private func tick() {
        let t = CACurrentMediaTime()
        let f = MotionInput.shared.read()

        // Calibrate once the first real samples have arrived (and on RECENTER).
        if tiltFrame == nil, t - startTime > 0.35 {
            tiltFrame = TiltFrame(gravity: f.gravity)
        }
        if let tf = tiltFrame {
            carve = tf.roll(f.gravity)
            pitch = tf.pitch(f.gravity)
        }

        // "Flat, screen up": gravity points straight out of the back of the phone.
        let isFlat = f.gravity.normalized.z < -0.92
        flat = isFlat
        if isFlat {
            if flatSince == nil { flatSince = t }
            if let s = flatSince, t - s > 0.8, !didFlat { didFlat = true }
        } else {
            flatSince = nil
        }

        for e in f.events {
            switch e {
            case .lift:
                popTime = t
                popStrength = min(1, max(0, f.liftStrength))
                didPop = true
                if haptics { medium.impactOccurred(intensity: CGFloat(0.55 + 0.45 * popStrength)) }
            case .tossStart:
                inToss = true
                tossStartTime = t
                result = nil
                if haptics { light.impactOccurred() }
            case .tossCatch(let rot, let air):
                inToss = false
                let trick = TrickBook.classify(rot, goofy: goofy, ridingSwitch: false)
                let entry = LabEntry(name: trick.name, quality: trick.quality, residual: trick.residual, rotation: rot, airTime: air)
                result = entry
                resultTime = t
                readout = rot
                history.insert(entry, at: 0)
                if history.count > 5 { history.removeLast(history.count - 5) }
                if abs(trick.spin) >= 180 { didSpin = true }
                if abs(trick.flip) >= 360 || abs(trick.roll) >= 360 { didFlip = true }
                if trick.quality == .clean { didCatch = true }
                if haptics {
                    switch trick.quality {
                    case .clean: heavy.impactOccurred()
                    case .sketchy: medium.impactOccurred()
                    case .bail: notify.notificationOccurred(.error)
                    }
                }
            case .tossCancel:
                inToss = false
                cancelTime = t
            default:
                break
            }
        }

        // Board graphic target.
        if let live = f.tossLive {
            inToss = true
            readout = live
            displayRot = live
        } else if f.inFreefall {
            inToss = true
        } else if result != nil, t - resultTime < Self.holdTime {
            // Freeze on how the catch ended: wrapped so the board shows the leftover angle.
            displayRot = TossRotation(x: Self.wrap(readout.x), y: Self.wrap(readout.y), z: Self.wrap(readout.z))
        } else {
            let target = TossRotation(x: pitch, y: carve, z: 0)
            displayRot = TossRotation(
                x: displayRot.x + (target.x - Self.wrap(displayRot.x)) * 0.35,
                y: displayRot.y + (target.y - Self.wrap(displayRot.y)) * 0.35,
                z: displayRot.z + (target.z - Self.wrap(displayRot.z)) * 0.35
            )
        }
        if !f.inFreefall && f.tossLive == nil && result == nil { inToss = false }
        now = t
    }

    /// Wraps degrees into -180...180.
    static func wrap(_ d: Double) -> Double {
        var a = d.truncatingRemainder(dividingBy: 360)
        if a > 180 { a -= 360 }
        if a < -180 { a += 360 }
        return a
    }

    // MARK: Simulator helpers

    func debugPop() { MotionInput.shared.debugInject(.lift) }

    func debugToss(_ r: TossRotation) {
        MotionInput.shared.debugInject(.tossStart)
        MotionInput.shared.debugInject(.tossCatch(r, airTime: 0.8))
    }
}

private final class LabDisplayLinkProxy: NSObject {
    var handler: (() -> Void)?
    @objc func fire() { handler?() }
}

// MARK: - View

struct TrickLabView: View {
    @EnvironmentObject var settings: GameSettings
    @StateObject private var lab = TrickLabModel()
    let back: () -> Void

    private var showDebug: Bool { !MotionInput.shared.isAvailable }

    // Keep lines <= 26 characters.
    private let steps = [
        "1 HOLD FLAT, SCREEN UP",
        "2 FLICK UP = OLLIE",
        "3 SPIN IT FLAT = 360",
        "4 FLIP END OVER END = FLIP",
        "5 CATCH IT FLAT",
    ]

    var body: some View {
        ZStack {
            NightBackdrop()
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 8) {
                PixelText("TRICK LAB", pixel: 4, color: Palette.gold)
                    .padding(.top, 10)
                coachCard
                boardPanel
                    .frame(minHeight: 150, maxHeight: .infinity)
                resultPanel
                    .frame(height: 78)
                historyPanel
                    .frame(height: 5 * 13 + 14)
                if showDebug { debugRow }
                HStack(spacing: 10) {
                    PixelButton(title: "BACK", pixel: 3, action: back)
                    PixelButton(title: "RECENTER", pixel: 3) { lab.recenter() }
                }
                .frame(height: 52)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .onAppear {
            lab.goofy = settings.goofy
            lab.haptics = settings.haptics
            settings.seenTrickLab = true
            lab.start()
        }
        .onDisappear { lab.stop() }
    }

    // MARK: Coaching

    private var stepDone: [Bool] {
        [lab.didFlat, lab.didPop, lab.didSpin, lab.didFlip, lab.didCatch]
    }

    private var coachCard: some View {
        let done = stepDone
        let active = done.firstIndex(of: false) ?? -1
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(0..<steps.count, id: \.self) { i in
                HStack(spacing: 8) {
                    ZStack {
                        Rectangle().fill(done[i] ? Palette.aurora : Palette.steelDark)
                        Rectangle().stroke(Palette.steelLight, lineWidth: 1.5)
                    }
                    .frame(width: 11, height: 11)
                    PixelText(
                        steps[i],
                        pixel: 1.8,
                        color: done[i] ? Palette.aurora : (i == active ? Palette.gold : Palette.snow),
                        outline: nil
                    )
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SteppedRect(step: 8).fill(Palette.ink.opacity(0.85)))
    }

    // MARK: Board + tilt

    private var boardPanel: some View {
        ZStack {
            SteppedRect(step: 8).fill(Palette.ink.opacity(0.8))
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let boardH = max(60, h - 44)
                let scale = min(0.9, boardH / 210)
                let rot = lab.displayRot

                // Board, rotated like the game sees the phone.
                ZStack {
                    BoardGraphic()
                        .overlay(alignment: .top) {
                            PixelText("NOSE", pixel: 1.6, color: Palette.snow)
                                .offset(y: 16)
                        }
                }
                .scaleEffect(scale)
                .rotation3DEffect(.degrees(-rot.x), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
                .rotation3DEffect(.degrees(rot.y), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .rotationEffect(.degrees(-rot.z))
                .position(x: w / 2, y: (h - 26) / 2)

                // Live rotation numbers.
                VStack(alignment: .leading, spacing: 3) {
                    PixelText("SPIN \(Int(lab.readout.z.rounded()))", pixel: 1.8, color: Palette.ice, outline: nil)
                    PixelText("FLIP \(Int(lab.readout.x.rounded()))", pixel: 1.8, color: Palette.aurora, outline: nil)
                    PixelText("ROLL \(Int(lab.readout.y.rounded()))", pixel: 1.8, color: Palette.gold, outline: nil)
                }
                .position(x: 52, y: 30)

                popFlash
                    .position(x: w - 112, y: 40)

                // Carve bar (bottom).
                carveBar(width: w - 90)
                    .position(x: w / 2, y: h - 16)

                // Pitch bar (right).
                pitchBar(height: h - 70)
                    .position(x: w - 24, y: (h - 20) / 2 + 6)
            }
            .padding(4)
        }
    }

    private var popFlash: some View {
        let age = lab.now - lab.popTime
        let fade = max(0, 1 - age / 0.7)
        return VStack(spacing: 4) {
            PixelText("POP!", pixel: 5, color: Palette.gold)
            HStack(spacing: 2) {
                ForEach(0..<10, id: \.self) { i in
                    Rectangle()
                        .fill(Double(i) < lab.popStrength * 10 ? Palette.aurora : Palette.steelDark)
                        .frame(width: 8, height: 8)
                }
            }
        }
        .opacity(fade)
        .scaleEffect(1 + 0.25 * fade)
    }

    private func carveBar(width: CGFloat) -> some View {
        let frac = max(-1, min(1, lab.carve / 20))
        let w = max(40, width)
        return ZStack {
            Rectangle().fill(Palette.steelDark).frame(width: w, height: 8)
            Rectangle().fill(Palette.gold).frame(width: 3, height: 16)
            Rectangle()
                .fill(abs(frac) > 0.95 ? Palette.hot : Palette.aurora)
                .frame(width: 14, height: 14)
                .overlay(Rectangle().stroke(Palette.ink, lineWidth: 2))
                .offset(x: CGFloat(frac) * (w / 2 - 7))
            PixelText("L", pixel: 2, color: Palette.steelLight, outline: nil)
                .offset(x: -(w / 2 + 14))
            PixelText("R", pixel: 2, color: Palette.steelLight, outline: nil)
                .offset(x: w / 2 + 14)
        }
        .frame(width: w + 40, height: 20)
    }

    private func pitchBar(height: CGFloat) -> some View {
        // Top of the bar = TUCK (top of phone tipped away); bottom = BRAKE.
        let frac = max(-1, min(1, lab.pitch / 30))
        let h = max(40, height)
        return ZStack {
            Rectangle().fill(Palette.steelDark).frame(width: 8, height: h)
            Rectangle().fill(Palette.gold).frame(width: 16, height: 3)
            Rectangle()
                .fill(abs(frac) > 0.95 ? Palette.hot : Palette.aurora)
                .frame(width: 14, height: 14)
                .overlay(Rectangle().stroke(Palette.ink, lineWidth: 2))
                .offset(y: CGFloat(frac) * (h / 2 - 7))
            PixelText("TUCK", pixel: 1.4, color: Palette.steelLight, outline: nil)
                .offset(y: -(h / 2 + 9))
            PixelText("BRAKE", pixel: 1.4, color: Palette.steelLight, outline: nil)
                .offset(y: h / 2 + 9)
        }
        .frame(width: 46, height: h + 26)
    }

    // MARK: Result

    private func fitPixel(_ text: String, maxWidth: CGFloat, maxPixel: CGFloat) -> CGFloat {
        let n = max(1, HUDText.longestLine(text))
        let w = CGFloat(n * 6 + 1)
        return max(1.2, min(maxPixel, (maxWidth / w * 2).rounded(.down) / 2))
    }

    /// Splits long names onto two lines at the space closest to the middle.
    private func wrapName(_ s: String) -> String {
        guard s.count > 13 else { return s }
        let chars = Array(s)
        let mid = chars.count / 2
        var best: Int?
        for i in chars.indices where chars[i] == " " {
            if best == nil || abs(i - mid) < abs(best! - mid) { best = i }
        }
        guard let b = best else { return s }
        return String(chars[..<b]) + "\n" + String(chars[(b + 1)...])
    }

    private func qualityColor(_ q: LandingQuality) -> Color {
        switch q {
        case .clean: return Palette.aurora
        case .sketchy: return Palette.gold
        case .bail: return Palette.hot
        }
    }

    private func qualityLabel(_ q: LandingQuality) -> String {
        switch q {
        case .clean: return "CLEAN"
        case .sketchy: return "SKETCHY"
        case .bail: return "BAIL"
        }
    }

    private var resultPanel: some View {
        ZStack {
            SteppedRect(step: 8).fill(Palette.ink.opacity(0.85))
            if lab.inToss {
                VStack(spacing: 6) {
                    PixelText("IN THE AIR...", pixel: 3.5, color: Palette.ice)
                    PixelText("CATCH IT FLAT AND STILL", pixel: 1.8, color: Palette.snow, outline: nil)
                }
            } else if let r = lab.result {
                let name = wrapName(r.name.uppercased())
                let px = fitPixel(name, maxWidth: 330, maxPixel: 4)
                VStack(spacing: 5) {
                    PixelText(name, pixel: px, color: qualityColor(r.quality))
                    PixelText(
                        "\(qualityLabel(r.quality))  OFF BY \(Int(r.residual.rounded())) DEG",
                        pixel: 2,
                        color: qualityColor(r.quality),
                        outline: nil
                    )
                }
            } else if lab.now - lab.cancelTime < 1.5 {
                PixelText("TOO SHORT! THROW IT HIGHER", pixel: 2, color: Palette.hot)
            } else {
                VStack(spacing: 6) {
                    PixelText("FLICK + SPIN IT, CATCH IT", pixel: 2, color: Palette.snow, outline: nil)
                    PixelText("KEEP IT OVER A BED", pixel: 1.8, color: Palette.steelLight, outline: nil)
                }
            }
        }
    }

    private var historyPanel: some View {
        VStack(spacing: 3) {
            ForEach(0..<5, id: \.self) { i in
                HStack(spacing: 6) {
                    if i < lab.history.count {
                        let e = lab.history[i]
                        PixelText(e.name.uppercased(), pixel: fitPixel(e.name.uppercased(), maxWidth: 230, maxPixel: 1.8), color: Palette.snow, outline: nil)
                        Spacer(minLength: 0)
                        PixelText(qualityLabel(e.quality), pixel: 1.8, color: qualityColor(e.quality), outline: nil)
                    } else {
                        PixelText(i == 0 ? "NO TRICKS YET" : "-", pixel: 1.8, color: Palette.steelLight, outline: nil)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 10)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(SteppedRect(step: 8).fill(Palette.ink.opacity(0.7)))
    }

    // MARK: Simulator

    private var debugRow: some View {
        HStack(spacing: 8) {
            PixelButton(title: "POP", pixel: 2) { lab.debugPop() }
            PixelButton(title: "360", pixel: 2) { lab.debugToss(TossRotation(x: 0, y: 0, z: 355)) }
            PixelButton(title: "FLIP", pixel: 2) { lab.debugToss(TossRotation(x: 350, y: 0, z: 0)) }
            PixelButton(title: "SLOPPY", pixel: 2) { lab.debugToss(TossRotation(x: 0, y: 0, z: 250)) }
        }
        .frame(height: 36)
    }
}
