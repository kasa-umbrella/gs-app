#if os(iOS)
import ARKit
import CoreImage
import Foundation
import GSModel
import Observation
import simd

/// Runs ARKit, picks frames and saves them as the scene's capture.
@MainActor
@Observable
public final class CaptureSession {
    nonisolated public static let minimumFrames = 20
    nonisolated public static let maximumFrames = 150

    public let session = ARSession()
    public let sceneID: UUID
    public private(set) var frameCount = 0
    public private(set) var hint: CoverageHint?
    public private(set) var orbitCenter: SIMD3<Float>?
    public private(set) var failure: String?
    public var isPaused = false {
        didSet { processor.setPaused(isPaused) }
    }

    public var canFinish: Bool { frameCount >= Self.minimumFrames }

    @ObservationIgnored private let processor: FrameProcessor

    public init(store: SceneStore, sceneID: UUID) {
        self.sceneID = sceneID
        self.processor = FrameProcessor(writer: CaptureWriter(store: store, sceneID: sceneID))
        processor.onUpdate = { [weak self] update in
            Task { @MainActor in self?.apply(update) }
        }
        session.delegate = processor
        session.delegateQueue = processor.queue
    }

    private func apply(_ update: FrameProcessor.Update) {
        switch update {
        case .frameCount(let count): frameCount = count
        case .orbitCenter(let center): orbitCenter = center
        case .hint(let hint): if self.hint != hint { self.hint = hint }
        case .failure(let message): failure = message
        }
    }

