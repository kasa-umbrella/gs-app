import Foundation
import GSCapture
import GSModel
import GSTraining
import GSViewer
import SwiftData

/// Operations on scenes shared by the library, the viewer and the edit sheet.
@MainActor
struct SceneActions {
    let context: ModelContext
    let training: TrainingService
    let router: AppRouter
    var store: SceneStore { .shared }

    func createScene() -> UUID? {
        let scene = GaussianScene(name: Date.now.formatted(.dateTime.month().day().hour().minute()))
        do {
            try store.createSceneFolder(scene.id)
        } catch {
            return nil
        }
        context.insert(scene)
        try? context.save()
        return scene.id
    }

    func delete(_ scenes: [GaussianScene]) {
        for scene in scenes {
            training.cancel(sceneID: scene.id)
            try? store.deleteScene(scene.id)
            context.delete(scene)
        }
        try? context.save()
    }

    func deleteCaptureData(_ scene: GaussianScene) {
        training.cancel(sceneID: scene.id)
        // The range is set around the subject, which can only be found while the depth is there.
        if scene.subject == nil { scene.subject = CaptureWriter.findSubject(store: store, sceneID: scene.id) }
        try? store.deleteCaptureData(scene.id)
        scene.hasCaptureData = false
        if scene.status == .training || scene.status == .interrupted || scene.status == .failed {
            scene.status = scene.hasScene ? .ready : .failed
        }
        scene.touch()
        try? context.save()
    }

    /// Shows and shares only what is within `radius` of `subject`, or everything when it is nil.
    static func setRange(_ radius: Float?, around subject: SceneSubject, of scene: GaussianScene, context: ModelContext) async throws {
        let store = SceneStore.shared
        let range = radius.map { SceneRange(center: subject.center, radius: $0) }
        try await SceneRangeFiles.write(range: range, camera: scene.openingCamera, store: store, sceneID: scene.id)
        scene.subject = subject
        scene.rangeRadius = radius
        scene.touch()
        try context.save()
        if range == nil { try? store.deleteCroppedScene(scene.id) }
    }

    func resume(_ scene: GaussianScene) {
        guard !training.isBusy else { return }
        training.start(sceneID: scene.id, preset: scene.preset, mode: .resume)
        router.modal = .training(scene.id)
    }

    func restart(_ scene: GaussianScene) {
        guard !training.isBusy else { return }
        training.start(sceneID: scene.id, preset: scene.preset, mode: .fresh)
        router.modal = .training(scene.id)
    }

    /// What a tap on a card in the library does.
    func open(_ scene: GaussianScene) {
        switch scene.status {
        case .training:
            router.modal = .training(scene.id)
        case .ready:
            router.path.append(scene.id)
        case .interrupted:
            if scene.hasScene { router.path.append(scene.id) } else { resume(scene) }
        case .failed:
            if scene.hasScene {
                router.path.append(scene.id)
            } else if scene.hasCaptureData, !training.isBusy {
                router.modal = .review(scene.id)
            }
        case .capturing:
            if !training.isBusy { router.modal = .review(scene.id) }
        }
    }
}

extension GaussianScene {
    /// The camera the viewer and the thumbnail start from.
    var openingCamera: OrbitCamera { OrbitCamera(initialPose: initialPose, orbitCenter: orbitCenterVector) }

    /// Used when the depth does not tell what the photos were aimed at, such as for a distant view.
    var assumedSubject: SceneSubject {
        let camera = openingCamera
        return SceneSubject(center: camera.target, distance: camera.distance)
    }
}

extension SceneStore {
    /// The file to share: only the range when one is set.
    @MainActor
    func shareURL(_ scene: GaussianScene) -> URL {
        scene.range == nil ? sceneURL(scene.id) : croppedSceneURL(scene.id)
    }
}
