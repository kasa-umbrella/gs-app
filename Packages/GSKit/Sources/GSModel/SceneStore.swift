import Foundation

/// Decides where every file of a scene lives, and writes files so that a crash
/// leaves either the old or the new version, never a partial one.
public struct SceneStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Application Support/Scenes
    public static let shared: SceneStore = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return SceneStore(root: base.appending(path: "Scenes", directoryHint: .isDirectory))
    }()

    /// Creates the root folder and keeps it out of iCloud backup.
    public func prepare() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var url = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    // MARK: Paths

    public func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }
    public func captureFolder(_ id: UUID) -> URL { folder(id).appending(path: "capture", directoryHint: .isDirectory) }
    public func imagesFolder(_ id: UUID) -> URL { captureFolder(id).appending(path: "images", directoryHint: .isDirectory) }
    public func depthFolder(_ id: UUID) -> URL { captureFolder(id).appending(path: "depth", directoryHint: .isDirectory) }
    public func transformsURL(_ id: UUID) -> URL { captureFolder(id).appending(path: "transforms.json") }
    public func pointsURL(_ id: UUID) -> URL { captureFolder(id).appending(path: "points3D.ply") }
    public func trainingFolder(_ id: UUID) -> URL { folder(id).appending(path: "training", directoryHint: .isDirectory) }
    /// What msplat reads. Written again each time training starts.
    public func datasetFolder(_ id: UUID) -> URL { trainingFolder(id).appending(path: "dataset", directoryHint: .isDirectory) }
    public func checkpointURL(_ id: UUID) -> URL { trainingFolder(id).appending(path: "checkpoint.msplat") }
    public func previewURL(_ id: UUID) -> URL { trainingFolder(id).appending(path: "preview.jpg") }
    public func sceneURL(_ id: UUID) -> URL { folder(id).appending(path: "scene.ply") }
    /// The part of the scene inside its range, for sharing. In its own folder so that it is also called scene.ply.
    public func croppedSceneURL(_ id: UUID) -> URL { sharedFolder(id).appending(path: "scene.ply") }
    private func sharedFolder(_ id: UUID) -> URL { folder(id).appending(path: "shared", directoryHint: .isDirectory) }
    public func thumbnailURL(_ id: UUID) -> URL { folder(id).appending(path: "thumbnail.jpg") }

    public static func imageFileName(index: Int) -> String { String(format: "frame_%04d.jpg", index) }
    public static func depthFileName(index: Int) -> String { String(format: "frame_%04d.depth", index) }

    public func firstImageURL(_ id: UUID) -> URL { imagesFolder(id).appending(path: Self.imageFileName(index: 1)) }

    // MARK: Folder operations

    /// Creates the scene folder with empty `capture/images` and `capture/depth`.
    public func createSceneFolder(_ id: UUID) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: imagesFolder(id), withIntermediateDirectories: true)
        try fm.createDirectory(at: depthFolder(id), withIntermediateDirectories: true)
    }

    /// Empties the capture so photos can be taken again.
    public func resetCapture(_ id: UUID) throws {
        try removeIfPresent(captureFolder(id))
        try removeIfPresent(trainingFolder(id))
        try createSceneFolder(id)
    }

    public func deleteScene(_ id: UUID) throws { try removeIfPresent(folder(id)) }
    public func deleteCaptureData(_ id: UUID) throws {
        try removeIfPresent(captureFolder(id))
        try removeIfPresent(trainingFolder(id))
    }
    public func deleteTraining(_ id: UUID) throws { try removeIfPresent(trainingFolder(id)) }

    public func ensureTrainingFolder(_ id: UUID) throws {
        try FileManager.default.createDirectory(at: trainingFolder(id), withIntermediateDirectories: true)
    }

    /// Fails if the scene's folder is gone, so that a deleted scene does not come back.
    public func prepareSharedFolder(_ id: UUID) throws {
        let url = sharedFolder(id)
        guard !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }
    public func deleteCroppedScene(_ id: UUID) throws { try removeIfPresent(sharedFolder(id)) }

    /// Scene ids that have a folder on disk.
    public func folderIDs() -> [UUID] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        return names.compactMap(UUID.init(uuidString:))
    }

    private func removeIfPresent(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Atomic writes

    /// A temporary path next to `url`, for writing a file that will replace it.
    public static func temporaryURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: ".\(UUID().uuidString)-\(url.lastPathComponent)")
    }

    /// Moves `temporary` over `url` in one step (rename(2) on the same volume).
    public static func replace(_ url: URL, with temporary: URL) throws {
        let result = rename(temporary.path(percentEncoded: false), url.path(percentEncoded: false))
        if result != 0 {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            try? FileManager.default.removeItem(at: temporary)
            throw POSIXError(code)
        }
    }

    /// Writes data to a temporary file next to `url`, then replaces `url` with it.
    public static func write(_ data: Data, to url: URL) throws {
        let temporary = temporaryURL(for: url)
        do {
            try data.write(to: temporary)
            try replace(url, with: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// Lets `produce` write a temporary file, then replaces `url` with it.
    /// If `produce` throws, `url` is left untouched.
    public static func replaceFile(at url: URL, produce: (URL) throws -> Void) throws {
        let temporary = temporaryURL(for: url)
        do {
            try produce(temporary)
            try replace(url, with: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }
}
