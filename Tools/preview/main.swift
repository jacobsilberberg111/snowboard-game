import Foundation

// PhoneShred park preview: renders the real park meshes (the same builders the
// game uses) with a software rasterizer. See README.md.

struct Options {
    var park = "standard"
    var out = "previews"
    var tag = ""
    var width = 320
    var height = 570
    var scale = 2
    var chase = true
    var map = true
    var points = [0.1, 0.32, 0.55, 0.8]
    var routes: [String] = []
    var lambert = false
    var at: [(x: Double, z: Double, heading: Double?)] = []
    var mapScale = 0.5
    var strip = 700.0
    var checkSigns = true
}

func parseOptions() -> Options {
    var o = Options()
    var args = Array(CommandLine.arguments.dropFirst())
    func next() -> String { args.isEmpty ? "" : args.removeFirst() }
    while !args.isEmpty {
        let a = next()
        switch a {
        case "--park": o.park = next()
        case "--out": o.out = next()
        case "--tag": o.tag = next()
        case "--size":
            let p = next().split(separator: "x").compactMap { Int($0) }
            if p.count == 2 { o.width = p[0]; o.height = p[1] }
        case "--scale": o.scale = max(1, Int(next()) ?? 2)
        case "--no-chase": o.chase = false
        case "--no-map": o.map = false
        case "--map-only": o.chase = false; o.map = true
        case "--points": o.points = next().split(separator: ",").compactMap { Double($0) }
        case "--route": o.routes.append(next())
        case "--lambert": o.lambert = true
        case "--at":
            // x,z[,headingDegrees]
            let p = next().split(separator: ",").compactMap { Double($0) }
            if p.count >= 2 { o.at.append((p[0], p[1], p.count > 2 ? p[2] * .pi / 180 : nil)) }
        case "--map-scale": o.mapScale = Double(next()) ?? 0.5
        case "--strip": o.strip = Double(next()) ?? 700
        case "--no-signs": o.checkSigns = false
        case "-h", "--help":
            print("""
            usage: preview [--park standard|testPark|auroraPeak] [--out DIR] [--tag NAME] [--size WxH] [--scale K]
                           [--points f1,f2,...] [--route ID]... [--at x,z[,headingDeg]]... [--no-chase] [--no-map]
                           [--map-only] [--map-scale M_PER_PX] [--strip METRES] [--lambert] [--no-signs]
            """)
            exit(0)
        default:
            print("unknown option \(a)")
            exit(2)
        }
    }
    return o
}

let opt = parseOptions()
let course: Course
switch opt.park {
case "testPark", "test": course = .testPark
case "auroraPeak", "aurora": course = .auroraPeak
default: course = .standard
}
let parkName = opt.park == "standard" ? "starfall" : opt.park
let outDir = opt.out + "/" + parkName
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
func outPath(_ name: String) -> String { outDir + "/" + (opt.tag.isEmpty ? "" : opt.tag + "_") + name + ".png" }

// MARK: Build the park exactly like ParkRenderer does

let t0 = Date()
let ctx = ParkContext(course: course)
var batches: [Batch] = []
var triTotal = 0
let bakedMain = !opt.lambert && ParkLook.bakedLighting
for k in 0..<ctx.grid.count {
    let m = ctx.buildChunk(k)
    triTotal += m.triangleCount
    let litShading: Batch.Shading = bakedMain ? .baked : .lambert
    if !m.snow.isEmpty {
        var b = Batch(pos: m.snow.pos, col: m.snow.col, nrm: m.snow.nrm, uv: m.snow.uv, shading: litShading)
        b.grain = bakedMain && m.snow.uv.count == m.snow.pos.count / 3 * 2
        batches.append(b)
    }
    if !m.lit.isEmpty {
        batches.append(Batch(pos: m.lit.pos, col: m.lit.col, nrm: m.lit.nrm, uv: [], shading: litShading))
    }
    if !m.props.isEmpty {
        var b = Batch(pos: m.props.pos, col: m.props.col, nrm: m.props.nrm, uv: [], shading: litShading)
        b.lodDistance = Float(ParkRenderer.propLOD)
        if !m.propsLo.isEmpty {
            b.lo = [Batch(pos: m.propsLo.pos, col: m.propsLo.col, nrm: m.propsLo.nrm, uv: [], shading: litShading)]
        }
        batches.append(b)
    }
    if !m.glow.isEmpty { batches.append(Batch(pos: m.glow.pos, col: m.glow.col, nrm: m.glow.nrm, uv: [], shading: .baked)) }
    if !m.text.isEmpty {
        var b = Batch(pos: m.text.pos, col: [], nrm: m.text.nrm, uv: m.text.uv, shading: .textured)
        b.doubleSided = false
        b.hideBeyond = Float(ParkRenderer.textLOD)
        batches.append(b)
    }
}
for i in batches.indices { batches[i].computeBounds() }
print(String(format: "built %@: %d chunks, %d triangles, %d batches in %.2f s", parkName, ctx.grid.count, triTotal,
             batches.count, Date().timeIntervalSince(t0)))

