import Foundation
import SceneKit
import simd
import UIKit

/// The meshes of one park chunk (a ~48 m slice of the run, split in up to three
/// columns). Each non-empty mesh becomes one node (= one draw call).
struct ChunkMeshes {
    /// The snow surface (textured with the grain).
    var snow = ParkMesh()
    /// Features and big landmarks (no LOD).
    var lit = ParkMesh()
    /// Decoration (trees, rocks, crowds, small props) ...
    var props = ParkMesh()
    /// ... and its far version (simplified trees, small props dropped).
    var propsLo = ParkMesh()
    /// Unlit: lamps, windows, glowing signs.
    var glow = ParkMesh()
    /// Sign / banner text quads (text atlas).
    var text = TextMesh()

    var triangleCount: Int {
        snow.triangleCount + lit.triangleCount + props.triangleCount + glow.triangleCount + text.triangleCount
    }
}

/// Chunk layout: rows of terrain tiles grouped into ~48 m z slices, tile
/// columns grouped into left / middle / right.
struct ChunkGrid {
    let zTop: Double
    let rowsPerChunk: Int
    let tileZ: Double
    let tileRows: Int
    /// Tile column ranges [lo, hi) of each column group, and the x splits.
    let groups: [Range<Int>]
    let splits: [Double]

    init(mesher m: TerrainMesher) {
        zTop = m.zEdges.first ?? 0
        tileZ = ParkTerrain.tileZ
        rowsPerChunk = 6
        tileRows = m.tileRows
        let third = m.hw / 3
        var g: [Range<Int>] = []
        var lo = 0
        var sp: [Double] = []
        for split in [-third, third] {
            var hi = lo
            while hi < m.tileCols && (m.xEdges[hi] + m.xEdges[hi + 1]) / 2 < split { hi += 1 }
            g.append(lo..<hi)
            sp.append(m.xEdges[hi])
            lo = hi
        }
        g.append(lo..<m.tileCols)
        groups = g
        splits = sp
    }

    var chunkRows: Int { (tileRows + rowsPerChunk - 1) / rowsPerChunk }
    var count: Int { chunkRows * groups.count }

    func key(row: Int, group: Int) -> Int { row * groups.count + group }
    func row(of key: Int) -> Int { key / groups.count }
    func group(of key: Int) -> Int { key % groups.count }

    func key(x: Double, z: Double) -> Int {
        let r = min(chunkRows - 1, max(0, Int(((zTop - z) / (tileZ * Double(rowsPerChunk))).rounded(.down))))
        var g = 0
        while g < splits.count && x >= splits[g] { g += 1 }
        return key(row: r, group: g)
    }

    func tileRows(of key: Int) -> Range<Int> {
        let r = row(of: key)
        return (r * rowsPerChunk)..<min(tileRows, (r + 1) * rowsPerChunk)
    }

    /// Top z of a chunk row (for build ordering).
    func zTop(ofRow r: Int) -> Double { zTop - Double(r * rowsPerChunk) * tileZ }
}

/// Something to build into a chunk (a prop, a rail, a landmark piece...).
struct ParkItem {
    var key: Int
    var build: (ParkContext, inout ChunkMeshes) -> Void
}

/// Everything chunk builders need. Immutable after init, so chunks can be built
/// concurrently on background threads.
final class ParkContext {
    let course: Course
    let slope: Float
    let pads: [ParkTerrain.Pad]
    let landmarks: ParkProps.Landmarks
    let terrain: TerrainMesher
    let grid: ChunkGrid
    let templates: PropTemplates
    let text: ParkText
    let items: [[ParkItem]]
    let routeColors: [String: SIMD3<Float>]
    let light: ParkLight

    init(course: Course) {
        self.course = course
        slope = Float(course.slopeAngle)
        light = ParkLight(slope: course.slopeAngle)
        let lm = ParkProps.landmarks(course)
        landmarks = lm
        pads = lm.pads
        let mesher = TerrainMesher(course: course, pads: lm.pads)
        terrain = mesher
        let g = ChunkGrid(mesher: mesher)
        grid = g
        templates = PropTemplates()
        var rc: [String: SIMD3<Float>] = [:]
        for r in course.routes { rc[r.id] = ParkLook.c(r.color) }
        routeColors = rc
        var lb = ParkLayout(course: course, grid: g, landmarks: lm, routeColors: rc)
        ParkProps.layout(&lb)
        var buckets = [[ParkItem]](repeating: [], count: g.count)
        for it in lb.items where it.key >= 0 && it.key < g.count { buckets[it.key].append(it) }
        items = buckets
        text = ParkText(lb.texts)
    }

