import Foundation
import Metal
import MetalSplatter
import SplatIO
import simd

/// Loads a capture's `points3D.ply` into MetalSplatter, one small round splat per point.
/// MetalSplatter's own PLY reader needs scale, opacity and rotation, which this file does not have.
public enum PointCloudLoader {
    public enum LoadError: LocalizedError, Equatable {
        case unsupportedFormat
        case truncated
        case empty

        public var errorDescription: String? {
            switch self {
            case .unsupportedFormat: "点群ファイルの形式が違います"
            case .truncated: "点群ファイルが壊れています"
            case .empty: "点群に点がありません"
            }
        }
    }

    /// Standard deviation of each splat, in meters. Points are at least 1 cm apart.
    static let pointScale: Float = 0.003

    @concurrent
    public static func loadChunk(url: URL, device: MTLDevice) async throws -> SplatChunk {
        try SplatChunk(device: device, from: parse(Data(contentsOf: url)))
    }

    /// Reads the layout written by `PointCloudPLY`: x y z (float) and red green blue (uchar), little endian.
    static func parse(_ data: Data) throws -> [SplatPoint] {
        guard let headerEnd = data.range(of: Data("end_header\n".utf8)) else { throw LoadError.unsupportedFormat }
        let header = String(decoding: data[data.startIndex..<headerEnd.lowerBound], as: UTF8.self)
            .split(separator: "\n")
        let prefix = "element vertex "
        guard header.count == 9,
              header[0] == "ply", header[1] == "format binary_little_endian 1.0",
              header[2].hasPrefix(prefix), let count = Int(header[2].dropFirst(prefix.count)), count >= 0,
              header[3...] == ["property float x", "property float y", "property float z",
                               "property uchar red", "property uchar green", "property uchar blue"]
        else { throw LoadError.unsupportedFormat }
        guard count > 0 else { throw LoadError.empty }

        let stride = 15
        let body = data[headerEnd.upperBound...]
        guard body.count / stride >= count else { throw LoadError.truncated }

        return body.withUnsafeBytes { bytes in
            func float(_ offset: Int) -> Float {
                Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
            }
            return (0..<count).map { i in
                let o = i * stride
                return SplatPoint(position: SIMD3(float(o), float(o + 4), float(o + 8)),
                                  color: .sRGBUInt8(SIMD3(bytes[o + 12], bytes[o + 13], bytes[o + 14])),
                                  opacity: .linearFloat(1),
                                  scale: .linearFloat(SIMD3(repeating: pointScale)),
                                  rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
            }
        }
    }
}
