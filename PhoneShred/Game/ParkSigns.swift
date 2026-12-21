import Foundation
import simd

// Every sign, banner and arch in the park goes through one placement pass:
// designer-authored ones (spec props), the renderer's automatic route arches /
// junction signposts / start and finish gantries, and the fixed name boards on
// huts, inflatables and the stage. The pass
//  * merges arches that would stand in each other (shared starts): one gantry
//    spanning all of them, one banner panel per route over its own lane;
//  * gathers boards that crowd together into one signpost (a board per route);
//  * drops repeats of the same text close by;
//  * nudges anything still overlapping (or standing on a riding line) to the
//    nearest clear spot, and drops it if there is none.
// `ParkProps.signReport` re-runs it headless and counts what still overlaps.

/// One text panel of a sign: the text, its colour, and (signposts) an arrow.
struct SignPanel {
    var text: String
    var color: SIMD3<Float>
    var dir: Int = 0
    /// Arch panels: the lane centre this panel hangs over.
    var x: Double = 0
    var halfWidth: Double = 0
}

/// A sign waiting for placement (slope-frame plan coordinates).
struct SignPlan {
    enum Kind { case arch, board, post, fixed }
    var kind: Kind
    var x: Double
    var z: Double
    /// Board facing (park heading). Arches and posts span x.
    var heading: Double = 0
    /// Plan half extents along the face and across it, and the top above the snow.
    var halfAlong: Double
    var halfAcross: Double
    var top: Double
    /// Higher wins conflicts. Fixed boards never move.
    var priority: Int
    var panels: [SignPanel]
    /// Arch: post half span and scale. Board: text height and post height.
    var half: Double = 0
    var size: Float = 1
    var boardHeight: Float = 0.8
    var postHeight: Float = 1.1
    var banner = false
    var glow = false
    /// Route arches may be merged with each other.
    var mergeable = false
    var source: String = ""

    /// Plan corners (x, z).
    var corners: [(x: Double, z: Double)] {
        let a = (cos(heading), sin(heading))
        let c = (-sin(heading), cos(heading))
        var out: [(x: Double, z: Double)] = []
        for (sa, sc) in [(-1.0, -1.0), (1.0, -1.0), (1.0, 1.0), (-1.0, 1.0)] {
            out.append((x + a.0 * halfAlong * sa + c.0 * halfAcross * sc, z + a.1 * halfAlong * sa + c.1 * halfAcross * sc))
        }
        return out
    }

    /// Do the two footprints overlap (plan, grown by `margin`, and in height)?
    func overlaps(_ o: SignPlan, margin: Double = 0) -> Bool {
        let ca = corners, cb = o.corners
        let axes = [(cos(heading), sin(heading)), (-sin(heading), cos(heading)),
                    (cos(o.heading), sin(o.heading)), (-sin(o.heading), cos(o.heading))]
        for ax in axes {
            var a0 = Double.infinity, a1 = -Double.infinity, b0 = Double.infinity, b1 = -Double.infinity
            for p in ca { let d = p.x * ax.0 + p.z * ax.1; a0 = min(a0, d); a1 = max(a1, d) }
            for p in cb { let d = p.x * ax.0 + p.z * ax.1; b0 = min(b0, d); b1 = max(b1, d) }
            if a1 + margin <= b0 || b1 + margin <= a0 { return false }
        }
        return true
    }
}

extension ParkLayout {
    mutating func sign(_ p: SignPlan) { signs.append(p) }
}

enum ParkSigns {
    /// Text size of a panel in metres for a board `h` tall.
    static func boardWidth(_ text: String, style: ParkText.Style, height h: Double) -> Double {
        let r = ParkText.Request(text: text, bg: RGB(0, 0, 0), fg: RGB(0, 0, 0), style: style)
        return Double(ParkText.width(r)) / Double(ParkText.rowHeight) * h
    }

    // MARK: Plans

    static func arch(x: Double, z: Double, half: Double, name: String, color: SIMD3<Float>, size: Float = 1,
                     priority: Int, mergeable: Bool, source: String) -> SignPlan {
        let s = Double(size)
        var p = SignPlan(kind: .arch, x: x, z: z, halfAlong: half + 0.35 * s + 0.2, halfAcross: 0.4 * s,
                         top: 6.6 * s, priority: priority,
                         panels: [SignPanel(text: name, color: color, x: x, halfWidth: half + 0.3)])
        p.half = half
        p.size = size
        p.mergeable = mergeable
        p.source = source
        return p
    }