    /// Snow height under (x, z) as rendered (run, banks, pads).
    func ground(_ x: Double, _ z: Double) -> Double { ParkTerrain.height(course, pads: pads, x: x, z: z) }

    func routeColor(_ routes: [String], line: ParkLine?) -> SIMD3<Float> {
        for r in routes { if let c = routeColors[r] { return c } }
        return ParkLook.lineColor(line)
    }

    /// Builds one chunk (thread-safe).
    func buildChunk(_ key: Int) -> ChunkMeshes {
        var m = ChunkMeshes()
        let rows = grid.tileRows(of: key)
        let cols = grid.groups[grid.group(of: key)]
        if !rows.isEmpty && !cols.isEmpty {
            terrain.build(cols: cols.lowerBound, cols.upperBound, rows: rows.lowerBound, rows.upperBound, into: &m.snow)
        }
        for it in items[key] { it.build(self, &m) }
        if ParkLook.bakedLighting {
            m.snow.bake(light, gain: Float(1 / ArtGenerator.snowTextureMean))
            m.lit.bake(light)
            m.props.bake(light)
            m.propsLo.bake(light)
        }
        return m
    }
}

/// Collects items and text requests while laying the park out.
struct ParkLayout {
    let course: Course
    let grid: ChunkGrid
    let landmarks: ParkProps.Landmarks
    let routeColors: [String: SIMD3<Float>]
    var items: [ParkItem] = []
    var texts: [ParkText.Request] = []

    var slope: Float { Float(course.slopeAngle) }

    mutating func add(x: Double, z: Double, _ build: @escaping (ParkContext, inout ChunkMeshes) -> Void) {
        items.append(ParkItem(key: grid.key(x: x, z: z), build: build))
    }

    /// Registers a text for the atlas and returns its request (look it up with
    /// `ctx.text.entry` when building).
    mutating func text(_ s: String, bg: RGB, fg: RGB, style: ParkText.Style) -> ParkText.Request {
        let r = ParkText.Request(text: s, bg: bg, fg: fg, style: style)
        texts.append(r)
        return r
    }

    func ground(_ x: Double, _ z: Double) -> Double { ParkTerrain.height(course, pads: landmarks.pads, x: x, z: z) }

    func routeColor(_ routes: [String], line: ParkLine?) -> SIMD3<Float> {
        for r in routes { if let c = routeColors[r] { return c } }
        return ParkLook.lineColor(line)
    }
}

/// Results of one concurrent batch (each slot written by exactly one worker).
private final class ChunkSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [ChunkMeshes?]
    init(count: Int) { slots = Array(repeating: nil, count: count) }
    func set(_ i: Int, _ m: ChunkMeshes) {
        lock.lock()
        slots[i] = m
        lock.unlock()
    }
    var values: [ChunkMeshes?] {
        lock.lock()
        defer { lock.unlock() }
        return slots
    }
}

/// Owns the park's SceneKit nodes. Builds the chunks around the start right
/// away and the rest on background threads; finished chunks are attached a
/// few per frame from the render thread (`update()`).
final class ParkRenderer {
    struct Stats {
        var chunks = 0
        var nodes = 0
        var triangles = 0
        var propTrianglesLo = 0
        var syncBuildSeconds = 0.0
        var totalBuildSeconds = 0.0
    }

    let root = SCNNode()
    let context: ParkContext
    private let litMaterial = ParkLook.vertexLit()
    private let glowMaterial = ParkLook.vertexGlow()
    private let snowMaterial = ParkLook.snowMaterial(ArtGenerator.snowTexture().uiImage())
    private let textMaterial: SCNMaterial
    private let lock = NSLock()
    private var ready: [(Int, ChunkNodes)] = []
    private var cancelled = false
    private(set) var stats = Stats()
    private var attached = 0
    private let startTime = Date()

    /// Distances (m from the camera) where props switch to their far version / text disappears.
    static let propLOD: CGFloat = 115
    static let textLOD: CGFloat = 170

    /// Nodes of a built chunk (created off the render thread, attached on it).
    struct ChunkNodes {
        var nodes: [SCNNode]
        var triangles: Int
        var propTrianglesLo: Int
    }

