import Foundation
import GSModel
import simd

/// Writes photos, depth and `transforms.json` into a scene's `capture/` folder.
/// Not thread-safe: use it from one serial queue.
public final class CaptureWriter {
    public let store: SceneStore
    public let sceneID: UUID
    private var transforms: TransformsFile?

    public init(store: SceneStore, sceneID: UUID) {
        self.store = store
        self.sceneID = sceneID
    }

    public var frameCount: Int { transforms?.frames.count ?? 0 }

    /// Saves one photo. Returns the number of photos saved so far.
    @discardableResult
    public func append(jpeg: Data, imageWidth: Int, imageHeight: Int,
                       fx: Float, fy: Float, cx: Float, cy: Float,
                       cameraToWorld: simd_float4x4, depth: DepthFrame) throws -> Int {
        var file = transforms ?? TransformsFile(w: imageWidth, h: imageHeight)
        let index = file.frames.count + 1
        let imageName = SceneStore.imageFileName(index: index)
        try SceneStore.write(jpeg, to: store.imagesFolder(sceneID).appending(path: imageName))
        try SceneStore.write(depth.encoded(), to: store.depthFolder(sceneID).appending(path: SceneStore.depthFileName(index: index)))
        file.frames.append(.init(filePath: "images/\(imageName)", flX: fx, flY: fy, cx: cx, cy: cy, cameraToWorld: cameraToWorld))
        try file.write(to: store.transformsURL(sceneID))
        transforms = file
        return file.frames.count
    }

    /// Builds `points3D.ply` from the saved depth. Returns the number of points.
    @discardableResult
    public static func buildPointCloud(store: SceneStore, sceneID: UUID, builder: PointCloudBuilder = PointCloudBuilder()) throws -> Int {
        let folder = store.depthFolder(sceneID)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            .filter { $0.hasSuffix(".depth") && !$0.hasPrefix(".") }
            .sorted()
        let frames = names.lazy.compactMap { name in
            try? DepthFrame(data: Data(contentsOf: folder.appending(path: name)))
        }
        let points = builder.build(frames: frames)
        try PointCloudPLY.write(points, to: store.pointsURL(sceneID))
        return points.count
    }

    /// Number of photos listed in `transforms.json`, or 0 if it is missing.
    public static func savedFrameCount(store: SceneStore, sceneID: UUID) -> Int {
        (try? TransformsFile.read(from: store.transformsURL(sceneID)).frames.count) ?? 0
    }
}