let skyCanvas = ArtGenerator.skyPanorama()
let sky = Texture(width: skyCanvas.width, height: skyCanvas.height, rgba: skyCanvas.pixels)
let atlas = Texture(width: ctx.text.canvas.width, height: ctx.text.canvas.height, rgba: ctx.text.canvas.pixels)
let atmo = ArtGenerator.atmosphere
let grainCanvas = ArtGenerator.snowTexture()
let grainMips = mipChain(Texture(width: grainCanvas.width, height: grainCanvas.height, rgba: grainCanvas.pixels))

func makeRaster(_ w: Int, _ h: Int) -> Raster {
    let r = Raster(width: w, height: h)
    r.slope = Float(course.slopeAngle)
    r.atlas = atlas
    r.grainMips = grainMips
    r.lighting.fogStart = Float(atmo.fogStart)
    r.lighting.fogEnd = Float(atmo.fogEnd)
    r.lighting.zFar = Float(atmo.zFar)
    r.lighting.fogColor = SIMD3<Float>(Float(atmo.fog.r), Float(atmo.fog.g), Float(atmo.fog.b)) / 255
    if bakedMain {
        let s = atmo.sunDirection
        r.lighting.lightDir = -SIMD3<Float>(Float(s.x), Float(s.y), Float(s.z))
        r.lighting.lightColor = SIMD3<Float>(Float(atmo.sunLight.r), Float(atmo.sunLight.g), Float(atmo.sunLight.b)) / 255
        r.lighting.ambient = SIMD3<Float>(Float(atmo.ambientLight.r), Float(atmo.ambientLight.g), Float(atmo.ambientLight.b)) / 255
    }
    return r
}

/// Stand-in rider (the real one is SceneKit primitives): board + body for scale.
func riderBatch(at p: SIMD3<Float>, heading h: Float, up: SIMD3<Float>) -> Batch {
    var m = ParkMesh()
    let f = PropFrame(origin: p, rotation: simd_quatf(from: SIMD3<Float>(0, 1, 0), to: up) * simd_quatf(angle: -h, axis: SIMD3<Float>(0, 1, 0)))
    m.box(f, center: SIMD3<Float>(0, 0.03, 0), size: SIMD3<Float>(0.28, 0.04, 1.55), color: ParkLook.c(1.0, 0.18, 0.55))
    m.box(f, center: SIMD3<Float>(0, 0.5, 0), size: SIMD3<Float>(0.2, 0.85, 0.42), color: ParkLook.c(0.12, 0.16, 0.38))
    m.box(f, center: SIMD3<Float>(0, 1.15, 0), size: SIMD3<Float>(0.26, 0.56, 0.44), color: ParkLook.c(1.0, 0.45, 0.2))
    m.box(f, center: SIMD3<Float>(0, 1.6, 0), size: SIMD3<Float>(0.26, 0.28, 0.26), color: ParkLook.c(0.1, 0.72, 0.7))
    var b = Batch(pos: m.pos, col: m.col, nrm: m.nrm, uv: [], shading: .lambert)
    b.computeBounds()
    return b
}

func save(_ r: Raster, _ name: String, scale: Int) {
    let path = outPath(name)
    do {
        try PNG.write(path, width: r.w * scale, height: r.h * scale, rgb: r.bytes(scale: scale))
        print("  wrote \(path)")
    } catch { print("  failed \(path): \(error)") }
}

/// The in-game chase camera (GameWorld.updateCamera, normal mode, ~18 m/s).
func chase(x: Double, z: Double, heading: Double, name: String) {
    let speed: Float = 18
    let up = SIMD3<Float>(0, Float(cos(course.slopeAngle)), Float(sin(course.slopeAngle)))
    let gy = Float(ctx.ground(x, z))
    let rider = SIMD3<Float>(Float(x), gy, Float(z))
    let dir = SIMD3<Float>(Float(sin(heading)), 0, Float(-cos(heading)))
    let back: Float = 3.9 + min(speed, 28) * 0.04
    var eye = rider - dir * back + up * 1.55
    let look = rider + dir * 4 + up * 0.5
    let need = Float(ctx.ground(Double(eye.x), Double(eye.z))) + 0.9 - eye.y
    if need > 0 { eye += up * need }
    if ProcessInfo.processInfo.environment["PREVIEW_DEBUG"] != nil { print("  \(name): rider \(rider) eye \(eye) look \(look)") }
    let r = makeRaster(opt.width, opt.height)
    r.setCamera(PreviewCamera(eye: eye, target: look, up: up, fovY: 64 + speed * 0.75))
    r.clearSky(sky)
    for b in batches { r.draw(b) }
    let n = course.surfaceNormal(x: x, z: z, eps: 0.3)
    r.draw(riderBatch(at: rider, heading: Float(heading), up: SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z))))
    save(r, name, scale: opt.scale)
}