    /// - Parameter syncDistance: chunks whose top is within this many metres
    ///   below the start are built before init returns.
    init(course: Course, syncDistance: Double = 150, background: Bool = true) {
        let t0 = Date()
        context = ParkContext(course: course)
        textMaterial = ParkLook.textMaterial(context.text.image())
        root.name = "park"
        let g = context.grid
        var syncKeys: [Int] = []
        var rest: [Int] = []
        for r in 0..<g.chunkRows {
            let near = g.zTop(ofRow: r) > course.startZ - syncDistance
            for gi in 0..<g.groups.count {
                let k = g.key(row: r, group: gi)
                if near { syncKeys.append(k) } else { rest.append(k) }
            }
        }
        if !background { syncKeys += rest; rest = [] }
        for k in syncKeys {
            let n = makeNodes(context.buildChunk(k), key: k)
            attach(n)
        }
        stats.syncBuildSeconds = Date().timeIntervalSince(t0)
        stats.totalBuildSeconds = stats.syncBuildSeconds
        guard !rest.isEmpty else { return }
        // Background: rows in downhill order, several chunks at once.
        let ctx = context
        let todo = rest
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let batch = 6
            var i = 0
            while i < todo.count {
                if self?.isCancelled ?? true { return }
                let keys = Array(todo[i..<min(todo.count, i + batch)])
                let slots = ChunkSlots(count: keys.count)
                DispatchQueue.concurrentPerform(iterations: keys.count) { j in
                    slots.set(j, ctx.buildChunk(keys[j]))
                }
                let built = slots.values
                guard let s = self else { return }
                for (j, k) in keys.enumerated() {
                    if let m = built[j] { s.enqueue(s.makeNodes(m, key: k), key: k) }
                }
                i += batch
            }
            self?.finishBackground()
        }
    }

    deinit { cancel() }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private func enqueue(_ n: ChunkNodes, key: Int) {
        lock.lock()
        ready.append((key, n))
        lock.unlock()
    }

    private func finishBackground() {
        lock.lock()
        stats.totalBuildSeconds = Date().timeIntervalSince(startTime)
        lock.unlock()
    }

    /// Attach up to `maxPerFrame` finished chunks. Call from the render thread.
    func update(maxPerFrame: Int = 3) {
        lock.lock()
        guard !ready.isEmpty else { lock.unlock(); return }
        let n = min(maxPerFrame, ready.count)
        let take = Array(ready.prefix(n))
        ready.removeFirst(n)
        lock.unlock()
        for (_, c) in take { attach(c) }
    }

    /// True once every chunk is in the scene.
    var isComplete: Bool {
        lock.lock()
        defer { lock.unlock() }
        return attached == context.grid.count && ready.isEmpty
    }

    private func attach(_ c: ChunkNodes) {
        for n in c.nodes { root.addChildNode(n) }
        lock.lock()
        attached += 1
        stats.chunks += 1
        stats.nodes += c.nodes.count
        stats.triangles += c.triangles
        stats.propTrianglesLo += c.propTrianglesLo
        lock.unlock()
    }

    /// SceneKit objects for a chunk (safe off the render thread: nothing here is
    /// in the scene yet).
    private func makeNodes(_ m: ChunkMeshes, key: Int) -> ChunkNodes {
        var nodes: [SCNNode] = []
        func node(_ g: SCNGeometry, _ name: String) {
            let n = SCNNode(geometry: g)
            n.name = "\(name)-\(key)"
            n.castsShadow = false
            nodes.append(n)
        }
        if !m.snow.isEmpty { node(m.snow.geometry(material: snowMaterial), "snow") }
        if !m.lit.isEmpty { node(m.lit.geometry(material: litMaterial), "park") }
        if !m.props.isEmpty {
            let g = m.props.geometry(material: litMaterial)
            let lo = m.propsLo.isEmpty ? nil : m.propsLo.geometry(material: litMaterial)
            g.levelsOfDetail = [SCNLevelOfDetail(geometry: lo, worldSpaceDistance: ParkRenderer.propLOD)]
            node(g, "props")
        }
        if !m.glow.isEmpty { node(m.glow.geometry(material: glowMaterial), "glow") }
        if !m.text.isEmpty {
            let g = m.text.geometry(material: textMaterial)
            g.levelsOfDetail = [SCNLevelOfDetail(geometry: nil, worldSpaceDistance: ParkRenderer.textLOD)]
            node(g, "text")
        }
        return ChunkNodes(nodes: nodes, triangles: m.triangleCount, propTrianglesLo: m.propsLo.triangleCount)
    }
}
