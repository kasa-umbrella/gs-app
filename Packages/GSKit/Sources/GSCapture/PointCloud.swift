import Foundation
import GSModel
import simd

public struct ColoredPoint: Sendable, Equatable {
    public var position: SIMD3<Float>
    public var color: SIMD3<UInt8>

    public init(position: SIMD3<Float>, color: SIMD3<UInt8>) {
        self.position = position
        self.color = color
    }
}

/// Builds msplat's initial point cloud from LiDAR depth.
/// Points are merged on a 1 cm voxel grid; while more than `maxPoints` remain the voxel size doubles.
public struct PointCloudBuilder: Sendable {
    public var voxelSize: Float = 0.01
    public var maxPoints: Int = 100_000
    public var minDepth: Float = 0.1
    public var maxDepth: Float = 4.0
    /// Use every n-th depth pixel in each direction.
    public var pixelStride: Int = 2

    public init() {}

    struct Cell {
        var sum: SIMD3<Float>
        var color: SIMD3<UInt32>
        var count: UInt32
    }

    static func key(_ p: SIMD3<Float>, _ size: Float) -> Int64 {
        let q = (p / size).rounded(.down)
        let x = Int64(Int32(clamping: Int(q.x))) & 0x1FFFFF
        let y = Int64(Int32(clamping: Int(q.y))) & 0x1FFFFF
        let z = Int64(Int32(clamping: Int(q.z))) & 0x1FFFFF
        return x | y << 21 | z << 42
    }

    public func build(frames: some Sequence<DepthFrame>) -> [ColoredPoint] {
        var cells: [Int64: Cell] = [:]
        for frame in frames {
            for v in stride(from: 0, to: frame.height, by: pixelStride) {
                for u in stride(from: 0, to: frame.width, by: pixelStride) {
                    let i = v * frame.width + u
                    let d = frame.depth[i]
                    guard frame.confidence[i] >= 2, d >= minDepth, d <= maxDepth, d.isFinite else { continue }
                    let p = frame.worldPoint(u: Float(u) + 0.5, v: Float(v) + 0.5, depth: d)
                    let c = SIMD3<UInt32>(UInt32(frame.rgb[i * 3]), UInt32(frame.rgb[i * 3 + 1]), UInt32(frame.rgb[i * 3 + 2]))
                    cells[Self.key(p, voxelSize), default: Cell(sum: .zero, color: .zero, count: 0)].add(p, c, 1)
                }
            }
        }
        var size = voxelSize
        while cells.count > maxPoints {
            size *= 2
            var coarser: [Int64: Cell] = [:]
            coarser.reserveCapacity(cells.count / 4)
            for cell in cells.values {
                let center = cell.sum / Float(cell.count)
                coarser[Self.key(center, size), default: Cell(sum: .zero, color: .zero, count: 0)].merge(cell)
            }
            cells = coarser
        }
        return cells.values.map { cell in
            let n = Float(cell.count)
            let c = cell.color / cell.count
            return ColoredPoint(position: cell.sum / n, color: SIMD3(UInt8(c.x), UInt8(c.y), UInt8(c.z)))
        }
    }
}

extension PointCloudBuilder.Cell {
    mutating func add(_ p: SIMD3<Float>, _ c: SIMD3<UInt32>, _ n: UInt32) {
        sum += p
        color &+= c
        count += n
    }

    mutating func merge(_ other: Self) {
        sum += other.sum
        color &+= other.color
        count += other.count
    }
}

/// Writes points as `binary_little_endian` PLY with x y z (float) and red green blue (uchar).
public enum PointCloudPLY {
    public static func encode(_ points: [ColoredPoint]) -> Data {
        var data = Data()
        let header = """
        ply
        format binary_little_endian 1.0
        element vertex \(points.count)
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        end_header

        """
        data.append(Data(header.utf8))
        data.reserveCapacity(data.count + points.count * 15)
        for point in points {
            for v in [point.position.x, point.position.y, point.position.z] {
                withUnsafeBytes(of: v.bitPattern.littleEndian) { data.append(contentsOf: $0) }
            }
            data.append(contentsOf: [point.color.x, point.color.y, point.color.z])
        }
        return data
    }

    /// Adds points to the end of a file made by `encode`.
    public static func appending(_ points: [ColoredPoint], to ply: Data) throws -> Data {
        let end = Data("end_header\n".utf8)
        let prefix = "element vertex "
        guard let headerEnd = ply.range(of: end)?.upperBound,
              let line = String(decoding: ply[..<headerEnd], as: UTF8.self).split(separator: "\n").first(where: { $0.hasPrefix(prefix) }),
              let count = Int(line.dropFirst(prefix.count)),
              ply.distance(from: headerEnd, to: ply.endIndex) == count * 15
        else { throw CocoaError(.fileReadCorruptFile) }
        let added = encode(points)
        let addedBody = added[added.range(of: end)!.upperBound...]
        let header = String(decoding: ply[..<headerEnd], as: UTF8.self)
            .replacingOccurrences(of: line, with: "\(prefix)\(count + points.count)")
        return Data(header.utf8) + ply[headerEnd...] + addedBody
    }

    public static func write(_ points: [ColoredPoint], to url: URL) throws {
        try SceneStore.write(encode(points), to: url)
    }
}
