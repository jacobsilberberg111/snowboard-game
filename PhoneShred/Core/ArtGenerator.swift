import Foundation

/// Procedural pixel art: night sky, moon, aurora, mountains, snowy pines.
/// Everything is drawn from code (no image assets), seeded so it's stable.
enum ArtGenerator {
    // Shared palette
    static let skyTop = RGB(7, 9, 30)
    static let skyMid = RGB(18, 34, 92)
    static let skyLow = RGB(44, 78, 160)
    static let horizon = RGB(80, 104, 172)
    static let fog = RGB(84, 108, 176)
    static let star = RGB(235, 238, 255)
    static let starWarm = RGB(255, 236, 190)
    static let moon = RGB(242, 236, 206)
    static let moonDark = RGB(205, 196, 160)
    static let aurora = RGB(80, 232, 172)
    static let auroraEdge = RGB(60, 150, 160)
    static let mountainLit = RGB(150, 166, 220)
    static let mountainShade = RGB(92, 104, 168)
    static let mountainSnow = RGB(222, 230, 255)
    static let snowLight = RGB(238, 243, 255)
    static let snowMid = RGB(206, 216, 246)
    static let snowShade = RGB(164, 180, 230)
    static let pine = RGB(26, 84, 66)
    static let pineDark = RGB(14, 54, 50)
    static let trunk = RGB(74, 46, 42)

    // MARK: Menu background (portrait)

    static func menuBackground(width w: Int = 180, height h: Int = 390) -> PixelCanvas {
        let c = PixelCanvas(width: w, height: h)
        var rng = SeededRandom(seed: 2026)
        let horizonY = Int(Double(h) * 0.60)

        c.verticalGradient(y0: 0, y1: horizonY + 30, stops: [skyTop, skyMid, skyLow, horizon], bands: 8)
        drawStars(c, rng: &rng, maxY: Int(Double(h) * 0.5), count: w * h / 260)
        drawMoon(c, cx: Double(w) * 0.2, cy: Double(h) * 0.27, r: 13)
        drawAurora(c, xStart: Int(Double(w) * 0.30), xEnd: w, baseY: Double(h) * 0.27, amp: 12, thickness: 15, seed: 1.3)

        // Mountains
        drawMountains(c, horizonY: Double(horizonY) + 12, peaks: [
            (Double(w) * 0.05, Double(h) * 0.46),
            (Double(w) * 0.30, Double(h) * 0.42),
            (Double(w) * 0.62, Double(h) * 0.47),
            (Double(w) * 0.88, Double(h) * 0.40),
        ], slope: 1.15)

        // Snow hills (two layers)
        drawHills(c, top: { x in Double(horizonY) + 8 + sin(Double(x) * 0.045) * 6 + sin(Double(x) * 0.017 + 1) * 5 },
                  colors: [snowMid, snowLight])
        drawHills(c, top: { x in Double(h) * 0.74 + sin(Double(x) * 0.03 + 2) * 9 },
                  colors: [snowLight, snowMid, snowShade])

        // Trees: far (small) to near (big)
        for _ in 0..<9 {
            let x = rng.range(0, Double(w))
            drawPine(c, cx: x, baseY: Double(horizonY) + rng.range(10, 22), height: rng.range(14, 22))
        }
        for x in [Double(w) * 0.06, Double(w) * 0.94, Double(w) * 0.80] {
            drawPine(c, cx: x, baseY: Double(h) * 0.80 + rng.range(-6, 6), height: rng.range(40, 54))
        }
        drawPine(c, cx: Double(w) * 0.22, baseY: Double(h) * 0.97, height: 70)
        drawPine(c, cx: Double(w) * 0.92, baseY: Double(h) * 1.02, height: 64)
        return c
    }

    // MARK: Equirectangular sky for the 3D scene

    static func skyPanorama(width w: Int = 1024, height h: Int = 512) -> PixelCanvas {
        let c = PixelCanvas(width: w, height: h, fill: fog)
        var rng = SeededRandom(seed: 77)
        let horizonY = h / 2

        c.verticalGradient(y0: 0, y1: horizonY, stops: [skyTop, skyTop, skyMid, skyLow, horizon], bands: 8)
        drawStars(c, rng: &rng, maxY: Int(Double(h) * 0.42), count: w * h / 500)
        // Moon and aurora appear twice around the panorama so you see them whichever way you face.
        for k in 0..<2 {
            let off = Double(k) * Double(w) / 2
            drawMoon(c, cx: off + Double(w) * 0.12, cy: Double(h) * 0.30, r: 12)
            drawAurora(c, xStart: Int(off + Double(w) * 0.20), xEnd: Int(off + Double(w) * 0.46),
                       baseY: Double(h) * 0.26, amp: 16, thickness: 10, seed: 0.4 + Double(k))
        }
        var peaks: [(Double, Double)] = []
        var x = 0.0
        while x < Double(w) + 40 {
            peaks.append((x, Double(horizonY) - rng.range(14, 46)))
            x += rng.range(30, 70)
        }
        drawMountains(c, horizonY: Double(horizonY) + 2, peaks: peaks, slope: 0.9)
        // Haze band so the mountains melt into the fog at the horizon.
        for y in (horizonY - 14)..<(horizonY + 4) {
            let t = Double(y - (horizonY - 14)) / 18
            for x in 0..<w { c.dither(x, y, fog, t) }
        }
        return c
    }

