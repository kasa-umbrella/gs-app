import Foundation
import simd

/// LiDAR depth of one saved photo, with confidence and color at depth resolution.
/// Kept in `capture/depth/` so the initial point cloud can be rebuilt at any time.
public struct DepthFrame: Sendable {
    public var width: Int
    public var height: Int
    /// Intrinsics at depth resolution.
    public var fx: Float
    public var fy: Float
    public var cx: Float
    public var cy: Float
    public var cameraToWorld: simd_float4x4
    /// Meters along the viewing axis, row-major.
    public var depth: [Float]
    /// ARConfidenceLevel raw values (0 low, 1 medium, 2 high).
    public var confidence: [UInt8]
    /// RGB, 3 bytes per pixel.
    public var rgb: [UInt8]

    public init(width: Int, height: Int, fx: Float, fy: Float, cx: Float, cy: Float,
                cameraToWorld: simd_float4x4, depth: [Float], confidence: [UInt8], rgb: [UInt8]) {
        precondition(depth.count == width * height && confidence.count == width * height && rgb.count == width * height * 3)
        self.width = width
        self.height = height
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
        self.cameraToWorld = cameraToWorld
        self.depth = depth
        self.confidence = confidence
        self.rgb = rgb
    }

    private static let magic: [UInt8] = Array("GSD1".utf8)

    public enum DecodeError: Error { case invalid }

    public func encoded() -> Data {
        var data = Data(capacity: 4 + 8 + 16 + 64 + width * height * 8)
        data.append(contentsOf: Self.magic)
        func put<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        put(UInt32(width).littleEndian)
        put(UInt32(height).littleEndian)
        for v in [fx, fy, cx, cy] { put(v.bitPattern.littleEndian) }
        for row in 0..<4 { for column in 0..<4 { put(cameraToWorld[column][row].bitPattern.littleEndian) } }
        depth.withUnsafeBytes { data.append(contentsOf: $0) }
        data.append(contentsOf: confidence)
        data.append(contentsOf: rgb)
        return data
    }

    public init(data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 92, Array(bytes[0..<4]) == Self.magic else { throw DecodeError.invalid }
        var offset = 4
        func u32() -> UInt32 {
            defer { offset += 4 }
            return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
        }
        func f32() -> Float { Float(bitPattern: u32()) }
        let w = Int(u32()), h = Int(u32())
        let n = w * h
        guard w > 0, h > 0, bytes.count == 92 + n * 4 + n + n * 3 else { throw DecodeError.invalid }
        let fx = f32(), fy = f32(), cx = f32(), cy = f32()
        var m = simd_float4x4()
        for row in 0..<4 { for column in 0..<4 { m[column][row] = f32() } }
        let depth: [Float] = bytes[offset..<(offset + n * 4)].withUnsafeBytes { raw in
            (0..<n).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
        }
        offset += n * 4
        let confidence = Array(bytes[offset..<(offset + n)])
        offset += n
        let rgb = Array(bytes[offset..<(offset + n * 3)])
        self.init(width: w, height: h, fx: fx, fy: fy, cx: cx, cy: cy, cameraToWorld: m,
                  depth: depth, confidence: confidence, rgb: rgb)
    }

    /// World position of pixel (u, v) at depth d.
    @inlinable
    public func worldPoint(u: Float, v: Float, depth d: Float) -> SIMD3<Float> {
        let x = (u - cx) / fx * d
        let y = -(v - cy) / fy * d
        let p = cameraToWorld * SIMD4(x, y, -d, 1)
        return SIMD3(p.x, p.y, p.z)
    }
}
