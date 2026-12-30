import Foundation
import simd
import Testing
@testable import GSCapture
@testable import GSModel

struct CaptureFormatTests {
    @Test func transformsUseNerfstudioKeys() throws {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(1, 2, 3, 1)
        let file = TransformsFile(w: 1920, h: 1440, frames: [
            .init(filePath: "images/frame_0001.jpg", flX: 1450, flY: 1451, cx: 960, cy: 720, cameraToWorld: m)
        ])
        let data = try JSONEncoder().encode(file)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["ply_file_path"] as? String == "points3D.ply")
        let frame = try #require((json["frames"] as? [[String: Any]])?.first)
        #expect(frame["fl_x"] as? Double == 1450)
        let rows = try #require(frame["transform_matrix"] as? [[Double]])
        #expect(rows[0] == [1, 0, 0, 1] && rows[1][3] == 2 && rows[2][3] == 3)
        #expect(try JSONDecoder().decode(TransformsFile.self, from: data).frames[0].cameraToWorld == m)
    }

    func planeFrame(distance: Float, size: Int = 64) -> DepthFrame {
        DepthFrame(width: size, height: size, fx: Float(size), fy: Float(size), cx: Float(size) / 2, cy: Float(size) / 2,
                   cameraToWorld: matrix_identity_float4x4,
                   depth: [Float](repeating: distance, count: size * size),
                   confidence: [UInt8](repeating: 2, count: size * size),
                   rgb: [UInt8](repeating: 200, count: size * size * 3))
    }

    @Test func depthFrameRoundTrip() throws {
        let frame = planeFrame(distance: 1.25)
        let decoded = try DepthFrame(data: frame.encoded())
        #expect(decoded.depth == frame.depth && decoded.rgb == frame.rgb && decoded.cameraToWorld == frame.cameraToWorld)
        #expect(decoded.fx == frame.fx && decoded.cy == frame.cy)
    }

    @Test func pointsLandInFrontOfCamera() {
        // ARKit cameras look down -z; image v grows downward, world y grows upward.
        let frame = planeFrame(distance: 2)
        let top = frame.worldPoint(u: 32, v: 0, depth: 2)
        #expect(abs(top.z + 2) < 1e-5)
        #expect(top.y > 0)
        let points = PointCloudBuilder().build(frames: [frame])
        #expect(!points.isEmpty)
        #expect(points.allSatisfy { abs($0.position.z + 2) < 0.01 && $0.color == SIMD3(200, 200, 200) })
    }

    @Test func pointCloudIsCappedByCoarserVoxels() {
        var builder = PointCloudBuilder()
        builder.maxPoints = 50
        builder.pixelStride = 1
        let points = builder.build(frames: [planeFrame(distance: 1, size: 128)])
        #expect(points.count <= 50)
        #expect(points.count > 5)
    }

    @Test func backgroundPointsStartBeyondLidar() {
        // Left half is a wall at 1 m, right half has nothing in range.
        var frame = planeFrame(distance: 1)
        for i in frame.depth.indices where i % frame.width >= frame.width / 2 { frame.depth[i] = 6 }
        var builder = BackgroundPointBuilder()
        builder.maxPoints = 1000
        let points = builder.build(frames: [frame], frameCount: 1)
        #expect(points.count == 500)
        #expect(points.allSatisfy { $0.position.x > 0 && (-40.01 ... -3.99).contains($0.position.z) && $0.color == SIMD3(200, 200, 200) })
        #expect(points == builder.build(frames: [frame], frameCount: 1))
    }

    @Test func nearbyLowConfidenceIsNotBackground() {
        var frame = planeFrame(distance: 1)
        frame.confidence = frame.confidence.map { _ in 0 }
        #expect(BackgroundPointBuilder().build(frames: [frame], frameCount: 1).isEmpty)
    }

    @Test func appendingToPLYEqualsEncodingTogether() throws {
        let a = [ColoredPoint(position: SIMD3(1, 2, 3), color: SIMD3(4, 5, 6))]
        let b = [ColoredPoint(position: SIMD3(7, 8, 9), color: SIMD3(1, 2, 3)), ColoredPoint(position: .zero, color: .zero)]
        #expect(try PointCloudPLY.appending(b, to: PointCloudPLY.encode(a)) == PointCloudPLY.encode(a + b))
        #expect(throws: (any Error).self) { try PointCloudPLY.appending(b, to: PointCloudPLY.encode(a).dropLast()) }
    }

    @Test func plyHeaderMatchesMsplatInput() {
        let data = PointCloudPLY.encode([ColoredPoint(position: SIMD3(1, 2, 3), color: SIMD3(4, 5, 6))])
        let text = String(decoding: data.prefix(200), as: UTF8.self)
        #expect(text.hasPrefix("ply\nformat binary_little_endian 1.0\nelement vertex 1\n"))
        #expect(text.contains("property uchar red\nproperty uchar green\nproperty uchar blue\nend_header\n"))
        #expect(data.count == text.components(separatedBy: "end_header\n")[0].utf8.count + 11 + 15)
    }

    @Test func frameSelectorNeedsMovement() {
        var selector = FrameSelector()
        var m = matrix_identity_float4x4
        var kept = selector.consider(m, time: 0)
        #expect(kept)
        m.columns.3.x = 0.05
        kept = selector.consider(m, time: 1)
        #expect(!kept)
        m.columns.3.x = 0.16
        kept = selector.consider(m, time: 2)
        #expect(kept)
        m.columns.3.x = 1.5   // 1.34 m in 0.1 s: blurred
        kept = selector.consider(m, time: 2.1)
        #expect(!kept)
        #expect(selector.keptCount == 2)
    }

    @Test func coverageHintPointsToMissingSide() {
        var tracker = CoverageTracker(center: .zero)
        // Camera on +z looking at the origin: its right is +x.
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(0, 0, 1, 1)
        tracker.record(cameraPosition: SIMD3(0, 0, 1))
        // Cover everything on the -x half and around, leave the bins at azimuth just below +z uncovered on +x side.
        for i in 0..<12 where i != 0 && i != 11 {
            let a = (Float(i) + 0.5) * (2 * .pi / 12)
            tracker.record(cameraPosition: SIMD3(cos(a), 0, sin(a)))
        }
        // Bins 0 and 11 are around azimuth 0 (+x), to the camera's right.
        let first = tracker.hint(cameraToWorld: m)
        #expect(first == .right)
        for i in [0, 11] {
            let a = (Float(i) + 0.5) * (2 * .pi / 12)
            tracker.record(cameraPosition: SIMD3(cos(a), 0, sin(a)))
        }
        let second = tracker.hint(cameraToWorld: m)
        #expect(second == nil)
    }

    @Test func writerProducesDataset() throws {
        let store = SceneStore(root: FileManager.default.temporaryDirectory.appending(path: "GSCaptureTests-\(UUID().uuidString)"))
        let id = UUID()
        try store.createSceneFolder(id)
        let writer = CaptureWriter(store: store, sceneID: id)
        for i in 0..<3 {
            var frame = planeFrame(distance: 1)
            frame.cameraToWorld.columns.3.x = Float(i) * 0.2
            try writer.append(jpeg: Data([0xFF, 0xD8, 0xFF, 0xD9]), imageWidth: 1920, imageHeight: 1440,
                              fx: 1450, fy: 1450, cx: 960, cy: 720, cameraToWorld: frame.cameraToWorld, depth: frame)
        }
        #expect(CaptureWriter.savedFrameCount(store: store, sceneID: id) == 3)
        let count = try CaptureWriter.buildPointCloud(store: store, sceneID: id)
        #expect(count > 0)
        #expect(FileManager.default.fileExists(atPath: store.pointsURL(id).path(percentEncoded: false)))

        // The training dataset points at the same photos and leaves the capture untouched.
        let points = try Data(contentsOf: store.pointsURL(id))
        try FileManager.default.removeItem(at: store.depthFolder(id))
        try CaptureWriter.buildTrainingDataset(store: store, sceneID: id)
        let dataset = store.datasetFolder(id)
        let transforms = try TransformsFile.read(from: dataset.appending(path: "transforms.json"))
        #expect(transforms.frames.count == 3)
        #expect(transforms.frames.allSatisfy { FileManager.default.fileExists(atPath: $0.filePath) })
        #expect(try Data(contentsOf: dataset.appending(path: transforms.plyFilePath)) == points)
        #expect(try Data(contentsOf: store.pointsURL(id)) == points)
    }
}
