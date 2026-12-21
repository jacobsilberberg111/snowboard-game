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

    // MARK: In-game atmosphere (shared by the renderer and Tools/preview)

    /// Sun, sky and fog for the 3D park: a crisp late-afternoon light, warm sun
    /// from behind-left of a rider heading downhill, cool blue-violet shadows,
    /// haze that melts the far park into the sky's horizon.
    struct Atmosphere {
        /// World space (y up, downhill = -z), pointing at the sun.
        var sunDirection: Vec3
        /// Light colours for dynamic (SceneKit-lit) objects: rider, effects.
        var sunLight: RGB
        var ambientLight: RGB
        /// Baked park lighting: what the sun adds, sky fill (facing up) and
        /// bounce fill (facing down), multiplied with each surface's albedo.
        var sunBake: (Double, Double, Double)
        var skyFill: (Double, Double, Double)
        var bounceFill: (Double, Double, Double)
        var fog: RGB
        var fogStart: Double
        var fogEnd: Double
        var zFar: Double
        // Sky gradient (zenith -> horizon) and the warm glow low on the horizon.
        var skyZenith: RGB
        var skyHigh: RGB
        var skyLow: RGB
        var horizonHaze: RGB
        var sunGlow: RGB
        var sunDisk: RGB
    }

    static let atmosphere: Atmosphere = {
        let elev = 38.0 * Double.pi / 180
        let az = (-0.72, 0.69)      // horizontal (x, z): left and behind a downhill rider
        let hl = (az.0 * az.0 + az.1 * az.1).squareRoot()
        let dir = Vec3(az.0 / hl * cos(elev), sin(elev), az.1 / hl * cos(elev))
        return Atmosphere(
            sunDirection: dir,
            sunLight: RGB(255, 236, 214), ambientLight: RGB(118, 132, 178),
            sunBake: (0.44, 0.33, 0.06), skyFill: (0.57, 0.65, 0.88), bounceFill: (0.52, 0.54, 0.70),
            fog: RGB(206, 216, 238), fogStart: 70, fogEnd: 300, zFar: 340,
            skyZenith: RGB(34, 74, 166), skyHigh: RGB(70, 124, 208), skyLow: RGB(148, 186, 234),
            horizonHaze: RGB(203, 214, 238), sunGlow: RGB(255, 222, 186), sunDisk: RGB(255, 250, 230))
    }()

    // MARK: Equirectangular sky for the 3D scene

    /// Panorama convention (2:1): u = 0.5 is straight ahead down the hill
    /// (world -z), u = 0.25 is world -x, v = 0.5 the horizon.
    static func skyPanorama(width w: Int = 1024, height h: Int = 512) -> PixelCanvas {
        let a = atmosphere
        let c = PixelCanvas(width: w, height: h, fill: a.horizonHaze)
        var rng = SeededRandom(seed: 77)
        let horizonY = h / 2
        let sun = a.sunDirection
        let sunU = 0.5 + atan2(sun.x, -sun.z) / (2 * Double.pi)
        let sunV = 0.5 - asin(sun.y) / Double.pi
        func du(_ x: Int, _ u: Double) -> Double {
            var d = abs(Double(x) / Double(w) - u)
            if d > 0.5 { d = 1 - d }
            return d
        }

        // Gradient: deep blue zenith to pale haze, banded + dithered.
        c.verticalGradient(y0: 0, y1: horizonY, stops: [a.skyZenith, a.skyHigh, a.skyLow, a.horizonHaze], bands: 7)
        // Warm glow toward the sun (wide, soft) and a thin warm band on the horizon
        // all round: quantised to a few steps, dithered only between neighbours.
        for y in Int(Double(h) * 0.08)..<horizonY {
            let fy = Double(y) / Double(h)
            for x in 0..<w {
                let d = du(x, sunU)
                let dv = fy - sunV
                let glow = max(0, 1 - (d * d * 22 + dv * dv * 26)) * 0.7
                let band = max(0, 1 - (0.5 - fy) * 7) * 0.4
                let t = min(0.8, glow + band) * 6
                guard t > 0.05 else { continue }
                let step = t.rounded(.down)
                let q = (t - step) > PixelCanvas.threshold(x, y) ? step + 1 : step
                if q > 0 { c.set(x, y, c.get(x, y).mix(a.sunGlow, q / 6)) }
            }
        }
        // A daytime moon, faint, on the far side of the sky.
        drawDayMoon(c, cx: Double(w) * ((sunU + 0.42).truncatingRemainder(dividingBy: 1)), cy: Double(h) * 0.2, r: 7)
        // Sun: halo rings and a pixel disk.
        let sx = sunU * Double(w), sy = sunV * Double(h)
        for (rr, t) in [(26.0, 0.22), (17.0, 0.38), (11.0, 0.6)] {
            c.fillCircle(sx, sy, rr, a.sunGlow, coverage: t)
            c.fillCircle(sx + Double(w), sy, rr, a.sunGlow, coverage: t)
            c.fillCircle(sx - Double(w), sy, rr, a.sunGlow, coverage: t)
        }
        c.fillCircle(sx, sy, 6.5, a.sunDisk)

        // Clouds: long flat streaks, warm tops, lavender bellies.
        for _ in 0..<16 {
            let cx = rng.range(0, Double(w)), cy = rng.range(Double(h) * 0.18, Double(h) * 0.44)
            let len = rng.range(40, 130), th = rng.range(3, 7)
            drawCloud(c, cx: cx, cy: cy, length: len, thickness: th, seed: rng.unit() * 10,
                      lit: RGB(255, 246, 236), shade: RGB(190, 196, 230), sunU: sunU)
        }

        // Three ridges of mountains: far and hazy, then nearer and bluer, then a
        // forested foothill line right on the horizon.
        let ranges: [(base: Double, lo: Double, hi: Double, step: (Double, Double), haze: Double, snow: Double, slope: Double)] = [
            (Double(horizonY) + 1, 14, 34, (40, 90), 0.62, 0.55, 0.62),
            (Double(horizonY) + 2, 6, 18, (26, 60), 0.34, 0.4, 0.7),
        ]
        for r in ranges {
            var peaks: [(Double, Double)] = []
            var x = -30.0
            while x < Double(w) + 60 {
                peaks.append((x, r.base - rng.range(r.lo, r.hi)))
                x += rng.range(r.step.0, r.step.1)
            }
            drawRange(c, base: r.base, peaks: peaks, slope: r.slope, haze: r.haze, snowFrac: r.snow, sunU: sunU, a: a)
        }
        drawFoothills(c, base: Double(horizonY) + 3, rng: &rng, a: a)
        // Haze band so everything melts into the fog right at the horizon.
        for y in (horizonY - 6)..<(horizonY + 3) {
            let t = Double(y - (horizonY - 6)) / 9
            for x in 0..<w { c.dither(x, y, a.horizonHaze, t * 0.9) }
        }
        return c
    }

    static func drawDayMoon(_ c: PixelCanvas, cx: Double, cy: Double, r: Double) {
        c.fillCircle(cx, cy, r, RGB(214, 226, 248), coverage: 0.7)
        c.fillCircle(cx - r * 0.3, cy - r * 0.2, r * 0.25, RGB(190, 206, 240), coverage: 0.6)
    }

    static func drawCloud(_ c: PixelCanvas, cx: Double, cy: Double, length: Double, thickness: Double, seed: Double,
                          lit: RGB, shade: RGB, sunU: Double) {
        let x0 = Int(cx - length / 2), x1 = Int(cx + length / 2)
        let towardSun = (sunU * Double(c.width) - cx) > 0
        for xi in x0...x1 {
            let f = (Double(xi) - cx) / (length / 2)
            let env = max(0, 1 - f * f)
            let top = thickness * env * (0.75 + 0.25 * sin(Double(xi) * 0.21 + seed))
            guard top > 0.6 else { continue }
            let x = ((xi % c.width) + c.width) % c.width
            for dy in Int(-top)...Int(top * 0.45) {
                let y = Int(cy) + dy
                let d = Double(dy)
                let cov = min(1, (top - abs(d)) / 2) * 0.8
                let col = d < -top * 0.25 ? lit : shade
                // Lit edge on the sun side.
                let edge = towardSun ? f > 0.55 : f < -0.55
                c.dither(x, y, edge && d < 0 ? lit : col, cov)
            }
        }
    }

    static func drawRange(_ c: PixelCanvas, base: Double, peaks: [(Double, Double)], slope: Double, haze: Double,
                          snowFrac: Double, sunU: Double, a: Atmosphere) {
        let lit = RGB(178, 186, 226).mix(a.horizonHaze, haze * 0.6)
        let shade = RGB(96, 110, 176).mix(a.horizonHaze, haze * 0.7)
        let snowLit = RGB(250, 244, 240).mix(a.horizonHaze, haze * 0.45)
        let snowShade = RGB(150, 164, 214).mix(a.horizonHaze, haze * 0.55)
        let sunX = sunU * Double(c.width)
        for x in 0..<c.width {
            let fx = Double(x)
            var top = base
            var nearest = peaks.first ?? (0, 0)
            for p in peaks {
                let t = p.1 + abs(fx - p.0) * slope * (fx < p.0 ? 1 : 1.18)
                if t < top { top = t; nearest = p }
            }
            guard top < base else { continue }
            let peakH = max(base - nearest.1, 1)
            // The face toward the sun is lit (shortest way round the panorama).
            var toSun = sunX - nearest.0
            if toSun > Double(c.width) / 2 { toSun -= Double(c.width) }
            if toSun < -Double(c.width) / 2 { toSun += Double(c.width) }
            let litSide = (fx - nearest.0) * toSun >= 0
            // Ridge-line gullies: streaks of shade running down the lit faces.
            let gully = sin(fx * 0.55 + nearest.0) > 0.72
            for y in Int(top)..<Int(base) {
                let depth = (Double(y) - nearest.1) / peakH
                let snowLine = snowFrac + 0.08 * sin(fx * 0.7 + nearest.0) + 0.05 * sin(fx * 1.9)
                var col: RGB
                if depth < snowLine {
                    col = litSide && !gully ? snowLit : snowShade
                } else if depth < snowLine + 0.1 && 0.5 > PixelCanvas.threshold(x, y) {
                    col = litSide ? snowLit.mix(lit, 0.4) : snowShade
                } else {
                    col = litSide ? lit : shade
                }
                c.set(x, y, col)
                let hz = clamp((depth - 0.45) / 0.55, 0, 1)
                c.dither(x, y, a.horizonHaze, hz * 0.85)
            }
        }
    }

    /// Low forested hills right on the horizon: dark blue-green, a ragged tree line.
    static func drawFoothills(_ c: PixelCanvas, base: Double, rng: inout SeededRandom, a: Atmosphere) {
        let hill = RGB(70, 98, 132).mix(a.horizonHaze, 0.35)
        let tree = RGB(46, 74, 96).mix(a.horizonHaze, 0.3)
        let ph = rng.range(0, 6)
        for x in 0..<c.width {
            let fx = Double(x)
            let hh = 5 + 3 * sin(fx * 0.031 + ph) + 2 * sin(fx * 0.087 + ph * 2)
            let tY = base - hh
            // Tree tips: tiny triangles.
            let tip = (x * 7 + Int(ph * 10)) % 5 == 0 ? 2 : ((x * 3) % 4 == 1 ? 1 : 0)
            for y in Int(tY) - tip..<Int(base) {
                c.set(x, y, y < Int(tY) ? tree : hill)
                c.dither(x, y, a.horizonHaze, 0.25)
            }
        }
    }

    /// 32x32 tiling snow grain, multiplied with the baked vertex colours of the
    /// terrain (`texel / snowTextureMean` keeps the average brightness): groomed
    /// corduroy ribs running down u = const, a little wind grain, and a few
    /// single-pixel glints that sparkle as the camera moves.
    static let snowTextureMean = 0.93
    static func snowTexture() -> PixelCanvas {
        let n = 32
        let c = PixelCanvas(width: n, height: n, fill: RGB(236, 236, 236))
        var rng = SeededRandom(seed: 0x5A0F)
        for y in 0..<n {
            for x in 0..<n {
                // Corduroy: ribs every 4 px with a bright crest and a darker groove.
                let rib = (x + (y / 11)) % 4
                var v = 237.0
                if rib == 0 { v = 244 } else if rib == 2 { v = 231 }
                // Wobble so the ribs don't look ruled.
                v += 2.5 * sin(Double(y) * 0.6 + Double(x) * 0.15)
                v += rng.range(-2.5, 2.5)
                let b = UInt8(clamp(v, 0, 255))
                c.set(x, y, RGB(b, b, UInt8(clamp(v + 2, 0, 255))))
            }
        }
        for _ in 0..<7 {
            let x = Int(rng.range(0, Double(n))), y = Int(rng.range(0, Double(n)))
            c.set(x, y, RGB(255, 255, 255))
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
