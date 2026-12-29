import Foundation
import GSCapture
import GSModel
import SwiftData

@MainActor
enum LibraryMaintenance {
    /// Brings scenes left behind by a crash or a force quit back to a usable state.
    static func recoverAfterLaunch(context: ModelContext, store: SceneStore) {
        let scenes = (try? context.fetch(FetchDescriptor<GaussianScene>())) ?? []
        let known = Set(scenes.map(\.id))
        for id in store.folderIDs() where !known.contains(id) {
            try? store.deleteScene(id)
        }
        for scene in scenes {
            switch scene.status {
            case .training:
                scene.status = .interrupted
            case .capturing:
                let id = scene.id
                let count = CaptureWriter.savedFrameCount(store: store, sceneID: id)
                if count >= CaptureSessionLimits.minimumFrames {
                    scene.frameCount = count
                    if !FileManager.default.fileExists(atPath: store.pointsURL(id).path(percentEncoded: false)) {
                        Task.detached(priority: .utility) {
                            _ = try? CaptureWriter.buildPointCloud(store: store, sceneID: id)
                        }
                    }
                } else {
                    try? store.deleteScene(id)
                    context.delete(scene)
                }
            case .interrupted, .ready, .failed:
                break
            }
        }
        try? context.save()
    }
}

enum CaptureSessionLimits {
    static let minimumFrames = 20
}
