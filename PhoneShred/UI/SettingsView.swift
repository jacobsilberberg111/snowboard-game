import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: GameSettings
    let back: () -> Void

    var body: some View {
        ZStack {
            NightBackdrop()
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 10) {
                PixelText("SETTINGS", pixel: 5, color: Palette.gold)
                    .padding(.top, 24)
                    .padding(.bottom, 8)

                row("STANCE", settings.goofy ? "GOOFY" : "REGULAR") { settings.goofy.toggle() }
                row("STEERING", settings.sensitivity.label) {
                    settings.sensitivity = Sensitivity(rawValue: (settings.sensitivity.rawValue + 1) % Sensitivity.allCases.count) ?? .medium
                }
                row("INVERT STEER", settings.invertSteer ? "ON" : "OFF") { settings.invertSteer.toggle() }
                row("PIXELS", settings.pixelSize.label) {
                    settings.pixelSize = PixelSize(rawValue: (settings.pixelSize.rawValue + 1) % PixelSize.allCases.count) ?? .classic
                }
                row("FLIP RAIL VIEW", settings.flipHorizonLock ? "ON" : "OFF") { settings.flipHorizonLock.toggle() }
                row("HAPTICS", settings.haptics ? "ON" : "OFF") { settings.haptics.toggle() }
                row("SOUND", settings.sound ? "ON" : "OFF") { settings.sound.toggle() }

                PixelText("FLIP RAIL VIEW: TURN ON IF\nTHE VIEW TWISTS THE WRONG\nWAY ON BOARDSLIDES", pixel: 2, color: Palette.steelLight, outline: nil)
                    .padding(.top, 6)

                Spacer()
                PixelButton(title: "BACK", pixel: 4, action: back)
                    .frame(height: 64)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 20)
        }
    }

    private func row(_ label: String, _ value: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            ZStack(alignment: .leading) {
                SteppedRect(step: 6).fill(Palette.ink.opacity(0.85))
                PixelText(label, pixel: 2.2, color: Palette.snow, outline: nil)
                    .padding(.leading, 14)
            }
            PixelButton(title: value, pixel: 3, action: action)
                .frame(width: 140)
        }
        .frame(height: 50)
    }
}
