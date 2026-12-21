import Foundation

/// Minimal PNG writer (RGB8) with a small LZ77 + fixed-Huffman deflate, so the
/// preview needs no zlib / image libraries. Pixel art compresses very well.
enum PNG {
    static func write(_ path: String, width w: Int, height h: Int, rgb: [UInt8]) throws {
        var raw = [UInt8]()
        raw.reserveCapacity((w * 3 + 1) * h)
        for y in 0..<h {
            // Filter "up" on rows below the first (helps flat-shaded images a lot).
            if y == 0 {
                raw.append(0)
                raw.append(contentsOf: rgb[0..<(w * 3)])
            } else {
                raw.append(2)
                let o = y * w * 3, p = (y - 1) * w * 3
                for i in 0..<(w * 3) { raw.append(rgb[o + i] &- rgb[p + i]) }
            }
        }
        var out = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var ihdr = [UInt8]()
        be32(&ihdr, UInt32(w)); be32(&ihdr, UInt32(h))
        ihdr += [8, 2, 0, 0, 0]
        chunk(&out, "IHDR", ihdr)
        chunk(&out, "IDAT", zlib(raw))
        chunk(&out, "IEND", [])
        try out.write(to: URL(fileURLWithPath: path))
    }

    private static func be32(_ a: inout [UInt8], _ v: UInt32) {
        a += [UInt8(v >> 24), UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255)]
    }

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private static func chunk(_ out: inout Data, _ type: String, _ body: [UInt8]) {
        var len = [UInt8]()
        be32(&len, UInt32(body.count))
        out.append(contentsOf: len)
        let t = Array(type.utf8)
        var crc: UInt32 = 0xFFFFFFFF
        for b in t + body { crc = crcTable[Int((crc ^ UInt32(b)) & 255)] ^ (crc >> 8) }
        out.append(contentsOf: t)
        out.append(contentsOf: body)
        var c = [UInt8]()
        be32(&c, crc ^ 0xFFFFFFFF)
        out.append(contentsOf: c)
    }

    // MARK: Deflate

    private struct Bits {
        var out: [UInt8] = []
        var acc: UInt32 = 0
        var n: UInt32 = 0
        mutating func put(_ v: UInt32, _ count: UInt32) {
            acc |= v << n
            n += count
            while n >= 8 { out.append(UInt8(acc & 255)); acc >>= 8; n -= 8 }
        }
        /// Huffman codes go MSB first.
        mutating func code(_ c: UInt32, _ len: UInt32) {
            var r: UInt32 = 0
            for i in 0..<len { r |= ((c >> i) & 1) << (len - 1 - i) }
            put(r, len)
        }
        mutating func flush() { if n > 0 { out.append(UInt8(acc & 255)); acc = 0; n = 0 } }
    }

    private static let lenBase: [Int] = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115,
                                         131, 163, 195, 227, 258]
    private static let lenExtra: [UInt32] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase: [Int] = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537,
                                          2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra: [UInt32] = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12,
                                              13, 13]

    private static func lit(_ b: inout Bits, _ v: Int) {
        switch v {
        case 0...143: b.code(UInt32(0x30 + v), 8)
        case 144...255: b.code(UInt32(0x190 + v - 144), 9)
        case 256...279: b.code(UInt32(v - 256), 7)
        default: b.code(UInt32(0xC0 + v - 280), 8)
        }
    }

    static func zlib(_ data: [UInt8]) -> [UInt8] {
        var b = Bits()
        b.out = [0x78, 0x01]
        b.put(1, 1)          // final block
        b.put(1, 2)          // fixed Huffman
        let n = data.count
        let hashSize = 1 << 15, window = 32768
        var head = [Int](repeating: -1, count: hashSize)
        var prev = [Int](repeating: -1, count: n)
        @inline(__always) func hash(_ i: Int) -> Int {
            (Int(data[i]) << 10 ^ Int(data[i + 1]) << 5 ^ Int(data[i + 2])) & (hashSize - 1)
        }
        var i = 0
        while i < n {
            var bestLen = 0, bestDist = 0
            if i + 2 < n {
                let hk = hash(i)
                var cand = head[hk]
                var tries = 48
                while cand >= 0 && i - cand <= window && tries > 0 {
                    var l = 0
                    let maxL = min(258, n - i)
                    while l < maxL && data[cand + l] == data[i + l] { l += 1 }
                    if l > bestLen { bestLen = l; bestDist = i - cand; if l == maxL { break } }
                    cand = prev[cand]
                    tries -= 1
                }
                prev[i] = head[hk]
                head[hk] = i
            }
            if bestLen >= 3 {
                var li = 0
                while li + 1 < lenBase.count && lenBase[li + 1] <= bestLen { li += 1 }
                lit(&b, 257 + li)
                if lenExtra[li] > 0 { b.put(UInt32(bestLen - lenBase[li]), lenExtra[li]) }
                var di = 0
                while di + 1 < distBase.count && distBase[di + 1] <= bestDist { di += 1 }
                b.code(UInt32(di), 5)
                if distExtra[di] > 0 { b.put(UInt32(bestDist - distBase[di]), distExtra[di]) }
                // Index the skipped positions too (cheap, better matches later).
                var k = i + 1
                let end = min(i + bestLen, n - 3)
                while k < end {
                    let hk = hash(k)
                    prev[k] = head[hk]
                    head[hk] = k
                    k += 1
                }
                i += bestLen
            } else {
                lit(&b, Int(data[i]))
                i += 1
            }
        }
        lit(&b, 256)
        b.flush()
        var a: UInt32 = 1, s: UInt32 = 0
        for v in data { a = (a + UInt32(v)) % 65521; s = (s + a) % 65521 }
        let ad = (s << 16) | a
        b.out += [UInt8(ad >> 24), UInt8((ad >> 16) & 255), UInt8((ad >> 8) & 255), UInt8(ad & 255)]
        return b.out
    }
}
