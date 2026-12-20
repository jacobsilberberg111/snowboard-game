import SwiftUI

/// Hand-made 5x7 bitmap font. Original glyphs, no licensing headaches.
enum PixelFont {
    static let glyphWidth = 5
    static let glyphHeight = 7
    static let spacing = 1

    static let glyphs: [Character: [String]] = [
        "A": [".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
        "B": ["####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."],
        "C": [".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."],
        "D": ["####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."],
        "E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
        "F": ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
        "G": [".###.", "#...#", "#....", "#.###", "#...#", "#...#", ".####"],
        "H": ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
        "I": ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "#####"],
        "J": ["..###", "...#.", "...#.", "...#.", "#..#.", "#..#.", ".##.."],
        "K": ["#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"],
        "L": ["#....", "#....", "#....", "#....", "#....", "#....", "#####"],
        "M": ["#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"],
        "N": ["#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#", "#...#"],
        "O": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "P": ["####.", "#...#", "#...#", "####.", "#....", "#....", "#...."],
        "Q": [".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"],
        "R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
        "S": [".####", "#....", "#....", ".###.", "....#", "....#", "####."],
        "T": ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
        "U": ["#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
        "V": ["#...#", "#...#", "#...#", "#...#", "#...#", ".#.#.", "..#.."],
        "W": ["#...#", "#...#", "#...#", "#.#.#", "#.#.#", "##.##", "#...#"],
        "X": ["#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"],
        "Y": ["#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."],
        "Z": ["#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"],
        "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
        "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "2": [".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"],
        "3": ["####.", "....#", "....#", ".###.", "....#", "....#", "####."],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "6": [".###.", "#....", "#....", "####.", "#...#", "#...#", ".###."],
        "7": ["#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."],
        "8": [".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "....#", ".###."],
        "!": ["..#..", "..#..", "..#..", "..#..", "..#..", ".....", "..#.."],
        "?": [".###.", "#...#", "....#", "...#.", "..#..", ".....", "..#.."],
        ".": [".....", ".....", ".....", ".....", ".....", ".....", "..#.."],
        ",": [".....", ".....", ".....", ".....", ".....", "..#..", ".#..."],
        ":": [".....", "..#..", ".....", ".....", ".....", "..#..", "....."],
        "-": [".....", ".....", ".....", "#####", ".....", ".....", "....."],
        "+": [".....", "..#..", "..#..", "#####", "..#..", "..#..", "....."],
        "/": ["....#", "....#", "...#.", "..#..", ".#...", "#....", "#...."],
        "'": ["..#..", "..#..", ".....", ".....", ".....", ".....", "....."],
        "(": ["...#.", "..#..", ".#...", ".#...", ".#...", "..#..", "...#."],
        ")": [".#...", "..#..", "...#.", "...#.", "...#.", "..#..", ".#..."],
        "<": ["...#.", "..#..", ".#...", "#....", ".#...", "..#..", "...#."],
        ">": [".#...", "..#..", "...#.", "....#", "...#.", "..#..", ".#..."],
        "%": ["##..#", "##..#", "...#.", "..#..", ".#...", "#..##", "#..##"],
        "#": [".#.#.", "#####", ".#.#.", ".#.#.", ".#.#.", "#####", ".#.#."],
        "*": [".....", "#.#.#", ".###.", "#####", ".###.", "#.#.#", "....."],
        " ": [".....", ".....", ".....", ".....", ".....", ".....", "....."],
    ]

    /// Lit pixel coordinates for one glyph (cached).
    private static var cache: [Character: [(Int, Int)]] = [:]

    static func pixels(for c: Character) -> [(Int, Int)] {
        let key = Character(c.uppercased())
        if let p = cache[key] { return p }
        let rows = glyphs[key] ?? glyphs["?"]!
        var out: [(Int, Int)] = []
        for (y, row) in rows.enumerated() {
            for (x, ch) in row.enumerated() where ch == "#" {
                out.append((x, y))
            }
        }
        cache[key] = out
        return out
    }

    static func lineWidth(_ line: Substring) -> Int {
        line.isEmpty ? 0 : line.count * (glyphWidth + spacing) - spacing
    }
}

/// Text drawn with the bitmap font, crisp at any size, with a chunky outline.
/// Equatable so SwiftUI skips redrawing text that didn't change.
struct PixelText: View, Equatable {
    let text: String
    var pixel: CGFloat = 3
    var color: Color = .white
    var outline: Color? = Palette.ink
    var lineSpacing: Int = 3

    init(_ text: String, pixel: CGFloat = 3, color: Color = .white, outline: Color? = Palette.ink) {
        self.text = text
        self.pixel = pixel
        self.color = color
        self.outline = outline
    }

    private var lines: [Substring] { text.split(separator: "\n", omittingEmptySubsequences: false) }

    private var gridSize: (w: Int, h: Int) {
        let pad = outline == nil ? 0 : 2
        let w = (lines.map { PixelFont.lineWidth($0) }.max() ?? 0) + pad
        let h = lines.count * PixelFont.glyphHeight + max(0, lines.count - 1) * lineSpacing + pad
        return (w, h)
    }

    var body: some View {
        let size = gridSize
        Canvas { ctx, _ in
            let pad = outline == nil ? 0 : 1
            var fill = Path()
            var stroke = Path()
            for (li, line) in lines.enumerated() {
                let lw = PixelFont.lineWidth(line)
                let x0 = pad + (size.w - (outline == nil ? 0 : 2) - lw) / 2
                let y0 = pad + li * (PixelFont.glyphHeight + lineSpacing)
                for (ci, ch) in line.enumerated() {
                    let cx = x0 + ci * (PixelFont.glyphWidth + PixelFont.spacing)
                    for (px, py) in PixelFont.pixels(for: ch) {
                        let r = CGRect(x: CGFloat(cx + px) * pixel, y: CGFloat(y0 + py) * pixel, width: pixel, height: pixel)
                        fill.addRect(r)
                        if outline != nil {
                            stroke.addRect(r.insetBy(dx: -pixel, dy: -pixel))
                        }
                    }
                }
            }
            if let outline { ctx.fill(stroke, with: .color(outline)) }
            ctx.fill(fill, with: .color(color))
        }
        .frame(width: CGFloat(size.w) * pixel, height: CGFloat(size.h) * pixel)
        .accessibilityLabel(text)
    }
}

enum Palette {
    static let ink = Color(red: 0.08, green: 0.10, blue: 0.22)
    static let night = Color(red: 0.05, green: 0.07, blue: 0.18)
    static let snow = Color(red: 0.90, green: 0.93, blue: 1.0)
    static let ice = Color(red: 0.62, green: 0.82, blue: 1.0)
    static let aurora = Color(red: 0.35, green: 0.95, blue: 0.70)
    static let gold = Color(red: 1.0, green: 0.80, blue: 0.30)
    static let hot = Color(red: 1.0, green: 0.42, blue: 0.30)
    static let steel = Color(red: 0.30, green: 0.31, blue: 0.34)
    static let steelLight = Color(red: 0.72, green: 0.74, blue: 0.78)
    static let steelDark = Color(red: 0.16, green: 0.17, blue: 0.20)
    static let panel = Color(red: 0.80, green: 0.81, blue: 0.84)
}
