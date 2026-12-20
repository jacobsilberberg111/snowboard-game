import SwiftUI

struct MenuView: View {
    @EnvironmentObject var settings: GameSettings
    let go: (Screen) -> Void

    var body: some View {
        ZStack {
            NightBackdrop()

            VStack(spacing: 0) {
                Spacer().frame(height: 24)
                PixelText("PHONE\nSHRED", pixel: 9, color: Palette.gold)
                Spacer().frame(height: 14)
                PixelText("YOUR PHONE IS THE BOARD", pixel: 2.5, color: Palette.snow)
                Spacer().frame(height: 8)
                PixelText("BEST \(settings.bestScore)", pixel: 2.5, color: Palette.gold)

                Spacer()
                SpinningBoard()
                    .scaleEffect(0.8)
                    .frame(height: 165)
                Spacer()

                bottomPanel
            }
        }
    }

    private var bottomPanel: some View {
        VStack(spacing: 10) {
            PixelButton(title: "PLAY", pixel: 9) { go(.game) }
                .frame(height: 92)

            HStack(spacing: 12) {
                PixelButton(title: settings.goofy ? "GOOFY" : "REGULAR", subtitle: "STANCE", pixel: 3) {
                    settings.goofy.toggle()
                }
                PixelButton(title: "HOW TO", subtitle: "TRICKS", pixel: 3) { go(.howTo) }
            }
            .frame(height: 70)

            if !settings.seenTrickLab {
                PixelText("NEW? TRY TRICK LAB FIRST", pixel: 2, color: Palette.gold)
            }

            HStack(spacing: 12) {
                PixelButton(
                    title: "TRICK LAB",
                    subtitle: settings.seenTrickLab ? "PRACTICE" : "START HERE",
                    pixel: 3,
                    tint: settings.seenTrickLab ? Palette.steel : Palette.hot.opacity(0.7)
                ) {
                    settings.seenTrickLab = true
                    go(.trickLab)
                }
                PixelButton(title: "SETTINGS", pixel: 3) { go(.settings) }
            }
            .frame(height: 70)
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .padding(.bottom, 26)
        .background(
            SteppedRect(step: 14)
                .fill(Palette.panel)
                .overlay(SteppedRect(step: 14).stroke(Palette.steelLight, lineWidth: 4))
                .ignoresSafeArea(edges: .bottom)
        )
        .padding(.horizontal, 6)
    }
}

/// A chunky board graphic slowly spinning, like it's waiting to be flicked.
struct SpinningBoard: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            BoardGraphic()
                .rotation3DEffect(.degrees(t * 70), axis: (x: 0, y: 1, z: 0.15), perspective: 0.4)
                .rotationEffect(.degrees(12 + sin(t * 1.3) * 4))
                .offset(y: sin(t * 2) * 6)
        }
    }
}

struct BoardGraphic: View {
    var body: some View {
        ZStack {
            Capsule().fill(Palette.ink)
            Capsule().fill(Palette.hot).padding(5)
            Capsule().fill(Palette.gold).frame(width: 12).padding(.vertical, 44)
            VStack {
                Rectangle().fill(Palette.ink).frame(width: 46, height: 10)
                Spacer()
                Rectangle().fill(Palette.ink).frame(width: 46, height: 10)
            }
            .padding(.vertical, 58)
        }
        .frame(width: 66, height: 210)
    }
}
