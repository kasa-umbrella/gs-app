import Foundation
import Metal
import SplatIO
import simd
import SwiftData
import Testing
@testable import GSCapture
@testable import GSModel
@testable import GSTraining
@testable import GSViewer

/// A capture in the app's layout (transforms.json, points3D.ply, images/), given by GS_TEST_CAPTURE.
let testCapture = ProcessInfo.processInfo.environment["GS_TEST_CAPTURE"].map { URL(filePath: $0) }

struct PresetTests {
    @Test func memoryEstimateFor150Photos() {
        let gb = { (p: TrainingPreset) in Double(p.requiredMemoryBytes(frameCount: 150, imageWidth: 1920, imageHeight: 1440)) / 1e9 }
        #expect(abs(gb(.fast) - 1.78) < 0.05)
        #expect(abs(gb(.standard) - 2.78) < 0.05)
        #expect(abs(gb(.quality) - 6.23) < 0.05)
        let allowed = MemoryBudget.allowedPresets(frameCount: 150, imageWidth: 1920, imageHeight: 1440, available: 3_000_000_000)
        #expect(allowed == [.fast, .standard])
    }

    @Test func configMatchesDesign() {
        let c = TrainingPreset.fast.msplatConfig()
        #expect(c.numDownscales == 0 && c.keepCrs && c.shDegree == 1 && c.warmupLength == 200 && c.shDegreeInterval == 500)
        #expect(c.backgroundRed == 0)
        #expect(c.evidencePruneFraction == 0)
        #expect(c.poseLearningRate > 0 && c.exposureLearningRate > 0 && c.depthWeight > 0)
    }

    @Test func evidencePruningStartsWhenDensificationEnds() {
        for preset in TrainingPreset.allCases {
            let c = preset.msplatConfig(evidencePruning: true)
            let steps = stride(from: Int(c.evidencePruneEvery), through: Int(c.evidencePruneUntil), by: Int(c.evidencePruneEvery))
                .filter { $0 >= preset.steps / 2 }
            #expect(c.evidencePruneFraction == 0.25)
            let expected: [TrainingPreset: [Int]] = [.fast: [500], .standard: [1000, 1200], .quality: [1500, 1800]]
            #expect(steps == expected[preset])
        }
    }
}

@Suite(.serialized, .enabled(if: testCapture != nil, "GS_TEST_CAPTURE が未設定"))
struct TrainingJobTests {
    static let configured: Void = MsplatEngine.configure()

    func makeScene() throws -> (SceneStore, UUID) {
        _ = Self.configured
        let store = SceneStore(root: FileManager.default.temporaryDirectory.appending(path: "GSTrainingTests-\(UUID().uuidString)"))
        let id = UUID()
        try FileManager.default.createDirectory(at: store.folder(id), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: testCapture!, to: store.captureFolder(id))
        return (store, id)
    }

    final class Events: @unchecked Sendable {
        let lock = NSLock()
        var list: [TrainingJob.Event] = []
        func add(_ e: TrainingJob.Event) { lock.withLock { list.append(e) } }
        var all: [TrainingJob.Event] { lock.withLock { list } }
    }

    @Test func interruptThenResumeThenFinish() async throws {
        let (store, id) = try makeScene()
        let preset = TrainingPreset.fast

        // First run: stop right after step 250 without letting anything more be saved.
        let run1 = TrainingRun()
        let events1 = Events()
        TrainingJob(run: run1, store: store, sceneID: id, preset: preset) { event in
            events1.add(event)
            if case .progress(let step, _) = event, step >= 250 { run1.stop() }
        }.execute()
        #expect(!events1.all.contains { if case .finished = $0 { true } else { false } })
        #expect(!events1.all.contains { if case .failed = $0 { true } else { false } })
        #expect(FileManager.default.fileExists(atPath: store.checkpointURL(id).path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: store.sceneURL(id).path(percentEncoded: false)))

        // Second run resumes from the checkpoint at step 200 and finishes.
        let events2 = Events()
        TrainingJob(run: TrainingRun(), store: store, sceneID: id, preset: preset) { events2.add($0) }.execute()
        let all = events2.all
        guard case .loaded(let start) = all.first else { Issue.record("no loaded event"); return }
        #expect(start == 200)
        if case .failed(let message) = all.last { Issue.record("failed: \(message)") }
        guard case .finished(let pose, _) = all.last else { Issue.record("not finished: \(all.last.map { "\($0)" } ?? "")"); return }
        #expect(pose != nil)
        #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(id).path(percentEncoded: false)))

        // scene.ply uses the input coordinates (keepCrs) and SH degree 1, and MetalSplatter reads it.
        let ply = try Data(contentsOf: store.sceneURL(id))
        let header = String(decoding: ply.prefix(4096), as: UTF8.self).components(separatedBy: "end_header")[0]
        #expect(header.contains("property float f_rest_8\n"))
        #expect(!header.contains("f_rest_9"))
        let device = try #require(MTLCreateSystemDefaultDevice())
        let chunk = try await SplatSceneLoader.loadChunk(url: store.sceneURL(id), device: device)
        #expect(chunk.splatCount > 0)
        #expect(header.contains("element vertex \(chunk.splatCount)\n"))

        // Medians, because a few background points tens of meters away move a mean by meters.
        let input = try median(ofPLY: store.datasetFolder(id).appending(path: "points3D.ply"), stride: 15)
        let reader = try SplatIO.AutodetectSceneReader(store.sceneURL(id))
        let output = median(try await reader.readAll().map(\.position))
        #expect(simd_distance(input, output) < 1.0, "\(input) vs \(output)")
    }

