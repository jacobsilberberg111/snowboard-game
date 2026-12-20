import SwiftUI

struct MenuView: View {
    @EnvironmentObject var settings: GameSettings
    let go: (Screen) -> Void

    var body: some View {
        ZStack {
            NightBackdrop()

            VStack(spacing: 0) {
                Spacer().frame(height: 40)
                PixelText("PHONE\nSHRED", pixel: 9, color: Palette.gold)
                Spacer().frame(height: 14)
                PixelText("YOUR PHONE IS THE BOARD", pixel: 2.5, color: Palette.snow)

                Spacer()
                SpinningBoard()
                    .frame(height: 210)
                Spacer()

                bottomPanel
            }
        }
    }

    private var bottomPanel: some View {
        VStack(spacing: 12) {
            PixelButton(title: "PLAY", pixel: 9) { go(.game) }
                .frame(height: 104)

            HStack(spacing: 12) {
                PixelButton(title: settings.goofy ? "GOOFY" : "REGULAR", subtitle: "STANCE", pixel: 3) {
                    settings.goofy.toggle()
                }
                PixelButton(title: "HOW TO", subtitle: "TRICKS", pixel: 3) { go(.howTo) }
            }
            .frame(height: 70)

            HStack(spacing: 12) {
                PixelButton(title: "SETTINGS", pixel: 3) { go(.settings) }
                ZStack {
                    SteppedRect(step: 6).fill(Palette.steelDark.opacity(0.85))
                    VStack(spacing: 6) {
                        PixelText("BEST", pixel: 2, color: Palette.steelLight, outline: nil)
                        PixelText("\(settings.bestScore)", pixel: 3.5, color: Palette.gold, outline: nil)
                    }
                }
            }
            .frame(height: 56)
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
