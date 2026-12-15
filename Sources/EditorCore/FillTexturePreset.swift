import Foundation

/// Original larkdraw pattern tiles. The PNG is generated from the parameters
/// below and embedded in the document when a preset is selected; no Sketch
/// application resources are bundled or required at runtime.
public struct FillTexturePreset: Identifiable, Hashable, Sendable {
    public enum ID: String, CaseIterable, Codable, Sendable {
        case checker
        case fineGrain
        case mediumGrain
        case darkGrain
        case colorGrain
    }

    public let id: ID
    public let title: String
    public let fileName: String

    public static let all: [FillTexturePreset] = [
        .init(id: .checker, title: "棋盘", fileName: "larkdraw-checker.png"),
        .init(id: .fineGrain, title: "细颗粒", fileName: "larkdraw-fine-grain.png"),
        .init(id: .mediumGrain, title: "中颗粒", fileName: "larkdraw-medium-grain.png"),
        .init(id: .darkGrain, title: "深颗粒", fileName: "larkdraw-dark-grain.png"),
        .init(id: .colorGrain, title: "彩色颗粒", fileName: "larkdraw-color-grain.png")
    ]

    public var imageData: ImageData {
        ImageData(fileName: fileName, data: Self.pngData(for: id), contentMode: .tile)
    }

    public static func pngData(for id: ID) -> Data {
        generated[id]!
    }

    private static let generated: [ID: Data] = Dictionary(uniqueKeysWithValues: ID.allCases.map { ($0, makePNG(for: $0)) })

    private static func makePNG(for id: ID) -> Data {
        let width = 128
        let height = 128
        var scanlines = Data(capacity: height * (width * 4 + 1))
        for y in 0..<height {
            scanlines.append(0) // PNG filter: None
            for x in 0..<width {
                let rgba: (UInt8, UInt8, UInt8, UInt8)
                if id == .checker {
                    let light = ((x / 16) + (y / 16)).isMultiple(of: 2)
                    rgba = light ? (238, 243, 255, 255) : (91, 116, 174, 255)
                } else {
                    let value = latticeNoise(x: x, y: y, seed: seed(for: id))
                    switch id {
                    case .fineGrain:
                        let v = UInt8(218 + Int(value * 30))
                        rgba = (v, UInt8(min(255, Int(v) + 4)), UInt8(min(255, Int(v) + 10)), 255)
                    case .mediumGrain:
                        let v = UInt8(92 + Int(value * 100))
                        rgba = (v, UInt8(min(255, Int(v) + 8)), UInt8(min(255, Int(v) + 19)), 255)
                    case .darkGrain:
                        let v = UInt8(20 + Int(value * 55))
                        rgba = (v, UInt8(min(255, Int(v) + 11)), UInt8(min(255, Int(v) + 29)), 255)
                    case .colorGrain:
                        let r = sample(x: x, y: y, seed: seed(for: id) &+ 0x9E3779B97F4A7C15)
                        let g = sample(x: x, y: y, seed: seed(for: id) &+ 0xBF58476D1CE4E5B9)
                        let b = sample(x: x, y: y, seed: seed(for: id) &+ 0x94D049BB133111EB)
                        rgba = (UInt8(72 + r * 150), UInt8(76 + g * 145), UInt8(92 + b * 135), 255)
                    case .checker: rgba = (0, 0, 0, 0)
                    }
                }
                scanlines.append(contentsOf: [rgba.0, rgba.1, rgba.2, rgba.3])
            }
        }

        var output = Data([137, 80, 78, 71, 13, 10, 26, 10])
        var header = Data()
        header.appendBigEndian(UInt32(width))
        header.appendBigEndian(UInt32(height))
        header.append(contentsOf: [8, 6, 0, 0, 0]) // 8-bit RGBA
        output.appendPNGChunk(type: "IHDR", payload: header)
        output.appendPNGChunk(type: "IDAT", payload: zlibStored(scanlines))
        output.appendPNGChunk(type: "IEND", payload: Data())
        return output
    }

    private static func seed(for id: ID) -> UInt64 {
        id.rawValue.utf8.reduce(14695981039346656037) { ($0 ^ UInt64($1)) &* 1099511628211 }
    }

    private static func latticeNoise(x: Int, y: Int, seed: UInt64) -> Double {
        sample(x: x, y: y, seed: seed)
    }

    private static func sample(x: Int, y: Int, seed: UInt64) -> Double {
        let grid = 64.0
        let px = Double(x) * grid / 128
        let py = Double(y) * grid / 128
        let ix = Int(floor(px)), iy = Int(floor(py))
        let fx = px - Double(ix), fy = py - Double(iy)
        func fade(_ t: Double) -> Double { t * t * (3 - 2 * t) }
        let sx = fade(fx), sy = fade(fy)
        func lattice(_ x: Int, _ y: Int) -> Double {
            var z = seed ^ (UInt64(x & 63) &* 0x9E3779B97F4A7C15) ^ (UInt64(y & 63) &* 0xBF58476D1CE4E5B9)
            z ^= z >> 30; z &*= 0xBF58476D1CE4E5B9
            z ^= z >> 27; z &*= 0x94D049BB133111EB
            z ^= z >> 31
            return Double(z >> 11) / Double(UInt64.max >> 11)
        }
        let top = lattice(ix, iy) * (1 - sx) + lattice(ix + 1, iy) * sx
        let bottom = lattice(ix, iy + 1) * (1 - sx) + lattice(ix + 1, iy + 1) * sx
        return top * (1 - sy) + bottom * sy
    }

    private static func zlibStored(_ data: Data) -> Data {
        var result = Data([0x78, 0x01])
        var offset = 0
        while offset < data.count {
            let count = min(65_535, data.count - offset)
            let isFinal = offset + count == data.count
            result.append(isFinal ? 1 : 0)
            let length = UInt16(count)
            result.append(UInt8(length & 0xFF)); result.append(UInt8(length >> 8))
            let inverse = ~length
            result.append(UInt8(inverse & 0xFF)); result.append(UInt8(inverse >> 8))
            result.append(data.subdata(in: offset..<(offset + count)))
            offset += count
        }
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65_521; b = (b + a) % 65_521 }
        result.appendBigEndian((b << 16) | a)
        return result
    }
}

private extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xFF)); append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF)); append(UInt8(value & 0xFF))
    }

    mutating func appendPNGChunk(type: String, payload: Data) {
        appendBigEndian(UInt32(payload.count))
        let typeBytes = Data(type.utf8)
        append(typeBytes); append(payload)
        var crc = UInt32(0xFFFFFFFF)
        for byte in typeBytes + payload {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1 }
        }
        appendBigEndian(crc ^ 0xFFFFFFFF)
    }
}
