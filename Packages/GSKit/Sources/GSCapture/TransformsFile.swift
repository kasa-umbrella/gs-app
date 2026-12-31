import Foundation
import GSModel
import simd

/// nerfstudio `transforms.json`, the dataset format msplat reads.
/// Intrinsics are written per frame because autofocus changes them between photos.
public struct TransformsFile: Codable, Sendable, Equatable {
    public var w: Int
    public var h: Int
    public var plyFilePath: String
    public var frames: [Frame]

    public struct Frame: Codable, Sendable, Equatable {
        public var filePath: String
        public var flX: Float
        public var flY: Float
        public var cx: Float
        public var cy: Float
        /// 4x4 camera-to-world, rows (OpenGL camera convention, as ARKit uses).
        public var transformMatrix: [[Float]]
        /// Depth measured with the photo. Only the training dataset has it.
        public var depthFilePath: String?

        enum CodingKeys: String, CodingKey {
            case filePath = "file_path"
            case flX = "fl_x"
            case flY = "fl_y"
            case cx
            case cy
            case transformMatrix = "transform_matrix"
            case depthFilePath = "depth_file_path"
        }

        public init(filePath: String, flX: Float, flY: Float, cx: Float, cy: Float, cameraToWorld: simd_float4x4) {
            self.filePath = filePath
            self.flX = flX
            self.flY = flY
            self.cx = cx
            self.cy = cy
            self.transformMatrix = (0..<4).map { row in (0..<4).map { column in cameraToWorld[column][row] } }
        }

        public var cameraToWorld: simd_float4x4 {
            var m = simd_float4x4()
            for row in 0..<4 {
                for column in 0..<4 {
                    m[column][row] = transformMatrix[row][column]
                }
            }
            return m
        }
    }

    enum CodingKeys: String, CodingKey {
        case w
        case h
        case plyFilePath = "ply_file_path"
        case frames
    }

    public init(w: Int, h: Int, frames: [Frame] = []) {
        self.w = w
        self.h = h
        self.plyFilePath = "points3D.ply"
        self.frames = frames
    }

    public static func read(from url: URL) throws -> TransformsFile {
        try JSONDecoder().decode(TransformsFile.self, from: Data(contentsOf: url))
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try SceneStore.write(encoder.encode(self), to: url)
    }
}
