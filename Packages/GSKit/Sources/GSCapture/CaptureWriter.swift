import Foundation
import GSModel
import simd

/// Writes photos, depth and `transforms.json` into a scene's `capture/` folder.
/// Not thread-safe: use it from one serial queue.
public final class CaptureWriter {
    public let store: SceneStore
    public let sceneID: UUID
    private var transforms: TransformsFile?
    /// When each saved photo was taken.
    private var times: [TimeInterval] = []

    public init(store: SceneStore, sceneID: UUID) {
        self.store = store
        self.sceneID = sceneID
    }

    public var frameCount: Int { transforms?.frames.count ?? 0 }

    /// Saves one photo. Returns the number of photos saved so far.
    @discardableResult
    public func append(jpeg: Data, imageWidth: Int, imageHeight: Int,
                       fx: Float, fy: Float, cx: Float, cy: Float,
                       cameraToWorld: simd_float4x4, depth: DepthFrame, time: TimeInterval) throws -> Int {
        var file = transforms ?? TransformsFile(w: imageWidth, h: imageHeight)
        let index = file.frames.count + 1
        let imageName = SceneStore.imageFileName(index: index)
        try SceneStore.write(jpeg, to: store.imagesFolder(sceneID).appending(path: imageName))
        try SceneStore.write(depth.encoded(), to: store.depthFolder(sceneID).appending(path: SceneStore.depthFileName(index: index)))
        file.frames.append(.init(filePath: "images/\(imageName)", flX: fx, flY: fy, cx: cx, cy: cy, cameraToWorld: cameraToWorld))
        try file.write(to: store.transformsURL(sceneID))
        transforms = file
        times.append(time)
        return file.frames.count
    }

    /// Removes the photos taken after `time` from the end, but leaves at least `minimum`. Returns the number left.
    public func dropPhotos(after time: TimeInterval, keeping minimum: Int) throws -> Int {
        guard var file = transforms else { return 0 }
        let count = file.frames.count
        let kept = max(times.firstIndex { $0 > time } ?? count, min(minimum, count))
        guard kept < count else { return count }
        // The list goes first, so it never names a missing file.
        file.frames.removeSubrange(kept...)
        try file.write(to: store.transformsURL(sceneID))
        transforms = file
        times.removeSubrange(kept...)
        for index in (kept + 1)...count {
            try FileManager.default.removeItem(at: store.imagesFolder(sceneID).appending(path: SceneStore.imageFileName(index: index)))
            try FileManager.default.removeItem(at: store.depthFolder(sceneID).appending(path: SceneStore.depthFileName(index: index)))
        }
        return kept
    }

    /// Builds `points3D.ply` from the saved depth. Returns the number of points.
    @discardableResult
    public static func buildPointCloud(store: SceneStore, sceneID: UUID, builder: PointCloudBuilder = PointCloudBuilder()) throws -> Int {
        let points = builder.build(frames: depthFrames(try depthFiles(store: store, sceneID: sceneID)))
        try PointCloudPLY.write(points, to: store.pointsURL(sceneID))
        return points.count
    }

    /// Writes the dataset msplat trains on: the capture's photos with their depth, and its points plus background points.
    /// `capture/` is left as it is, so the point cloud view shows only what LiDAR measured.
    public static func buildTrainingDataset(store: SceneStore, sceneID: UUID,
                                            background: BackgroundPointBuilder = BackgroundPointBuilder()) throws {
        let folder = store.datasetFolder(sceneID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Captures without depth train on the points they have.
        let files = (try? depthFiles(store: store, sceneID: sceneID)) ?? []
        let points = background.build(frames: depthFrames(files), frameCount: files.count)
        let ply = try PointCloudPLY.appending(points, to: Data(contentsOf: store.pointsURL(sceneID)))

        var transforms = try TransformsFile.read(from: store.transformsURL(sceneID))
        let capture = store.captureFolder(sceneID)
        let depths = Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, $0) })
        for i in transforms.frames.indices {
            transforms.frames[i].depthFilePath = depths[SceneStore.depthFileName(index: i + 1)]?.path(percentEncoded: false)
            transforms.frames[i].filePath = capture.appending(path: transforms.frames[i].filePath).path(percentEncoded: false)
        }
        try SceneStore.write(ply, to: folder.appending(path: transforms.plyFilePath))
        try transforms.write(to: folder.appending(path: "transforms.json"))
    }

    private static func depthFiles(store: SceneStore, sceneID: UUID) throws -> [URL] {
        let folder = store.depthFolder(sceneID)
        return try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
            .filter { $0.hasSuffix(".depth") && !$0.hasPrefix(".") }
            .sorted()
            .map { folder.appending(path: $0) }
    }

    /// Reads frames one at a time, skipping files that cannot be read.
    private static func depthFrames(_ files: [URL]) -> some Sequence<DepthFrame> {
        files.lazy.compactMap { try? DepthFrame(data: Data(contentsOf: $0)) }
    }

    /// What the photos were aimed at, or nil if the depth does not tell.
    public static func findSubject(store: SceneStore, sceneID: UUID) -> SceneSubject? {
        SubjectFinder.find(in: depthFrames((try? depthFiles(store: store, sceneID: sceneID)) ?? []))
    }

    /// Number of photos listed in `transforms.json`, or 0 if it is missing.
    public static func savedFrameCount(store: SceneStore, sceneID: UUID) -> Int {
        (try? TransformsFile.read(from: store.transformsURL(sceneID)).frames.count) ?? 0
    }
}