let t1 = Date()
if opt.chase {
    for (i, a) in opt.at.enumerated() {
        let h = a.heading ?? 0
        chase(x: a.x, z: a.z, heading: h, name: "at\(i)_\(Int(a.x))_\(Int(a.z))")
    }
    if opt.at.isEmpty {
        for g in course.guides {
            guard let route = course.route(g.routeID) else { continue }
            if !opt.routes.isEmpty && !opt.routes.contains(route.id) { continue }
            guard let zTop = g.points.first?.z, let zBot = g.points.last?.z else { continue }
            for (k, f) in opt.points.enumerated() {
                let z = zTop + (zBot - zTop) * f
                let x = g.x(atZ: z)
                let dx = g.x(atZ: z - 3) - g.x(atZ: z + 3)
                let heading = atan2(dx, 6.0)
                chase(x: x, z: z, heading: heading, name: "chase_\(route.id)_\(k)")
            }
        }
    }
}

// MARK: Top-down map

if opt.map {
    let W = ParkTerrain.meshHalfWidth(course)
    let zTop = ParkTerrain.zTop(course), zBot = ParkTerrain.zBottom(course)
    let mpp = opt.mapScale
    let stripLen = opt.strip
    let strips = max(1, Int(((zTop - zBot) / stripLen).rounded(.up)))
    let sw = Int((2 * W / mpp).rounded(.up)), sh = Int((stripLen / mpp).rounded(.up))
    let gap = 8
    let full = Raster(width: strips * sw + (strips - 1) * gap, height: sh)
    for i in full.color.indices { full.color[i] = SIMD3<Float>(0.08, 0.09, 0.16) }
    let signBoxes = opt.checkSigns ? ParkProps.signReport(course).boxes : []
    for s in 0..<strips {
        let z0 = zTop - Double(s) * stripLen
        let r = makeRaster(sw, sh)
        r.setCamera(PreviewCamera(eye: SIMD3<Float>(0, 500, Float(z0)), target: SIMD3<Float>(0, 0, Float(z0)),
                                  up: SIMD3<Float>(0, 0, -1),
                                  ortho: (x0: Float(-W), z0: Float(z0), metersPerPixel: Float(mpp))))
        r.clearSky(nil)
        for i in r.color.indices { r.color[i] = SIMD3<Float>(0.08, 0.09, 0.16) }
        for b in batches where b.shading != .textured {
            let bz = Double(b.center.z)
            if bz - Double(b.radius) > z0 || bz + Double(b.radius) < z0 - stripLen { continue }
            r.draw(b)
        }
        func px(_ x: Double, _ z: Double) -> (Float, Float) { (Float((x + W) / mpp), Float((z0 - z) / mpp)) }
        // Route lines.
        for g in course.guides {
            let col = course.route(g.routeID).map { ParkLook.c($0.color) } ?? ParkLook.lineColor(g.line)
            var z = min(z0, g.points.first?.z ?? z0)
            let zEnd = max(z0 - stripLen, g.points.last?.z ?? z0)
            var prev: (Float, Float)?
            while z >= zEnd {
                let p = px(g.x(atZ: z), z)
                if let q = prev { r.line(q.0, q.1, p.0, p.1, col) }
                prev = p
                z -= 2
            }
        }
        // Sign / banner / arch footprints: white = fine, red = overlapping.
        for b in signBoxes {
            let col = b.overlapping ? SIMD3<Float>(1, 0.1, 0.1) : SIMD3<Float>(1, 1, 1)
            let cs = b.corners.map { px($0.x, $0.z) }
            for k in 0..<cs.count { let a = cs[k], c = cs[(k + 1) % cs.count]; r.line(a.0, a.1, c.0, c.1, col) }
        }
        for y in 0..<sh { for x in 0..<sw { full.color[y * full.w + s * (sw + gap) + x] = r.color[y * sw + x] } }
    }
    save(full, "map", scale: 1)
}

if opt.checkSigns {
    let rep = ParkProps.signReport(course)
    print("signs: \(rep.boxes.count) sign/banner/arch boxes, \(rep.overlaps) overlapping pairs, \(rep.onLine) on a riding line")
    for d in rep.details.prefix(30) { print("   " + d) }
}
print(String(format: "rendered in %.2f s", Date().timeIntervalSince(t1)))