    // MARK: Pieces

    static func drawStars(_ c: PixelCanvas, rng: inout SeededRandom, maxY: Int, count: Int) {
        for _ in 0..<count {
            let x = Int(rng.range(0, Double(c.width)))
            let y = Int(pow(rng.unit(), 1.4) * Double(maxY))
            let col = rng.unit() < 0.2 ? starWarm : star
            c.blend(x, y, col, rng.range(0.4, 1))
        }
        // A few big sparkles.
        for _ in 0..<max(3, count / 40) {
            let x = Int(rng.range(0, Double(c.width)))
            let y = Int(rng.range(0, Double(maxY) * 0.8))
            c.set(x, y, star)
            for d in 1...2 {
                let t = d == 1 ? 0.9 : 0.45
                c.blend(x + d, y, star, t)
                c.blend(x - d, y, star, t)
                c.blend(x, y + d, star, t)
                c.blend(x, y - d, star, t)
            }
        }
    }

    static func drawMoon(_ c: PixelCanvas, cx: Double, cy: Double, r: Double) {
        // Dithered halo rings.
        for (rr, t) in [(r * 2.6, 0.18), (r * 2.0, 0.28), (r * 1.5, 0.4)] {
            let x0 = Int(cx - rr), x1 = Int(cx + rr), y0 = Int(cy - rr), y1 = Int(cy + rr)
            for y in y0...y1 {
                for x in x0...x1 {
                    let dx = Double(x) - cx, dy = Double(y) - cy
                    if dx * dx + dy * dy <= rr * rr {
                        c.dither(x, y, horizon, t)
                    }
                }
            }
        }
        c.fillCircle(cx, cy, r, moon)
        // Craters + a little shading on the lower right.
        c.fillCircle(cx - r * 0.35, cy - r * 0.2, r * 0.22, moonDark)
        c.fillCircle(cx + r * 0.3, cy + r * 0.25, r * 0.28, moonDark)
        c.fillCircle(cx + r * 0.1, cy - r * 0.5, r * 0.12, moonDark)
        let x0 = Int(cx - r), x1 = Int(cx + r), y0 = Int(cy - r), y1 = Int(cy + r)
        for y in y0...y1 {
            for x in x0...x1 {
                let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
                let d = sqrt(dx * dx + dy * dy)
                if d <= r && d > r * 0.72 && dx + dy > 0 {
                    c.dither(x, y, moonDark, 0.55)
                }
            }
        }
    }

    static func drawAurora(_ c: PixelCanvas, xStart: Int, xEnd: Int, baseY: Double, amp: Double, thickness: Double, seed: Double) {
        guard xEnd > xStart else { return }
        for x in xStart..<xEnd {
            let fx = Double(x)
            let center = baseY + sin(fx * 0.045 + seed) * amp + sin(fx * 0.013 + seed * 2) * amp * 0.6
            let fadeIn = clamp(Double(x - xStart) / 25, 0, 1) * clamp(Double(xEnd - x) / 25, 0, 1)
            let pulse = 0.55 + 0.45 * sin(fx * 0.09 + seed * 3)
            let thick = thickness * (0.7 + 0.5 * sin(fx * 0.03 + seed))
            for dy in Int(-thick * 2)...Int(thick) {
                // Long soft tail upward, sharper bottom edge, like curtains.
                let d = Double(dy)
                let falloff = d < 0 ? 1 - (-d / (thick * 2)) : 1 - d / thick
                let t = clamp(falloff * 1.25, 0, 1) * pulse * fadeIn
                let col = d > thick * 0.5 ? auroraEdge : aurora
                c.dither(x, Int(center + d), col, t)
            }
        }
    }

    static func drawMountains(_ c: PixelCanvas, horizonY: Double, peaks: [(Double, Double)], slope: Double) {
        for x in 0..<c.width {
            let fx = Double(x)
            var top = horizonY
            var nearest = peaks.first ?? (0, 0)
            for p in peaks {
                let t = p.1 + abs(fx - p.0) * slope
                if t < top { top = t; nearest = p }
            }
            guard top < horizonY else { continue }
            let peakHeight = horizonY - nearest.1
            let lit = fx < nearest.0
            for y in Int(top)..<Int(horizonY) {
                let depth = (Double(y) - nearest.1) / max(peakHeight, 1)
                var col = lit ? mountainLit : mountainShade
                // Jagged snow line instead of a flat stripe.
                let snowLine = 0.30 + 0.07 * sin(fx * 0.9 + nearest.0) + 0.05 * sin(fx * 2.3)
                if depth < snowLine {
                    col = lit ? mountainSnow : mountainSnow.mix(mountainShade, 0.35)
                } else if depth < snowLine + 0.08 {
                    if 0.5 > PixelCanvas.threshold(x, y) { col = lit ? mountainSnow : mountainShade.mix(mountainSnow, 0.4) }
                }
                // Fade to haze near the base.
                let haze = clamp((depth - 0.6) / 0.4, 0, 1)
                c.set(x, y, col)
                c.dither(x, y, horizon, haze * 0.8)
            }
        }
    }

