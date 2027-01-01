import CoreGraphics
import Foundation
import GSCapture
import GSModel
import Metal
import MetalSplatter
import SplatIO
import Testing
import simd
@testable import GSViewer

@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
struct SceneRangeTests {
    /// A red splat at the center and a green one 1 m to the right, 2 m in front of the camera.
    static func writeScene(to url: URL) async throws {
        func splat(_ x: Float, _ color: SIMD3<UInt8>) -> SplatPoint {
            SplatPoint(position: SIMD3(x, 0, 0), color: .sRGBUInt8(color), opacity: .linearFloat(0.99),
                       scale: .linearFloat(SIMD3(repeating: 0.05)), rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
        }
        let writer = try SplatPLYSceneWriter(toFileAtPath: url.path(percentEncoded: false))
        try await writer.start(sphericalHarmonicDegree: 0, binary: true, pointCount: 2)
        try await writer.write([splat(0, SIMD3(255, 0, 0)), splat(0.5, SIMD3(0, 255, 0))])
        try await writer.close()
    }

    static let camera = OrbitCamera(target: .zero, yaw: 0, pitch: 0, distance: 2)
    static let range = SceneRange(center: .zero, radius: 0.3)

    static func pixels(_ image: CGImage) throws -> [SIMD4<UInt8>] {
        let data = try #require(image.dataProvider?.data as Data?)
        return data.withUnsafeBytes { Array($0.bindMemory(to: SIMD4<UInt8>.self)) }
    }
    /// Pixels are blue, green, red.
    static func hasRed(_ image: CGImage) throws -> Bool { try pixels(image).contains { $0.z > 150 && $0.y < 60 } }
    static func hasGreen(_ image: CGImage) throws -> Bool { try pixels(image).contains { $0.y > 150 && $0.z < 60 } }

    func temporaryStore() throws -> (SceneStore, UUID) {
        let store = SceneStore(root: FileManager.default.temporaryDirectory.appending(path: "GSRange-\(UUID().uuidString)"))
        let id = UUID()
        try store.createSceneFolder(id)
        return (store, id)
    }

    @Test func hidesAndShowsAgain() async throws {
        let (store, id) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try await Self.writeScene(to: store.sceneURL(id))
        let device = try #require(MTLCreateSystemDefaultDevice())
        let chunk = try await SplatSceneLoader.loadChunk(url: store.sceneURL(id), device: device)
        func bytes() -> Data { Data(bytes: chunk.splats.values, count: chunk.splats.count * MemoryLayout<EncodedSplatPoint>.stride) }
        let before = bytes()
        let filter = RangeFilter(chunk: chunk)
        #expect(filter.distances(from: .zero).sorted() == [0, 0.5])
        filter.apply(Self.range)
        let cropped = bytes()
        #expect(cropped != before)
        filter.apply(SceneRange(center: .zero, radius: 0.6))
        #expect(bytes() == before)
        filter.apply(Self.range)
        #expect(bytes() == cropped)
        filter.apply(SceneRange(center: SIMD3(0.5, 0, 0), radius: 0.6))
        #expect(bytes() == before)
        filter.apply(Self.range)
        filter.apply(nil)
        #expect(bytes() == before)
    }

    @Test func filesFollowTheRange() async throws {
        let (store, id) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try await Self.writeScene(to: store.sceneURL(id))
        let original = try Data(contentsOf: store.sceneURL(id))

        let whole = try await SceneRangeFiles.thumbnail(url: store.sceneURL(id), range: nil, camera: Self.camera, size: 128)
        #expect(try Self.hasRed(whole) && Self.hasGreen(whole))
        let cropped = try await SceneRangeFiles.thumbnail(url: store.sceneURL(id), range: Self.range, camera: Self.camera, size: 128)
        #expect(try Self.hasRed(cropped) && !Self.hasGreen(cropped))

        try await SceneRangeFiles.write(range: Self.range, camera: Self.camera, store: store, sceneID: id)
        let shared = try await AutodetectSceneReader(store.croppedSceneURL(id)).readAll()
        #expect(shared.map(\.position) == [.zero])
        #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(id).path(percentEncoded: false)))
        #expect(try Data(contentsOf: store.sceneURL(id)) == original)
    }

    @Test func deletedSceneDoesNotComeBack() async throws {
        let (store, id) = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.deleteScene(id)
        #expect(throws: (any Error).self) { try store.prepareSharedFolder(id) }
        #expect(store.folderIDs().isEmpty)
    }

    @Test func sliderEndsAtEverything() {
        let scale = RangeScale(subject: SceneSubject(center: .zero, distance: 0.5), reach: 6)
        #expect(scale.radius(at: 1) == nil)
        #expect(scale.position(of: nil) == 1)
        #expect(abs((scale.radius(at: 0) ?? 0) - 0.1) < 1e-5)
        for position in [0.1, 0.5, 0.9] {
            #expect(abs(scale.position(of: scale.radius(at: position)) - position) < 1e-4)
        }
    }

    /// Runs on real scenes: a folder of scene folders, as in the app.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GS_TEST_SCENES"] != nil))
    func realScenes() async throws {
        let environment = ProcessInfo.processInfo.environment
        let root = URL(filePath: try #require(environment["GS_TEST_SCENES"]))
        let output = environment["GS_TEST_OUTPUT"].map { URL(filePath: $0) }
        let store = SceneStore(root: root)
        for id in store.folderIDs().sorted(by: { $0.uuidString < $1.uuidString }) {
            let name = id.uuidString.prefix(4)
            let url = store.sceneURL(id)
            let pose = try TransformsFile.read(from: store.transformsURL(id)).frames.first.map { CameraPose($0.cameraToWorld) }
            let found = CaptureWriter.findSubject(store: store, sceneID: id)
            let camera = OrbitCamera(initialPose: pose, orbitCenter: found?.center)
            let subject = found ?? SceneSubject(center: camera.target, distance: camera.distance)
            let device = try #require(MTLCreateSystemDefaultDevice())
            let filter = RangeFilter(chunk: try await SplatSceneLoader.loadChunk(url: url, device: device))
            let scale = RangeScale(subject: subject, reach: try #require(filter.reach(from: subject.center)))
            let data = try Data(contentsOf: url)
            for (i, position) in [1, 0.75, 0.5, 0.25].enumerated() {
                let range = scale.radius(at: position).map { SceneRange(center: subject.center, radius: $0) }
                let clock = ContinuousClock.now
                filter.apply(range)
                let applied = ContinuousClock.now - clock
                let kept = try range.map { try ScenePLY.crop(data, to: $0).count } ?? data.count
                print(name, found == nil ? "assumed" : "found", "distance", subject.distance, "position", position,
                      "radius", range?.radius ?? .infinity, "kept", 100 * kept / data.count, "% apply", applied)
                let image = try await SceneRangeFiles.thumbnail(url: url, range: range, camera: camera, size: 360)
                if let output, let jpeg = JPEG.encode(image) { try jpeg.write(to: output.appending(path: "\(name)_\(i).jpg")) }
            }
        }
    }
}