    public static var isSupported: Bool {
        ARWorldTrackingConfiguration.isSupported && ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    public func start() {
        let configuration = ARWorldTrackingConfiguration()
        configuration.frameSemantics = [.sceneDepth]
        configuration.isAutoFocusEnabled = true
        if let format = ARWorldTrackingConfiguration.supportedVideoFormats.first(where: {
            $0.imageResolution == CGSize(width: 1920, height: 1440)
        }) {
            configuration.videoFormat = format
        }
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    /// Stops the camera and waits until every selected photo is on disk.
    public func stop() async {
        session.pause()
        await processor.drain()
    }

    /// Stops capturing and builds the initial point cloud. Returns the number of photos.
    public func finish(store: SceneStore) async throws -> Int {
        await stop()
        let id = sceneID
        try await Task.detached(priority: .userInitiated) {
            _ = try CaptureWriter.buildPointCloud(store: store, sceneID: id)
        }.value
        return frameCount
    }
}

/// ARSession delegate that runs on its own queue.
final class FrameProcessor: NSObject, ARSessionDelegate, @unchecked Sendable {
    enum Update: Sendable {
        case frameCount(Int)
        case orbitCenter(SIMD3<Float>)
        case hint(CoverageHint?)
        case failure(String)
    }

    let queue = DispatchQueue(label: "GSCapture.frames", qos: .userInitiated)
    private let writeQueue = DispatchQueue(label: "GSCapture.write", qos: .userInitiated)
    private let writer: CaptureWriter
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    var onUpdate: (@Sendable (Update) -> Void)?

    // Touched only on `queue`.
    private var selector = FrameSelector()
    private var coverage: CoverageTracker?
    private var paused = false
    private var writing = false
    private var lastHintTime: TimeInterval = 0
    private var stopped = false

    init(writer: CaptureWriter) {
        self.writer = writer
        super.init()
        selector.maxFrames = CaptureSession.maximumFrames
    }

    func setPaused(_ value: Bool) {
        queue.async { self.paused = value }
    }

    func drain() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.stopped = true
                self.writeQueue.async { continuation.resume() }
            }
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !stopped else { return }
        let camera = frame.camera
        let transform = camera.transform
        guard case .normal = camera.trackingState, let sceneDepth = frame.sceneDepth else { return }

        if coverage == nil, let center = Self.centerPoint(frame: frame, depth: sceneDepth) {
            coverage = CoverageTracker(center: center)
            onUpdate?(.orbitCenter(center))
        }

        if frame.timestamp - lastHintTime > 0.25, coverage != nil {
            lastHintTime = frame.timestamp
            let hint = coverage?.hint(cameraToWorld: transform)
            onUpdate?(.hint(hint))
        }

        guard !paused, !writing, coverage != nil else { return }
        guard selector.consider(transform, time: frame.timestamp) else { return }

        coverage?.record(cameraPosition: SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z))
        writing = true
        let job = SaveJob(
            image: PixelBufferBox(frame.capturedImage),
            depth: PixelBufferBox(sceneDepth.depthMap),
            confidence: sceneDepth.confidenceMap.map(PixelBufferBox.init),
            intrinsics: camera.intrinsics,
            imageSize: camera.imageResolution,
            transform: transform
        )
        writeQueue.async {
            let update = self.save(job)
            self.queue.async { self.writing = false }
            self.onUpdate?(update)
        }
    }

    private struct SaveJob: @unchecked Sendable {
        var image: PixelBufferBox
        var depth: PixelBufferBox
        var confidence: PixelBufferBox?
        var intrinsics: simd_float3x3
        var imageSize: CGSize
        var transform: simd_float4x4
    }

    private func save(_ job: SaveJob) -> Update {
        do {
            let image = CIImage(cvPixelBuffer: job.image.buffer)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let jpeg = ciContext.jpegRepresentation(of: image, colorSpace: space,
                                                          options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9])
            else { throw CocoaError(.fileWriteUnknown) }
            let depth = makeDepthFrame(job, image: image, colorSpace: space)
            let k = job.intrinsics
            let count = try writer.append(jpeg: jpeg,
                                          imageWidth: Int(job.imageSize.width), imageHeight: Int(job.imageSize.height),
                                          fx: k[0][0], fy: k[1][1], cx: k[2][0], cy: k[2][1],
                                          cameraToWorld: job.transform, depth: depth)
            return .frameCount(count)
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    private func makeDepthFrame(_ job: SaveJob, image: CIImage, colorSpace: CGColorSpace) -> DepthFrame {
        let depthBuffer = job.depth.buffer
        let w = CVPixelBufferGetWidth(depthBuffer)
        let h = CVPixelBufferGetHeight(depthBuffer)
        let depth = Self.copy(depthBuffer, as: Float.self, width: w, height: h)
        let confidence = job.confidence.map { Self.copy($0.buffer, as: UInt8.self, width: w, height: h) }
            ?? [UInt8](repeating: 2, count: w * h)

        // Color at depth resolution.
        let sx = CGFloat(w) / job.imageSize.width
        let sy = CGFloat(h) / job.imageSize.height
        let small = image.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        ciContext.render(small, toBitmap: &rgba, rowBytes: w * 4,
                         bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: colorSpace)
        var rgb = [UInt8](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            rgb[i * 3] = rgba[i * 4]
            rgb[i * 3 + 1] = rgba[i * 4 + 1]
            rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }

        let k = job.intrinsics
        return DepthFrame(width: w, height: h,
                          fx: k[0][0] * Float(sx), fy: k[1][1] * Float(sy),
                          cx: k[2][0] * Float(sx), cy: k[2][1] * Float(sy),
                          cameraToWorld: job.transform, depth: depth, confidence: confidence, rgb: rgb)
    }

    private static func copy<T>(_ buffer: CVPixelBuffer, as: T.Type, width: Int, height: Int) -> [T] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var out = [T]()
        out.reserveCapacity(width * height)
        for y in 0..<height {
            let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: T.self)
            out.append(contentsOf: UnsafeBufferPointer(start: row, count: width))
        }
        return out
    }

    /// The point at the center of the view, from the median LiDAR depth around the image center.
    private static func centerPoint(frame: ARFrame, depth: ARDepthData) -> SIMD3<Float>? {
        let buffer = depth.depthMap
        let w = CVPixelBufferGetWidth(buffer)
        let h = CVPixelBufferGetHeight(buffer)
        let values = copy(buffer, as: Float.self, width: w, height: h)
        var samples: [Float] = []
        for y in (h / 2 - 3)...(h / 2 + 3) {
            for x in (w / 2 - 3)...(w / 2 + 3) {
                let d = values[y * w + x]
                if d.isFinite, d > 0.1 { samples.append(d) }
            }
        }
        guard !samples.isEmpty else { return nil }
        samples.sort()
        let d = samples[samples.count / 2]
        let k = frame.camera.intrinsics
        let size = frame.camera.imageResolution
        let u = Float(size.width) / 2, v = Float(size.height) / 2
        let x = (u - k[2][0]) / k[0][0] * d
        let y = -(v - k[2][1]) / k[1][1] * d
        let p = frame.camera.transform * SIMD4(x, y, -d, 1)
        return SIMD3(p.x, p.y, p.z)
    }
}

/// CVPixelBuffer handed between queues; ARKit buffers are not written after delivery.
struct PixelBufferBox: @unchecked Sendable {
    let buffer: CVPixelBuffer
    init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}
#endif