    static func board(x: Double, z: Double, heading: Double, text: String, color: SIMD3<Float>, height h: Float,
                      postHeight: Float, banner: Bool = false, glow: Bool = false, priority: Int, source: String) -> SignPlan {
        let w = boardWidth(text, style: banner ? .banner(aspect: 6) : .board, height: Double(h))
        let ww = banner ? Double(h) * 6 : w
        var p = SignPlan(kind: .board, x: x, z: z, heading: heading, halfAlong: ww / 2 + 0.07, halfAcross: 0.12,
                         top: Double(postHeight + h + 0.1), priority: priority,
                         panels: [SignPanel(text: text, color: color)])
        p.boardHeight = h
        p.postHeight = postHeight
        p.banner = banner
        p.glow = glow
        p.source = source
        return p
    }

    static let postBoard: Float = 0.62

    static func post(x: Double, z: Double, panels: [SignPanel], priority: Int, source: String) -> SignPlan {
        var p = SignPlan(kind: .post, x: x, z: z, halfAlong: 0.3, halfAcross: 0.12, top: 1.4, priority: priority,
                         panels: panels, source: source)
        refit(&p)
        return p
    }

    /// A fixed name board (on a hut, an inflatable, the stage...): never moved,
    /// everything else keeps clear of it.
    static func fixed(x: Double, z: Double, heading: Double, width: Double, top: Double, source: String) -> SignPlan {
        SignPlan(kind: .fixed, x: x, z: z, heading: heading, halfAlong: width / 2 + 0.1, halfAcross: 0.2, top: top,
                 priority: 1000, panels: [], source: source)
    }

    /// Recomputes a post's footprint from its boards.
    static func refit(_ p: inout SignPlan) {
        guard p.kind == .post else { return }
        var w = 0.3
        for b in p.panels {
            w = max(w, boardWidth(b.text, style: .arrows(left: b.dir < 0, right: b.dir > 0), height: Double(postBoard)) + 0.12)
        }
        p.halfAlong = w / 2
        p.top = 1.3 + Double(p.panels.count) * Double(postBoard + 0.08)
    }

    // MARK: Placement

    /// Distance from the plan footprint to the nearest riding line.
    static func lineClearance(_ c: Course, _ p: SignPlan) -> Double {
        var best = Double.infinity
        let cs = p.corners
        let zs = cs.map(\.z)
        let z0 = zs.min()! - 1.5, z1 = zs.max()! + 1.5
        for g in c.guides {
            guard let top = g.points.first?.z, let bot = g.points.last?.z, z1 > bot, z0 < top else { continue }
            var z = z0
            while z <= z1 {
                let gx = g.x(atZ: z)
                // Distance from (gx, z) to the rectangle.
                let dx = gx - p.x, dz = z - p.z
                let a = (cos(p.heading), sin(p.heading)), cc = (-sin(p.heading), cos(p.heading))
                let u = abs(dx * a.0 + dz * a.1) - p.halfAlong
                let v = abs(dx * cc.0 + dz * cc.1) - p.halfAcross
                let d = (max(u, 0) * max(u, 0) + max(v, 0) * max(v, 0)).squareRoot() + min(max(u, v), 0)
                best = min(best, d)
                z += 0.75
            }
        }
        return best
    }

    /// Distance from an arch's posts to the nearest riding line.
    static func postClearance(_ c: Course, _ p: SignPlan) -> Double {
        var best = Double.infinity
        for g in c.guides {
            guard let top = g.points.first?.z, let bot = g.points.last?.z, p.z < top + 1, p.z > bot - 1 else { continue }
            let gx = g.x(atZ: p.z)
            for sx in [p.x - p.half, p.x + p.half] { best = min(best, abs(gx - sx) - 0.35 * Double(p.size)) }
        }
        return best
    }

    /// Plain snow under the footprint (no feature, rail or bump in the way)?
    static func groundClear(_ c: Course, _ p: SignPlan) -> Bool {
        let cs = p.corners
        for q in cs + [(x: p.x, z: p.z)] {
            if abs(q.x) > ParkTerrain.meshHalfWidth(c) - 1 { return false }
            if abs(c.terrainRelHeight(x: q.x, z: q.z)) > 0.08 && abs(q.x) < c.halfWidth { return false }
        }
        for ri in c.rails(nearX: p.x, z: p.z, radius: p.halfAlong + 3) {
            let cl = c.rails[ri].closestPlan(x: p.x, z: p.z)
            if cl.dist < c.rails[ri].width / 2 + p.halfAlong * 0.6 + 0.6 { return false }
        }
        return true
    }

