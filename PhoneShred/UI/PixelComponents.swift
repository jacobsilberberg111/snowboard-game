import SwiftUI
import UIKit

extension PixelCanvas {
    func cgImage() -> CGImage? {
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    func uiImage() -> UIImage {
        guard let cg = cgImage() else { return UIImage() }
        return UIImage(cgImage: cg)
    }
}

/// Generated once and reused.
enum PixelImages {
    static let menuBackground = ArtGenerator.menuBackground().uiImage()
    static let sky = ArtGenerator.skyPanorama().uiImage()
    static let snowflake = ArtGenerator.snowflake().uiImage()
}

/// Rectangle with stepped "pixel" corners.
struct SteppedRect: Shape {
    var step: CGFloat = 6

    func path(in r: CGRect) -> Path {
        let s = min(step, r.width / 4, r.height / 4)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + s, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - s, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - s, y: r.minY + s))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + s))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - s))
        p.addLine(to: CGPoint(x: r.maxX - s, y: r.maxY - s))
        p.addLine(to: CGPoint(x: r.maxX - s, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + s, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + s, y: r.maxY - s))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - s))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + s))
        p.addLine(to: CGPoint(x: r.minX + s, y: r.minY + s))
        p.closeSubpath()
        return p
    }
}

/// Brushed-metal plate with a bevel and a glossy streak.
struct MetalPlate: View {
    var tint: Color = Palette.steel
    var step: CGFloat = 8

    var body: some View {
        ZStack {
            SteppedRect(step: step).fill(Palette.steelDark)
            SteppedRect(step: step).fill(Palette.steelLight).padding(3)
            SteppedRect(step: step - 2).fill(tint).padding(7)
            GeometryReader { geo in
                Path { p in
                    let w = geo.size.width, h = geo.size.height
                    p.move(to: CGPoint(x: w * 0.12, y: 0))
                    p.addLine(to: CGPoint(x: w * 0.22, y: 0))
                    p.addLine(to: CGPoint(x: w * 0.10, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                    p.move(to: CGPoint(x: w * 0.26, y: 0))
                    p.addLine(to: CGPoint(x: w * 0.30, y: 0))
                    p.addLine(to: CGPoint(x: w * 0.18, y: h))
                    p.addLine(to: CGPoint(x: w * 0.14, y: h))
                    p.closeSubpath()
                }
                .fill(Color.white.opacity(0.16))
            }
            .padding(7)
            .clipShape(InsetSteppedRect(step: step - 2, inset: 7))
        }
    }
}

struct InsetSteppedRect: Shape {
    var step: CGFloat
    var inset: CGFloat

    func path(in rect: CGRect) -> Path {
        SteppedRect(step: step).path(in: rect.insetBy(dx: inset, dy: inset))
    }
}

struct PixelButton: View {
    let title: String
    var subtitle: String? = nil
    var pixel: CGFloat = 4
    var tint: Color = Palette.steel
    let action: () -> Void

    var body: some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        }) {
            ZStack {
                MetalPlate(tint: tint)
                VStack(spacing: pixel * 1.5) {
                    PixelText(title, pixel: pixel, color: Palette.snow, outline: Palette.steelDark)
                    if let subtitle {
                        PixelText(subtitle, pixel: max(2, pixel * 0.45), color: Palette.steelLight, outline: nil)
                    }
                }
            }
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

/// The pixel-art night backdrop with falling pixel snow.
struct NightBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Image(uiImage: PixelImages.menuBackground)
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                PixelSnowfall()
            }
        }
        .ignoresSafeArea()
    }
}

struct PixelSnowfall: View {
    private struct Flake {
        var x: Double
        var speed: Double
        var size: Double
        var phase: Double
    }

    private let flakes: [Flake] = {
        var rng = SeededRandom(seed: 5)
        return (0..<70).map { _ in
            Flake(x: rng.unit(), speed: rng.range(0.03, 0.09), size: rng.unit() < 0.2 ? 6 : 3, phase: rng.unit())
        }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { timeline in
            Canvas { ctx, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                for f in flakes {
                    let y = CGFloat((f.phase + t * f.speed).truncatingRemainder(dividingBy: 1)) * size.height
                    let x = CGFloat(f.x + sin(t * 0.6 + f.phase * 10) * 0.01) * size.width
                    let s = CGFloat(f.size)
                    let r = CGRect(x: (x / 3).rounded() * 3, y: (y / 3).rounded() * 3, width: s, height: s)
                    ctx.fill(Path(r), with: .color(.white.opacity(0.85)))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
