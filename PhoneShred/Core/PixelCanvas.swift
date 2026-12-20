import Foundation

struct RGB: Equatable {
    var r: UInt8
    var g: UInt8
    var b: UInt8

    init(_ r: UInt8, _ g: UInt8, _ b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    func mix(_ o: RGB, _ t: Double) -> RGB {
        let t = clamp(t, 0, 1)
        func m(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8(clamp(Double(a) + (Double(b) - Double(a)) * t, 0, 255)) }
        return RGB(m(r, o.r), m(g, o.g), m(b, o.b))
    }

    var floats: (Double, Double, Double) { (Double(r) / 255, Double(g) / 255, Double(b) / 255) }
}

/// A tiny software canvas for chunky dithered pixel art. Pure Swift so it can be
/// unit-tested anywhere; the app turns it into a CGImage.
final class PixelCanvas {
    let width: Int
    let height: Int
    /// RGBA bytes, row-major.
    private(set) var pixels: [UInt8]

    static let bayer: [Double] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5].map { ($0 + 0.5) / 16 }

    init(width: Int, height: Int, fill: RGB = RGB(0, 0, 0)) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[i * 4] = fill.r
            pixels[i * 4 + 1] = fill.g
            pixels[i * 4 + 2] = fill.b
        }
    }

    @inline(__always) static func threshold(_ x: Int, _ y: Int) -> Double {
        bayer[(y & 3) * 4 + (x & 3)]
    }

    func set(_ x: Int, _ y: Int, _ c: RGB) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        let i = (y * width + x) * 4
        pixels[i] = c.r
        pixels[i + 1] = c.g
        pixels[i + 2] = c.b
        pixels[i + 3] = 255
    }

    func get(_ x: Int, _ y: Int) -> RGB {
        let cx = min(max(x, 0), width - 1), cy = min(max(y, 0), height - 1)
        let i = (cy * width + cx) * 4
        return RGB(pixels[i], pixels[i + 1], pixels[i + 2])
    }

    /// Ordered-dither between what's there and `c` with coverage `t` (0...1).
    func dither(_ x: Int, _ y: Int, _ c: RGB, _ t: Double) {
        if t > Self.threshold(x, y) { set(x, y, c) }
    }

    /// Smooth blend (no dither), for soft glows.
    func blend(_ x: Int, _ y: Int, _ c: RGB, _ t: Double) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        set(x, y, get(x, y).mix(c, t))
    }

    func fillRect(_ x0: Int, _ y0: Int, _ w: Int, _ h: Int, _ c: RGB) {
        for y in y0..<(y0 + h) { for x in x0..<(x0 + w) { set(x, y, c) } }
    }

    func fillCircle(_ cx: Double, _ cy: Double, _ r: Double, _ c: RGB, coverage: Double = 1) {
        let x0 = Int((cx - r).rounded(.down)), x1 = Int((cx + r).rounded(.up))
        let y0 = Int((cy - r).rounded(.down)), y1 = Int((cy + r).rounded(.up))
        for y in y0...y1 {
            for x in x0...x1 {
                let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
                if dx * dx + dy * dy <= r * r {
                    if coverage >= 1 { set(x, y, c) } else { dither(x, y, c, coverage) }
                }
            }
        }
    }

    /// Vertical gradient through color stops, ordered-dithered between bands.
    func verticalGradient(y0: Int, y1: Int, stops: [RGB], bands: Int = 10) {
        guard y1 > y0, stops.count >= 2 else { return }
        for y in y0..<y1 {
            let t = Double(y - y0) / Double(max(1, y1 - y0 - 1))
            let pos = t * Double(stops.count - 1)
            let i = min(Int(pos), stops.count - 2)
            let local = pos - Double(i)
            // Quantize to bands then dither between neighbouring bands.
            let bandPos = local * Double(bands)
            let band = Int(bandPos)
            let frac = bandPos - Double(band)
            let ca = stops[i].mix(stops[i + 1], Double(band) / Double(bands))
            let cb = stops[i].mix(stops[i + 1], Double(band + 1) / Double(bands))
            for x in 0..<width {
                set(x, y, frac > Self.threshold(x, y) ? cb : ca)
            }
        }
    }

    /// Binary PPM, handy for previews on any platform.
    func ppm() -> Data {
        var d = Data("P6\n\(width) \(height)\n255\n".utf8)
        d.reserveCapacity(width * height * 3 + 20)
        for i in 0..<(width * height) {
            d.append(pixels[i * 4])
            d.append(pixels[i * 4 + 1])
            d.append(pixels[i * 4 + 2])
        }
        return d
    }
}
