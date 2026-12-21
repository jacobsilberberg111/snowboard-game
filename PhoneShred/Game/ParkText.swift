import Foundation
import UIKit

/// Every piece of text in the park (sign boards, banner arches, route names,
/// junction signs) rendered once into one pixel-font atlas, so signs are just
/// UV-mapped quads merged per chunk: one draw call per chunk however many signs.
///
/// Built from the full list of texts up front (layout time), then read-only, so
/// chunk builders on background threads can look entries up safely.
/// (It never touches `PixelFont.pixels`, whose cache is not thread-safe.)
final class ParkText {
    enum Style: Equatable {
        /// Wide banner: text repeated across, trim stripes top and bottom.
        case banner(aspect: Double)
        /// Plain board: the text once, with a thin border.
        case board
        /// Arrow sign: text with ◀ / ▶ chevrons on the given sides.
        case arrows(left: Bool, right: Bool)
    }

    struct Request: Hashable {
        var text: String
        var bg: RGB
        var fg: RGB
        var style: Style

        func hash(into h: inout Hasher) {
            h.combine(text)
            h.combine(bg.r); h.combine(bg.g); h.combine(bg.b)
            h.combine(fg.r); h.combine(fg.g); h.combine(fg.b)
            switch style {
            case .banner(let a): h.combine(0); h.combine(Int((a * 10).rounded()))
            case .board: h.combine(1)
            case .arrows(let l, let r): h.combine(2); h.combine(l); h.combine(r)
            }
        }

        static func == (a: Request, b: Request) -> Bool {
            guard a.text == b.text, a.bg == b.bg, a.fg == b.fg else { return false }
            switch (a.style, b.style) {
            case (.banner(let x), .banner(let y)): return Int((x * 10).rounded()) == Int((y * 10).rounded())
            case (.board, .board): return true
            case (.arrows(let l1, let r1), .arrows(let l2, let r2)): return l1 == l2 && r1 == r2
            default: return false
            }
        }
    }

    struct Entry {
        /// u0, v0, u1, v1 (v0 = top row).
        var uv: SIMD4<Float>
        /// Pixel size of the entry (width / height = the board's aspect).
        var width: Int
        var height: Int
        var aspect: Float { Float(width) / Float(height) }
    }

    static let rowHeight = 13
    static let atlasWidth = 1024
    static let maxChars = 40

    private(set) var entries: [Request: Entry] = [:]
    let canvas: PixelCanvas

    init(_ requests: [Request]) {
        var unique: [Request] = []
        var seen = Set<Request>()
        for r in requests where !seen.contains(r) {
            seen.insert(r)
            unique.append(r)
        }
        // Pack into rows (each entry padded by 1 px of its own background so
        // nearest sampling never bleeds a neighbour in).
        let W = ParkText.atlasWidth, H = ParkText.rowHeight
        var placed: [(Request, Int, Int, Int)] = []      // request, x, y, width
        var x = 0, y = 0
        for r in unique {
            let w = min(W - 2, ParkText.width(r))
            if x + w + 2 > W {
                x = 0
                y += H + 2
            }
            placed.append((r, x + 1, y + 1, w))
            x += w + 2
        }
        var hh = 16
        while hh < y + H + 2 { hh *= 2 }
        let c = PixelCanvas(width: W, height: hh, fill: RGB(20, 22, 40))
        var out: [Request: Entry] = [:]
        for (r, px, py, w) in placed {
            c.fillRect(px - 1, py - 1, w + 2, H + 2, r.bg)
            ParkText.draw(r, into: c, x: px, y: py, width: w)
            let uv = SIMD4<Float>(Float(px) / Float(W), Float(py) / Float(hh),
                                  Float(px + w) / Float(W), Float(py + H) / Float(hh))
            out[r] = Entry(uv: uv, width: w, height: H)
        }
        entries = out
        canvas = c
    }

    func entry(_ r: Request) -> Entry? { entries[r] }

    /// The atlas image (call on the main thread, once).
    func image() -> UIImage { canvas.uiImage() }

    // MARK: Drawing

    static func clipped(_ s: String) -> String {
        let t = s.uppercased()
        return t.count > maxChars ? String(t.prefix(maxChars)) : t
    }