    /// Pruning happens at step 500; stopping at 550 resumes from the checkpoint of the pruned scene.
    @Test func evidencePruningSurvivesResume() throws {
        let (store, id) = try makeScene()
        let run = TrainingRun()
        TrainingJob(run: run, store: store, sceneID: id, preset: .fast, evidencePruning: true) { event in
            if case .progress(let step, _) = event, step >= 550 { run.stop() }
        }.execute()
        let engine = try MsplatEngine(datasetFolder: store.datasetFolder(id), downscale: 4,
                                      config: TrainingPreset.fast.msplatConfig(evidencePruning: true))
        try engine.loadCheckpoint(from: store.checkpointURL(id))
        #expect(engine.iteration == 500)
        let pruned = engine.splatCount
        while engine.iteration < 1000 { try engine.step() }
        #expect(engine.splatCount == pruned)

        let plain = try MsplatEngine(datasetFolder: store.datasetFolder(id), downscale: 4, config: TrainingPreset.fast.msplatConfig())
        while plain.iteration < 500 { try plain.step() }
        #expect(abs(Double(pruned) / Double(plain.splatCount) - 0.75) < 0.03)
    }

    /// The corrected cameras are part of a checkpoint, and turning corrections off keeps the captured ones.
    @Test func cameraCorrectionsSurviveResume() throws {
        let (store, id) = try makeScene()
        try CaptureWriter.buildTrainingDataset(store: store, sceneID: id)
        let config = TrainingPreset.fast.msplatConfig()
        let make = { try MsplatEngine(datasetFolder: store.datasetFolder(id), downscale: 4, config: config) }
        let poses = { (e: MsplatEngine) in (0..<e.cameraCount).map(e.cameraPose) }
        let engine = try make()
        let captured = poses(engine)
        while engine.iteration < 300 { try engine.step() }
        let url = store.folder(id).appending(path: "test.msplat")
        try engine.saveCheckpoint(to: url)
        let corrected = poses(engine)
        #expect(corrected != captured)

        let resumed = try make()
        try resumed.loadCheckpoint(from: url)
        #expect(resumed.iteration == 300)
        #expect(poses(resumed) == corrected)
        while resumed.iteration < 400 { try resumed.step() }
        #expect(poses(resumed) != corrected)

        config.poseLearningRate = 0
        config.exposureLearningRate = 0
        let plain = try make()
        while plain.iteration < 100 { try plain.step() }
        #expect(poses(plain) == captured)
    }

    /// Per-axis median of x y z floats at the start of each binary PLY vertex.
    func median(ofPLY url: URL, stride: Int) throws -> SIMD3<Float> {
        let data = try Data(contentsOf: url)
        let body = data[data.range(of: Data("end_header\n".utf8))!.upperBound...]
        return median(body.withUnsafeBytes { raw in
            (0..<(raw.count / stride)).map { i in
                SIMD3((0..<3).map { raw.loadUnaligned(fromByteOffset: i * stride + $0 * 4, as: Float.self) })
            }
        })
    }

    func median(_ points: [SIMD3<Float>]) -> SIMD3<Float> {
        SIMD3((0..<3).map { axis in points.map { $0[axis] }.sorted()[points.count / 2] })
    }

    @MainActor
    @Test func serviceFinishesAndUpdatesScene() async throws {
        let (store, id) = try makeScene()
        let container = try ModelContainer(for: GaussianScene.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let scene = GaussianScene(id: id, name: "garden")
        scene.frameCount = 40
        container.mainContext.insert(scene)
        let service = TrainingService(container: container, store: store)
        service.start(sceneID: id, preset: .fast, mode: .fresh)
        #expect(service.activeSceneID == id)
        #expect(scene.status == .training)
        let deadline = Date().addingTimeInterval(120)
        while service.isBusy, Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        #expect(scene.status == .ready, "\(scene.failureReason ?? "")")
        #expect(scene.hasScene && scene.initialPose != nil && scene.progress == 1)
        #expect(service.finishedSceneID == id)
        #expect(!FileManager.default.fileExists(atPath: store.trainingFolder(id).path(percentEncoded: false)))

        // Training again keeps the range and makes its files from the new result.
        let subject = try #require(scene.subject)
        scene.rangeRadius = subject.distance
        service.clearFinished()
        service.start(sceneID: id, preset: .fast, mode: .fresh)
        let secondDeadline = Date().addingTimeInterval(120)
        while service.isBusy, Date() < secondDeadline { try await Task.sleep(for: .milliseconds(100)) }
        #expect(scene.status == .ready, "\(scene.failureReason ?? "")")
        let whole = try Data(contentsOf: store.sceneURL(id))
        let cropped = try Data(contentsOf: store.croppedSceneURL(id))
        #expect(try cropped == ScenePLY.crop(whole, to: #require(scene.range)))
        #expect(cropped.count < whole.count)
    }
}
