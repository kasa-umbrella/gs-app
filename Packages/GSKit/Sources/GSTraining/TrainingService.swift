import CoreGraphics
import Foundation
import GSCapture
import GSModel
import GSViewer
import Observation
import SwiftData

/// Trains one scene at a time on a dedicated thread and keeps SwiftData in step.
@MainActor
@Observable
public final class TrainingService {
    public enum Mode: Sendable {
        /// Continue from the checkpoint if there is one, otherwise start over.
        case resume
        /// Start over, discarding any checkpoint.
        case fresh
    }

    /// The scene being trained, if any. While set, no other training can start.
    public private(set) var activeSceneID: UUID?
    public private(set) var step = 0
    public private(set) var totalSteps = 0
    /// True while the dataset is loading, before the first step.
    public private(set) var isPreparing = false
    public private(set) var remainingSeconds: Double?
    public private(set) var preview: CGImage?
    /// Set when a scene finishes, so a screen showing it can move on to the viewer.
    public private(set) var finishedSceneID: UUID?

    public var isBusy: Bool { activeSceneID != nil }

    /// Evidence-guided pruning from InstantGS. Turn it on with the launch argument `-evidencePruning YES`.
    @ObservationIgnored public var evidencePruning = UserDefaults.standard.bool(forKey: "evidencePruning")

    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let store: SceneStore
    @ObservationIgnored private var run: TrainingRun?

    public init(container: ModelContainer, store: SceneStore) {
        self.container = container
        self.store = store
        MsplatEngine.configure()
    }

    private var context: ModelContext { container.mainContext }

    private func scene(_ id: UUID) -> GaussianScene? {
        try? context.fetch(FetchDescriptor<GaussianScene>(predicate: #Predicate { $0.id == id })).first
    }

    // MARK: Control

    /// Starts training `sceneID` with `preset`. Does nothing while another scene is training.
    public func start(sceneID: UUID, preset: TrainingPreset, mode: Mode) {
        guard activeSceneID == nil, let scene = scene(sceneID), scene.hasCaptureData else { return }
        if mode == .fresh {
            try? store.deleteTraining(sceneID)
            scene.progress = 0
        }
        scene.preset = preset
        scene.status = .training
        scene.failureReason = nil
        scene.touch()
        try? context.save()

        let run = TrainingRun()
        self.run = run
        activeSceneID = sceneID
        step = Int(scene.progress * Double(preset.steps))
        totalSteps = preset.steps
        isPreparing = true
        remainingSeconds = nil
        preview = nil
        finishedSceneID = nil

        let store = self.store
        let evidencePruning = self.evidencePruning
        let thread = Thread { [weak self] in
            // msplat shares one Metal context: a new run waits for the previous thread to let go of it.
            TrainingJob.engineLock.lock()
            defer { TrainingJob.engineLock.unlock() }
            TrainingJob(run: run, store: store, sceneID: sceneID, preset: preset, evidencePruning: evidencePruning) { event in
                Task { @MainActor in self?.handle(event, from: run) }
            }.execute()
        }
        thread.name = "GSTraining"
        thread.qualityOfService = .userInitiated
        thread.stackSize = 8 << 20
        thread.start()
    }

    /// The app is going to the background: stop at once without saving anything,
    /// because iOS rejects GPU work from background apps.
    public func interrupt() {
        guard let id = activeSceneID, let run else { return }
        run.stop()
        if let scene = scene(id) {
            scene.status = .interrupted
            scene.touch()
            try? context.save()
        }
        finishRun()
    }

    /// Stops training `sceneID` before it is deleted or its capture removed.
    public func cancel(sceneID: UUID) {
        guard activeSceneID == sceneID, let run else { return }
        run.stop()
        finishRun()
    }

    public func clearFinished() { finishedSceneID = nil }

    private func finishRun() {
        run = nil
        activeSceneID = nil
        isPreparing = false
        remainingSeconds = nil
    }

    // MARK: Events from the training thread

    private func handle(_ event: TrainingJob.Event, from run: TrainingRun) {
        guard run === self.run, let id = activeSceneID else { return }
        switch event {
        case .loaded(let startStep):
            isPreparing = false
            step = startStep
        case .progress(let step, let secondsPerStep):
            self.step = step
            remainingSeconds = secondsPerStep.map { $0 * Double(totalSteps - step) }
            if let scene = scene(id) {
                scene.progress = Double(step) / Double(max(totalSteps, 1))
                if step % 100 == 0 { try? context.save() }
            }
        case .preview(let image):
            preview = image.image
        case .finished(let initialPose, let subject):
            if let scene = scene(id) {
                if scene.initialPose == nil { scene.initialPose = initialPose }
                if scene.subject == nil { scene.subject = subject }
                if let range = scene.range {
                    applyRange(range, to: scene, run: run)
                    return
                }
            }
            complete(id)
        case .failed(let message):
            fail(id, message: message)
        }
    }

    /// The new result replaces the one the range's files were made from, so they are made again before it is shown.
    private func applyRange(_ range: SceneRange, to scene: GaussianScene, run: TrainingRun) {
        let id = scene.id
        let camera = OrbitCamera(initialPose: scene.initialPose, orbitCenter: scene.orbitCenterVector)
        Task {
            do {
                try await SceneRangeFiles.write(range: range, camera: camera, store: store, sceneID: id)
                if run === self.run { complete(id) }
            } catch {
                if run === self.run { fail(id, message: error.localizedDescription) }
            }
        }
    }

    private func complete(_ id: UUID) {
        if let scene = scene(id) {
            scene.hasScene = true
            scene.status = .ready
            scene.progress = 1
            scene.touch()
            try? context.save()
        }
        try? store.deleteTraining(id)
        finishedSceneID = id
        finishRun()
    }

    private func fail(_ id: UUID, message: String) {
        if let scene = scene(id) {
            scene.status = .failed
            scene.failureReason = message
            scene.touch()
            try? context.save()
        }
        finishRun()
    }
}

/// Stop flag shared between the service and the training thread.
final class TrainingRun: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    var isStopped: Bool { lock.withLock { stopped } }
    func stop() { lock.withLock { stopped = true } }
}

struct ImageBox: @unchecked Sendable {
    let image: CGImage
}

/// The work done on the training thread.
struct TrainingJob: Sendable {
    enum Event: Sendable {
        case loaded(startStep: Int)
        case progress(step: Int, secondsPerStep: Double?)
        case preview(ImageBox)
        case finished(initialPose: CameraPose?, subject: SceneSubject?)
        case failed(String)
    }

