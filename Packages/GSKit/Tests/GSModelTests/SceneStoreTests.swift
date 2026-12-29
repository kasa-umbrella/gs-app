import Foundation
import Testing
@testable import GSModel

struct SceneStoreTests {
    let store = SceneStore(root: FileManager.default.temporaryDirectory.appending(path: "GSModelTests-\(UUID().uuidString)"))

    @Test func folderLayout() throws {
        let id = UUID()
        try store.prepare()
        try store.createSceneFolder(id)
        #expect(FileManager.default.fileExists(atPath: store.imagesFolder(id).path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: store.depthFolder(id).path(percentEncoded: false)))
        #expect(store.transformsURL(id).lastPathComponent == "transforms.json")
        #expect(store.checkpointURL(id).deletingLastPathComponent().lastPathComponent == "training")
        #expect(store.folderIDs() == [id])
        try store.deleteScene(id)
        #expect(store.folderIDs().isEmpty)
    }

    @Test func failedReplaceKeepsOldFile() throws {
        let id = UUID()
        try store.createSceneFolder(id)
        let url = store.sceneURL(id)
        try SceneStore.write(Data("old".utf8), to: url)
        struct Boom: Error {}
        #expect(throws: Boom.self) {
            try SceneStore.replaceFile(at: url) { temporary in
                try Data("half".utf8).write(to: temporary)
                throw Boom()
            }
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == "old")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: store.folder(id).path(percentEncoded: false))
            .filter { $0.hasPrefix(".") }
        #expect(leftovers.isEmpty)
        try SceneStore.replaceFile(at: url) { try Data("new".utf8).write(to: $0) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "new")
    }

    @Test func cameraPoseRoundTrip() {
        let values: [Float] = [1, 0, 0, 0.5, 0, 0, -1, 1.5, 0, 1, 0, -2, 0, 0, 0, 1]
        let pose = CameraPose(cameraToWorld: values)
        #expect(CameraPose(pose.matrix) == pose)
        #expect(pose.position == SIMD3(0.5, 1.5, -2))
    }
}