    static func textWidth(_ s: String) -> Int {
        let n = clipped(s).count
        return n == 0 ? 0 : n * (PixelFont.glyphWidth + PixelFont.spacing) - PixelFont.spacing
    }

    static func width(_ r: Request) -> Int {
        let tw = textWidth(r.text)
        switch r.style {
        case .banner(let aspect): return max(tw + 10, Int((Double(rowHeight) * aspect).rounded()))
        case .board: return tw + 8
        case .arrows(let l, let rr): return tw + 8 + (l ? 9 : 0) + (rr ? 9 : 0)
        }
    }

    /// Lit pixels of a glyph (parsed straight from `PixelFont.glyphs`).
    static func glyph(_ ch: Character) -> [(Int, Int)] {
        let key = Character(String(ch).uppercased())
        guard let rows = PixelFont.glyphs[key] ?? PixelFont.glyphs["?"] else { return [] }
        var out: [(Int, Int)] = []
        for (yy, row) in rows.enumerated() {
            for (xx, c) in row.enumerated() where c == "#" { out.append((xx, yy)) }
        }
        return out
    }

    static func drawText(_ c: PixelCanvas, _ text: String, x: Int, y: Int, color: RGB, outline: RGB) {
        var lit: [(Int, Int)] = []
        var cx = x
        for ch in clipped(text) {
            for (px, py) in glyph(ch) { lit.append((cx + px, y + py)) }
            cx += PixelFont.glyphWidth + PixelFont.spacing
        }
        for (px, py) in lit {
            for dy in -1...1 { for dx in -1...1 { c.set(px + dx, py + dy, outline) } }
        }
        for (px, py) in lit { c.set(px, py, color) }
    }

    private static func chevron(_ c: PixelCanvas, x: Int, y: Int, right: Bool, color: RGB) {
        // 4 px wide, 7 px tall arrow head.
        for i in 0..<4 {
            let xx = right ? x + i : x + 3 - i
            for yy in (y + i)...(y + 6 - i) { c.set(xx, yy, color) }
        }
    }

    private static func draw(_ r: Request, into c: PixelCanvas, x: Int, y: Int, width w: Int) {
        let H = rowHeight
        let dark = r.bg.mix(RGB(0, 0, 0), 0.55)
        let light = r.bg.mix(RGB(255, 255, 255), 0.35)
        c.fillRect(x, y, w, H, r.bg)
        c.fillRect(x, y, w, 1, dark)
        c.fillRect(x, y + H - 1, w, 1, dark)
        let tw = textWidth(r.text)
        switch r.style {
        case .banner:
            for xx in 0..<w where (xx / 3) % 2 == 0 {
                c.set(x + xx, y + 1, light)
                c.set(x + xx, y + H - 2, light)
            }
            let gap = 12
            let unit = tw + gap
            let copies = max(1, (w - 4 + gap) / max(unit, 1))
            let total = copies * unit - gap
            var x0 = x + (w - total) / 2
            for i in 0..<copies {
                drawText(c, r.text, x: x0, y: y + 3, color: r.fg, outline: dark)
                if i < copies - 1 {
                    let cx = x0 + tw + gap / 2
                    for (dx, dy) in [(0, -1), (-1, 0), (0, 0), (1, 0), (0, 1)] { c.set(cx + dx, y + 6 + dy, r.fg) }
                }
                x0 += unit
            }
        case .board:
            c.fillRect(x, y, 1, H, dark)
            c.fillRect(x + w - 1, y, 1, H, dark)
            drawText(c, r.text, x: x + (w - tw) / 2, y: y + 3, color: r.fg, outline: dark)
        case .arrows(let l, let rr):
            c.fillRect(x, y, 1, H, dark)
            c.fillRect(x + w - 1, y, 1, H, dark)
            var tx = x + 4
            if l {
                chevron(c, x: x + 3, y: y + 3, right: false, color: r.fg)
                tx += 9
            }
            drawText(c, r.text, x: tx, y: y + 3, color: r.fg, outline: dark)
            if rr { chevron(c, x: x + w - 7, y: y + 3, right: true, color: r.fg) }
        }
    }
}
