import SwiftUI

/// On-screen stand-ins for the motion sensors, shown only when there is no
/// device motion (the Simulator).
struct DebugControls: View {
    @State private var roll: Double = 0

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                PixelText("DEBUG", pixel: 2, color: Palette.hot)
                Spacer(minLength: 0)
                PixelText("STEER \(Int(roll.rounded()))", pixel: 2, color: Palette.snow)
            }

            Slider(
                value: Binding(
                    get: { roll },
                    set: { newValue in
                        roll = newValue
                        MotionInput.shared.debugSetTilt(roll: newValue)
                    }
                ),
                in: -25...25
            )
            .tint(Palette.ice)

            HStack(spacing: 6) {
                debugButton("OLLIE") {
                    MotionInput.shared.debugInject(.lift)
                }
                debugButton("SLIDE") {
                    MotionInput.shared.debugInject(.lift)
                    MotionInput.shared.debugAddYaw(90)
                }
                debugButton("360") {
                    toss(TossRotation(z: 360))
                }
            }
            HStack(spacing: 6) {
                debugButton("BACKFLIP") {
                    toss(TossRotation(x: 360))
                }
                debugButton("CORK") {
                    toss(TossRotation(y: 360, z: 540))
                }
            }
        }
        .padding(10)
        .background(SteppedRect(step: 8).fill(Palette.night.opacity(0.85)))
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }

    private func debugButton(_ title: String, action: @escaping () -> Void) -> some View {
        PixelButton(title: title, pixel: 2, action: action)
            .frame(height: 38)
    }

    private func toss(_ rotation: TossRotation) {
        MotionInput.shared.debugInject(.tossStart)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            MotionInput.shared.debugInject(.tossCatch(rotation, airTime: 0.5))
        }
    }
}