    static func archGroundClear(_ c: Course, _ p: SignPlan) -> Bool {
        for sx in [p.x - p.half, p.x + p.half] {
            if abs(sx) > ParkTerrain.meshHalfWidth(c) - 1 { return false }
            if abs(sx) < c.halfWidth && abs(c.terrainRelHeight(x: sx, z: p.z)) > 0.15 { return false }
            for ri in c.rails(nearX: sx, z: p.z, radius: 3) where c.rails[ri].closestPlan(x: sx, z: p.z).dist < 1.2 {
                return false
            }
        }
        return true
    }

    /// Resolves overlaps: returns the signs to build.
    static func resolve(_ c: Course, _ input: [SignPlan]) -> [SignPlan] {
        let order = input.indices.sorted { a, b in
            input[a].priority != input[b].priority ? input[a].priority > input[b].priority : a < b
        }
        var placed: [SignPlan] = input.filter { $0.kind == .fixed }

        func conflicts(_ p: SignPlan, margin: Double, ignoring: Int? = nil) -> Int? {
            for (i, o) in placed.enumerated() where i != ignoring {
                // Arches need room in front and behind (banners mustn't stack up
                // in view); boards just need a little air.
                var m = margin
                if p.kind == .arch && o.kind == .arch { m = max(m, 8) }
                else if p.kind == .arch || o.kind == .arch { m = max(m, 1.6) }
                if p.overlaps(o, margin: m) { return i }
            }
            return nil
        }

        // 1. Arches, by priority: merge route arches standing in each other, move or
        //    drop anything else that collides.
        for i in order where input[i].kind == .arch {
            var p = input[i]
            if let j = conflicts(p, margin: 0) {
                let o = placed[j]
                if p.mergeable && o.kind == .arch && o.mergeable && abs(o.z - p.z) < 12 {
                    placed[j] = merged(o, p)
                    continue
                }
                var moved = false
                for dz in [-8.0, 8, -14, 14, -20, 20, -28, 28] {
                    var q = p
                    q.z = p.z + dz
                    if conflicts(q, margin: 0) == nil && archGroundClear(c, q) {
                        p = q
                        moved = true
                        break
                    }
                }
                if !moved { continue }
            }
            // Keep the posts off the riding lines: widen the span a little if needed.
            if postClearance(c, p) < 0.8 {
                for grow in [1.0, 2.0, 3.0, 4.0] {
                    var q = p
                    q.half = p.half + grow
                    q.halfAlong = p.halfAlong + grow
                    if postClearance(c, q) >= 0.8 && archGroundClear(c, q) && conflicts(q, margin: 0) == nil {
                        q.panels = q.panels.map { var b = $0; b.halfWidth += grow; return b }
                        p = q
                        break
                    }
                }
            }
            placed.append(p)
        }

        // 2. Boards and posts: drop repeats, gather crowds into signposts.
        var boards: [SignPlan] = []
        for i in order where input[i].kind == .board || input[i].kind == .post {
            let p = input[i]
            let text = p.panels.first?.text.uppercased() ?? ""
            if p.kind == .board,
               boards.contains(where: { $0.panels.contains { $0.text.uppercased() == text } && hypot($0.x - p.x, $0.z - p.z) < 18 }) {
                continue
            }
            if p.kind == .board && !p.banner,
               let k = boards.firstIndex(where: { ($0.kind == .post || ($0.kind == .board && !$0.banner)) &&
                                                  hypot($0.x - p.x, $0.z - p.z) < 6.5 }) {
                // Join the neighbour's post (a board per route, stacked).
                var q = boards[k]
                if q.kind == .board {
                    q = post(x: q.x, z: q.z, panels: q.panels.map { var b = $0; b.dir = 0; return b }, priority: q.priority,
                             source: q.source + "+")
                }
                if q.panels.count < 5 {
                    q.panels.append(SignPanel(text: p.panels[0].text, color: p.panels[0].color, dir: 0))
                    refit(&q)
                    boards[k] = q
                }
                continue
            }
            boards.append(p)
        }

        // 3. Place boards / posts: nearest clear spot off the lines.
        for p in boards {
            var best: SignPlan?
            let offsets: [(Double, Double)] = [(0, 0), (1.5, 0), (-1.5, 0), (0, 3), (0, -3), (3, 0), (-3, 0), (2, 4), (-2, 4),
                                               (2, -4), (-2, -4), (4.5, 0), (-4.5, 0), (0, 7), (0, -7), (6, 0), (-6, 0)]
            for (dx, dz) in offsets {
                var q = p
                q.x += dx
                q.z += dz
                guard conflicts(q, margin: 0.8) == nil else { continue }
                guard lineClearance(c, q) > 1.6 else { continue }
                guard (dx == 0 && dz == 0) || groundClear(c, q) else { continue }
                best = q
                break
            }
            if let b = best { placed.append(b) }
        }
        return placed
    }