    static func drawHills(_ c: PixelCanvas, top: (Int) -> Double, colors: [RGB]) {
        for x in 0..<c.width {
            let t0 = top(x)
            let y0 = max(0, Int(t0))
            guard y0 < c.height else { continue }
            for y in y0..<c.height {
                let depth = Double(y) - t0
                // Bright crest, then dithered shading bands.
                let idx: Int
                if depth < 2 {
                    idx = 0
                } else {
                    let band = Int(depth / 14) % colors.count
                    let frac = (depth.truncatingRemainder(dividingBy: 14)) / 14
                    idx = frac > 0.75 && frac - 0.75 > PixelCanvas.threshold(x, y) * 0.25 ? (band + 1) % colors.count : band
                }
                c.set(x, y, colors[idx])
            }
        }
    }

    static func drawPine(_ c: PixelCanvas, cx: Double, baseY: Double, height: Double) {
        let trunkH = height * 0.14
        c.fillRect(Int(cx) - max(1, Int(height * 0.04)), Int(baseY - trunkH), max(2, Int(height * 0.08)), Int(trunkH) + 1, trunk)
        let tiers = height > 30 ? 4 : 3
        for i in 0..<tiers {
            let fi = Double(i)
            let bottom = baseY - trunkH - fi * height * (0.78 / Double(tiers))
            let th = height * 0.36
            let halfW = height * 0.34 * (1 - fi * 0.2)
            let top = bottom - th
            for y in Int(top)..<Int(bottom) {
                let f = (Double(y) - top) / th
                let half = halfW * f
                let x0 = Int(cx - half), x1 = Int(cx + half)
                guard x1 >= x0 else { continue }
                for x in x0...x1 {
                    let rightSide = Double(x) > cx + half * 0.2
                    var col = rightSide ? pineDark : pine
                    // Snow on the upper slopes of each tier.
                    let edgeDist = min(Double(x) - (cx - half), (cx + half) - Double(x))
                    if f < 0.35 || edgeDist < 1.2 && !rightSide { col = snowLight }
                    else if edgeDist < 1.2 { col = snowShade }
                    c.set(x, y, col)
                }
            }
            // Clumpy snow line under each tier.
            let by = Int(bottom) - 1
            var x = Int(cx - halfW)
            while x <= Int(cx + halfW) {
                c.set(x, by, snowMid)
                x += 2
            }
        }
    }

    /// 4x4 white pixel for snow particles.
    static func snowflake() -> PixelCanvas {
        PixelCanvas(width: 4, height: 4, fill: RGB(255, 255, 255))
    }

    /// 64x64 app icon art: moon, mountains, a board mid-spin.
    static func icon() -> PixelCanvas {
        let s = 64
        let c = PixelCanvas(width: s, height: s)
        var rng = SeededRandom(seed: 9)
        c.verticalGradient(y0: 0, y1: 44, stops: [skyTop, skyMid, skyLow], bands: 5)
        drawStars(c, rng: &rng, maxY: 30, count: 26)
        drawMoon(c, cx: 15, cy: 14, r: 6)
        drawAurora(c, xStart: 22, xEnd: 64, baseY: 15, amp: 4, thickness: 4, seed: 2)
        drawMountains(c, horizonY: 46, peaks: [(10, 30), (34, 24), (58, 31)], slope: 1.1)
        drawHills(c, top: { x in 44 + sin(Double(x) * 0.12) * 2 }, colors: [snowLight, snowMid])
        drawPine(c, cx: 6, baseY: 60, height: 20)
        drawPine(c, cx: 58, baseY: 62, height: 22)
        // Board, tilted, mid-trick.
        let boardColor = RGB(255, 106, 76)
        let boardEdge = RGB(20, 24, 56)
        let angle = -0.52
        let ca = cos(angle), sa = sin(angle)
        for y in 10..<58 {
            for x in 6..<58 {
                let dx = Double(x) + 0.5 - 32, dy = Double(y) + 0.5 - 34
                let u = dx * ca + dy * sa      // along the board
                let v = -dx * sa + dy * ca     // across
                let halfLen = 17.0, halfW = 4.2
                let endU = max(0, abs(u) - (halfLen - halfW))
                let d = sqrt(endU * endU + v * v)
                if d <= halfW + 1.2 {
                    var col = d > halfW ? boardEdge : boardColor
                    if d <= halfW && abs(v) < 1 && abs(u) < 9 { col = RGB(255, 214, 120) }
                    c.set(x, y, col)
                }
            }
        }
        return c
    }
}
