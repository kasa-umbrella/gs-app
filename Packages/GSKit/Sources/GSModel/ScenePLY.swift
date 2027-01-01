import Foundation
import simd

/// Copies the part of a scene.ply inside a range. Splats are copied byte for byte.
public enum ScenePLY {
    public enum CropError: LocalizedError {
        case unsupportedFormat

        public var errorDescription: String? { "GSファイルの形式が違います" }
    }

    /// Reads the layout msplat writes: binary little endian, only float properties, starting with x y z.
    public static func crop(_ data: Data, to range: SceneRange) throws -> Data {
        guard let headerEnd = data.range(of: Data("end_header\n".utf8)) else { throw CropError.unsupportedFormat }
        var header = String(decoding: data[data.startIndex..<headerEnd.lowerBound], as: UTF8.self)
            .split(separator: "\n").map(String.init)
        let prefix = "element vertex "
        let properties = header.filter { $0.hasPrefix("property ") }
        guard header.first == "ply", header.contains("format binary_little_endian 1.0"),
              header.count(where: { $0.hasPrefix("element ") }) == 1,
              let countLine = header.firstIndex(where: { $0.hasPrefix(prefix) }),
              let count = Int(header[countLine].dropFirst(prefix.count)), count >= 0,
              properties.allSatisfy({ $0.hasPrefix("property float ") }),
              properties.prefix(3) == ["property float x", "property float y", "property float z"]
        else { throw CropError.unsupportedFormat }

        let stride = properties.count * 4
        let body = data[headerEnd.upperBound...]
        guard body.count / stride >= count else { throw CropError.unsupportedFormat }

        var kept = Data()
        var keptCount = 0
        body.withUnsafeBytes { bytes in
            func float(_ offset: Int) -> Float {
                Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
            }
            for i in 0..<count {
                let o = i * stride
                guard range.contains(SIMD3(float(o), float(o + 4), float(o + 8))) else { continue }
                kept.append(contentsOf: bytes[o..<(o + stride)])
                keptCount += 1
            }
        }
        header[countLine] = prefix + String(keptCount)
        return Data((header.joined(separator: "\n") + "\nend_header\n").utf8) + kept
    }
}