    /// One gantry over both arches' lanes, a banner panel per route.
    static func merged(_ a: SignPlan, _ b: SignPlan) -> SignPlan {
        var panels = a.panels + b.panels
        panels.sort { $0.x < $1.x }
        // Panels share the span: each gets the room up to the midpoints with its neighbours.
        let lo = min(a.x - a.half, b.x - b.half), hi = max(a.x + a.half, b.x + b.half)
        var out: [SignPanel] = []
        for (i, p) in panels.enumerated() {
            let left = i == 0 ? lo : (panels[i - 1].x + p.x) / 2
            let right = i == panels.count - 1 ? hi : (p.x + panels[i + 1].x) / 2
            var q = p
            q.x = (left + right) / 2
            q.halfWidth = max(1.2, (right - left) / 2 - 0.15)
            out.append(q)
        }
        var m = a
        m.x = (lo + hi) / 2
        m.half = (hi - lo) / 2
        m.halfAlong = m.half + 0.35 * Double(m.size) + 0.2
        m.z = a.priority >= b.priority ? a.z : b.z
        m.size = max(a.size, b.size)
        m.panels = out
        m.source = a.source + "&" + b.source
        return m
    }

    // MARK: Emission

    static func emit(_ lb: inout ParkLayout, _ p: SignPlan) {
        switch p.kind {
        case .arch: emitArch(&lb, p)
        case .board: emitBoard(&lb, p)
        case .post: emitPost(&lb, p)
        case .fixed: break
        }
    }

    static func emitArch(_ lb: inout ParkLayout, _ p: SignPlan) {
        let size = p.size
        let x = p.x, z = p.z, half = p.half
        let bh: Float = 1.5 * size, by: Float = 5.6 * size, postH: Float = 6.6 * size
        var reqs: [(ParkText.Request, Float, Float, SIMD3<Float>)] = []      // request, centre x (local), width, colour
        for panel in p.panels {
            let w = Float(panel.halfWidth * 2)
            let r = lb.text(panel.text, bg: ParkLook.rgb(panel.color * 0.9), fg: RGB(255, 255, 255),
                            style: .banner(aspect: Double(w / bh)))
            reqs.append((r, Float(panel.x - x), w, panel.color))
        }
        let course = lb.course
        let slope = lb.slope
        let mainColor = p.panels.first?.color ?? ParkLook.postDark
        lb.add(x: x, z: z) { ctx, m in
            let up = ParkProps.worldUp(course)
            for sx in [-half, half] {
                let bx = x + sx
                let pp = SIMD3<Float>(Float(bx), Float(ctx.ground(bx, z)) - 0.1, Float(z))
                m.lit.beam(from: pp, to: pp + up * postH, thickness: 0.32 * size, color: ParkLook.postDark, up: SIMD3<Float>(0, 0, 1))
                m.lit.box(.upright(pp, slope: slope), center: SIMD3<Float>(0, 0.4, 0), size: SIMD3<Float>(0.7, 0.8, 0.7) * size,
                          color: mainColor * 0.8, top: ParkLook.roofSnow)
            }
            let gy = Float((ctx.ground(x - half, z) + ctx.ground(x + half, z)) / 2)
            let f = PropFrame.upright(SIMD3<Float>(Float(x), gy, Float(z)), slope: slope)
            let span = Float(half * 2 + 0.6)
            m.lit.box(f, center: SIMD3<Float>(0, by, 0), size: SIMD3<Float>(span + 0.3, bh + 0.2, 0.24), color: ParkLook.postDark)
            for (r, cx, w, _) in reqs {
                guard let e = ctx.text.entry(r) else { continue }
                m.text.board(f, center: SIMD3<Float>(cx, by, 0), width: w, height: bh, depth: 0.24, uv: e.uv)
            }
        }
    }