    struct Stopped: Error {}

    let run: TrainingRun
    let store: SceneStore
    let sceneID: UUID
    let preset: TrainingPreset
    var evidencePruning = false
    let post: @Sendable (Event) -> Void

    static let engineLock = NSLock()
    static let progressEvery = 10
    static let previewEvery = 50
    static let checkpointEvery = 100

    func execute() {
        do {
            try train()
        } catch is Stopped {
            // Interrupted or cancelled: the service has already updated the scene.
        } catch {
            if !run.isStopped { post(.failed(error.localizedDescription)) }
        }
    }

    private func checkStop() throws {
        if run.isStopped { throw Stopped() }
    }

    private func train() throws {
        let id = sceneID
        try store.ensureTrainingFolder(id)
        try CaptureWriter.buildTrainingDataset(store: store, sceneID: id)
        try checkStop()
        let checkpoint = store.checkpointURL(id)
        let engine = try makeEngine(resumingFrom: checkpoint)
        try checkStop()
        post(.loaded(startStep: engine.iteration))

        let pose0 = engine.cameraPose(0)
        let total = preset.steps
        var secondsPerStep: Double?
        var last = Date()

        while engine.iteration < total {
            try checkStop()
            try engine.step()
            let step = engine.iteration

            let now = Date()
            let elapsed = now.timeIntervalSince(last)
            last = now
            secondsPerStep = secondsPerStep.map { $0 * 0.95 + elapsed * 0.05 } ?? elapsed

            if step % Self.progressEvery == 0 {
                post(.progress(step: step, secondsPerStep: secondsPerStep))
            }
            if step % Self.previewEvery == 0 {
                let image = try render(engine, pose: pose0)
                try checkStop()
                if let image {
                    if let jpeg = JPEG.encode(image) { try? SceneStore.write(jpeg, to: store.previewURL(id)) }
                    post(.preview(ImageBox(image: image)))
                }
                last = Date()
            }
            if step % Self.checkpointEvery == 0, step < total {
                try SceneStore.replaceFile(at: checkpoint) { temporary in
                    try checkStop()
                    try engine.saveCheckpoint(to: temporary)
                    try checkStop()
                }
                last = Date()
            }
        }

        try checkStop()
        try SceneStore.replaceFile(at: store.sceneURL(id)) { temporary in
            try engine.exportPly(to: temporary)
            try checkStop()
        }
        if let image = try render(engine, pose: pose0), let square = TrainingImages.centerSquare(image),
           let jpeg = JPEG.encode(square) {
            try SceneStore.write(jpeg, to: store.thumbnailURL(id))
        }
        try checkStop()
        let initialPose = (try? TransformsFile.read(from: store.transformsURL(id)))?.frames.first
            .map { CameraPose($0.cameraToWorld) }
        post(.finished(initialPose: initialPose, subject: CaptureWriter.findSubject(store: store, sceneID: id)))
    }

    private func makeEngine(resumingFrom checkpoint: URL) throws -> MsplatEngine {
        let make = { try MsplatEngine(datasetFolder: store.datasetFolder(sceneID), downscale: preset.downscale,
                                      config: preset.msplatConfig(evidencePruning: evidencePruning)) }
        let engine = try make()
        guard FileManager.default.fileExists(atPath: checkpoint.path(percentEncoded: false)) else { return engine }
        do {
            try engine.loadCheckpoint(from: checkpoint)
            return engine
        } catch {
            // A checkpoint that cannot be read: start over.
            try? FileManager.default.removeItem(at: checkpoint)
            try checkStop()
            return try make()
        }
    }

    private func render(_ engine: MsplatEngine, pose: [Float]) throws -> CGImage? {
        let frame = try engine.render(pose: pose)
        return TrainingImages.uprightImage(rgba: frame.pixels, width: frame.width, height: frame.height)
    }
}
