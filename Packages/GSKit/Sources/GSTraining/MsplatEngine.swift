import Foundation
import MsplatBridge

/// Swift face of msplat. Every call throws instead of crashing on engine or GPU errors.
/// Use one engine from one thread.
public final class MsplatEngine {
    private let trainer: MSPTrainer

    /// Points msplat at the metallib built for the running platform. Call once before creating an engine.
    public static func configure() {
        #if targetEnvironment(simulator)
        let sdk = "iphonesimulator"
        #elseif os(iOS)
        let sdk = "iphoneos"
        #else
        let sdk = "macosx"
        #endif
        guard let url = Bundle.module.url(forResource: "default", withExtension: "metallib", subdirectory: "Metal/\(sdk)") else {
            fatalError("default.metallib for \(sdk) is missing. Run scripts/build-msplat.sh")
        }
        MSPTrainer.setMetallibPath(url.path(percentEncoded: false))
    }

    /// Loads the nerfstudio dataset in `datasetFolder` and prepares training.
    public init(datasetFolder: URL, downscale: Int, config: MSPConfig) throws {
        MSPTrainer.clearGPUError()
        trainer = try MSPTrainer(datasetPath: datasetFolder.path(percentEncoded: false),
                                 downscale: Float(downscale), config: config)
    }

    public var iteration: Int { trainer.iteration }
    public var splatCount: Int { trainer.splatCount }
    public var cameraCount: Int { trainer.cameraCount }

    public func step() throws { try trainer.step() }

    /// Camera-to-world of a dataset camera in msplat's normalized coordinates (row-major).
    public func cameraPose(_ index: Int) -> [Float] {
        var m = [Float](repeating: 0, count: 16)
        m.withUnsafeMutableBufferPointer { trainer.cameraPose(at: index, matrix: $0.baseAddress!) }
        return m
    }

    /// RGBA8 pixels rendered from `pose` (normalized coordinates) with the intrinsics of camera `referenceCamera`.
    public func render(pose: [Float], referenceCamera: Int = 0) throws -> (pixels: Data, width: Int, height: Int) {
        var w = 0, h = 0
        let data = try pose.withUnsafeBufferPointer { p in
            try trainer.renderRGBA(fromPose: p.baseAddress!, referenceCamera: referenceCamera, width: &w, height: &h)
        }
        return (data, w, h)
    }

    public func saveCheckpoint(to url: URL) throws { try trainer.saveCheckpoint(toPath: url.path(percentEncoded: false)) }
    public func loadCheckpoint(from url: URL) throws { try trainer.loadCheckpoint(fromPath: url.path(percentEncoded: false)) }
    public func exportPly(to url: URL) throws { try trainer.exportPly(toPath: url.path(percentEncoded: false)) }
}