    static func emitBoard(_ lb: inout ParkLayout, _ p: SignPlan) {
        guard let panel = p.panels.first else { return }
        let style: ParkText.Style = p.banner ? .banner(aspect: 6) : .board
        let req = lb.text(panel.text, bg: ParkLook.rgb(panel.color), fg: RGB(255, 255, 255), style: style)
        let slope = lb.slope
        let x = p.x, z = p.z, heading = p.heading, h = p.boardHeight, postHeight = p.postHeight, glow = p.glow
        lb.add(x: x, z: z) { ctx, m in
            guard let e = ctx.text.entry(req) else { return }
            let g = Float(ctx.ground(x, z))
            let f = PropFrame.facing(SIMD3<Float>(Float(x), g - 0.1, Float(z)), slope: slope, heading: heading)
            let w = h * e.aspect
            let cy = postHeight + h / 2
            for sx: Float in [-1, 1] {
                m.lit.box(f, center: SIMD3<Float>(sx * (w / 2 - 0.15), cy / 2, 0), size: SIMD3<Float>(0.12, cy, 0.12),
                          color: ParkLook.postDark)
            }
            m.lit.box(f, center: SIMD3<Float>(0, cy, 0), size: SIMD3<Float>(w + 0.14, h + 0.14, 0.1), color: ParkLook.postDark)
            m.text.board(f, center: SIMD3<Float>(0, cy, 0), width: w, height: h, depth: 0.1, uv: e.uv)
            if glow {
                m.glow.box(f, center: SIMD3<Float>(0, cy + h / 2 + 0.12, 0), size: SIMD3<Float>(w * 0.8, 0.06, 0.16),
                           color: ParkLook.glowWarm)
            }
        }
    }

    static func emitPost(_ lb: inout ParkLayout, _ p: SignPlan) {
        var boards: [(ParkText.Request, SIMD3<Float>)] = []
        for b in p.panels {
            let req = lb.text(b.text, bg: ParkLook.rgb(b.color * 0.85), fg: RGB(255, 255, 255),
                              style: .arrows(left: b.dir < 0, right: b.dir > 0))
            boards.append((req, b.color))
        }
        guard !boards.isEmpty else { return }
        let slope = lb.slope
        let x = p.x, z = p.z
        lb.add(x: x, z: z) { ctx, m in
            let g = Float(ctx.ground(x, z))
            let f = PropFrame.upright(SIMD3<Float>(Float(x), g - 0.1, Float(z)), slope: slope)
            let h = ParkSigns.postBoard
            let topY: Float = 1.3 + Float(boards.count) * (h + 0.08)
            m.lit.box(f, center: SIMD3<Float>(0, topY / 2, 0), size: SIMD3<Float>(0.16, topY, 0.16), color: ParkLook.woodDark)
            m.lit.box(f, center: SIMD3<Float>(0, topY + 0.03, 0), size: SIMD3<Float>(0.26, 0.06, 0.26), color: ParkLook.roofSnow)
            var y = topY - h / 2 - 0.05
            for (req, col) in boards {
                guard let e = ctx.text.entry(req) else { continue }
                let w = h * e.aspect
                m.lit.box(f, center: SIMD3<Float>(0, y, 0), size: SIMD3<Float>(w + 0.12, h + 0.1, 0.1), color: col * 0.5)
                m.text.board(f, center: SIMD3<Float>(0, y, 0), width: w, height: h, depth: 0.1, uv: e.uv)
                y -= h + 0.08
            }
        }
    }
}

struct SignBox {
    var corners: [(x: Double, z: Double)]
    var overlapping: Bool
}

extension ParkProps {
    /// Headless check: every sign / banner / arch footprint after placement
    /// (`resolved: false` = as authored), how many pairs still overlap and how
    /// many boards stand within 1.2 m of a riding line.
    static func signReport(_ c: Course, resolved: Bool = true)
        -> (boxes: [SignBox], overlaps: Int, onLine: Int, details: [String]) {
        let ctx = ParkContext(course: c)
        let plans = resolved ? ctx.signs : ctx.rawSigns
        var over = [Bool](repeating: false, count: plans.count)
        var pairs = 0
        var details: [String] = []
        for i in plans.indices {
            for j in plans.indices where j > i {
                let a = plans[i], b = plans[j]
                // Footprints overlapping in plan and in height (boards under an arch's banner are fine
                // only if they are clear of its posts and beam: use the full box).
                if a.overlaps(b, margin: 0) {
                    pairs += 1
                    over[i] = true
                    over[j] = true
                    if details.count < 40 {
                        details.append("overlap: \(a.source) '\(a.panels.first?.text ?? "")' @(\(Int(a.x)),\(Int(a.z))) x "
                                       + "\(b.source) '\(b.panels.first?.text ?? "")' @(\(Int(b.x)),\(Int(b.z)))")
                    }
                }
            }
        }
        var onLine = 0
        for p in plans where p.kind == .board || p.kind == .post {
            if ParkSigns.lineClearance(c, p) < 1.2 {
                onLine += 1
                if details.count < 60 { details.append("on line: \(p.source) '\(p.panels.first?.text ?? "")' @(\(Int(p.x)),\(Int(p.z)))") }
            }
        }
        let boxes = plans.indices.map { SignBox(corners: plans[$0].corners, overlapping: over[$0]) }
        return (boxes, pairs, onLine, details)
    }
}
