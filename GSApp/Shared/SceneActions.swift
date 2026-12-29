import Foundation
import GSModel
import GSTraining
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
        try? store.deleteCaptureData(scene.id)
        scene.hasCaptureData = false
        if scene.status == .training || scene.status == .interrupted || scene.status == .failed {
            scene.status = scene.hasScene ? .ready : .failed
        }
        scene.touch()
        try? context.save()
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
