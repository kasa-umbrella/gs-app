import Foundation
import GSModel
import Metal
import MetalSplatter
import Observation
import SplatIO
import simd

/// What the viewer draws.
public enum ViewerContent: Sendable, Hashable {
    /// The trained scene.
    case gaussians
    /// The LiDAR point cloud that training started from.
    case points
}

/// State of a viewer: the camera, what it shows, and whether that has loaded.
@MainActor
@Observable
public final class SplatViewerModel {
    public var camera: OrbitCamera
    public var content: ViewerContent = .gaussians
    public let sceneURL: URL
    public let pointsURL: URL
    /// The part of the trained scene that is shown. Nil shows everything. The point cloud is always shown whole.
    public var range: SceneRange?
    /// Where `reach` is measured from.
    let reachCenter: SIMD3<Float>?
    /// The distance from `reachCenter` that holds nearly all of the scene. Set when the scene has loaded.
    public internal(set) var reach: Float?
    private var states: [ViewerContent: LoadState] = [:]

    enum LoadState: Equatable {
        case loaded
        case failed(String)
    }

    /// Whether the content shown now has loaded.
    public var isLoaded: Bool { states[content] == .loaded }
    /// Why the content shown now could not be loaded.
    public var loadError: String? {
        if case .failed(let message) = states[content] { message } else { nil }
    }

    public init(sceneURL: URL, pointsURL: URL, camera: OrbitCamera, range: SceneRange?, reachCenter: SIMD3<Float>? = nil) {
        self.sceneURL = sceneURL
        self.pointsURL = pointsURL
        self.camera = camera
        self.range = range
        self.reachCenter = reachCenter
    }

    /// The viewpoint shown now, for "今の視点にする".
    public var currentPose: CameraPose { camera.pose }

    func setState(_ state: LoadState?, for content: ViewerContent) { states[content] = state }
}

/// Loads a scene.ply into MetalSplatter.
public enum SplatSceneLoader {
    public static func loadChunk(url: URL, device: MTLDevice) async throws -> SplatChunk {
        let points = try await AutodetectSceneReader(url).readAll()
        return try SplatChunk(device: device, from: points)
    }

    /// Adds a scene to `renderer`, disabled, with only `range` visible.
    @concurrent
    static func add(url: URL, to renderer: SplatRenderer, range: SceneRange?) async throws -> (id: ChunkID, filter: RangeFilter) {
        let chunk = try await loadChunk(url: url, device: renderer.device)
        let id = await renderer.addChunk(chunk, enabled: false)
        let filter = await renderer.withChunkAccess {
            // `addChunk` has put the splats in their final order.
            let filter = RangeFilter(chunk: chunk)
            filter.apply(range)
            return filter
        }
        return (id, filter)
    }
}

#if os(iOS)
import MetalKit
import SwiftUI
import UIKit

/// Shows a scene.ply or its point cloud. One finger orbits, pinch zooms, two fingers pan.
public struct SplatViewer: UIViewRepresentable {
    let model: SplatViewerModel
    /// Read in `init` so that the enclosing view updates this one when it changes.
    private let content: ViewerContent
    private let range: SceneRange?

    public init(model: SplatViewerModel) {
        self.model = model
        content = model.content
        range = model.range
    }

    public func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    public func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = 1
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.preferredFramesPerSecond = 60
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
        return view
    }

    public func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.show(content)
        context.coordinator.updateRange()
    }

    public static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
        view.delegate = nil
        view.isPaused = true
    }

    @MainActor
    public final class Coordinator: NSObject, MTKViewDelegate {
        let model: SplatViewerModel
        private var renderer: SplatRenderer?
        private var content: ViewerContent = .gaussians
        private var chunks: [ViewerContent: ChunkID] = [:]
        private var filter: RangeFilter?
        private var appliedRange: SceneRange?
        private var isApplyingRange = false
        private var loading: Set<ViewerContent> = []
        private var commandQueue: MTLCommandQueue?
        private var drawableSize: CGSize = .zero
        private let inFlight = DispatchSemaphore(value: 3)
        private var lastPan: CGPoint = .zero
        private var lastTwoFingerPan: CGPoint = .zero
        private weak var view: MTKView?

        init(model: SplatViewerModel) {
            self.model = model
        }

        func attach(to view: MTKView) {
            self.view = view
            guard let device = view.device else { return }
            commandQueue = device.makeCommandQueue()

            let orbit = UIPanGestureRecognizer(target: self, action: #selector(handleOrbit(_:)))
            orbit.maximumNumberOfTouches = 1
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.minimumNumberOfTouches = 2
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            for recognizer in [orbit, pan, pinch] as [UIGestureRecognizer] {
                recognizer.delegate = self
                view.addGestureRecognizer(recognizer)
            }

            do {
                renderer = try SplatRenderer(device: device, colorFormat: view.colorPixelFormat,
                                             depthFormat: view.depthStencilPixelFormat,
                                             sampleCount: 1, maxViewCount: 1, maxSimultaneousRenders: 3)
                load(.gaussians)
            } catch {
                // Deferred because this runs during a SwiftUI update, which must not change the model.
                Task { [model] in
                    model.setState(.failed(error.localizedDescription), for: .gaussians)
                    model.setState(.failed(error.localizedDescription), for: .points)
                }
            }
        }

        /// Switches what is drawn. The point cloud is loaded the first time it is shown;
        /// after a failure, showing it again retries.
        func show(_ newContent: ViewerContent) {
            guard newContent != content else { return }
            content = newContent
            if chunks[newContent] == nil { load(newContent) }
            Task { await updateVisibility() }
        }

        private func load(_ target: ViewerContent) {
            guard let renderer, loading.insert(target).inserted else { return }
            let url = target == .gaussians ? model.sceneURL : model.pointsURL
            Task { [weak self] in
                // Cleared here because `show` runs during a SwiftUI update, which must not change the model.
                self?.model.setState(nil, for: target)
                do {
                    let id: ChunkID
                    switch target {
                    case .gaussians:
                        let range = self?.model.range
                        let (added, filter) = try await SplatSceneLoader.add(url: url, to: renderer, range: range)
                        id = added
                        if let center = self?.model.reachCenter { self?.model.reach = await Self.reach(filter, from: center) }
                        self?.filter = filter
                        self?.appliedRange = range
                    case .points:
                        let chunk = try await PointCloudLoader.loadChunk(url: url, device: renderer.device)
                        id = await renderer.addChunk(chunk, enabled: false)
                    }
                    self?.chunks[target] = id
                    self?.updateRange()
                    await self?.updateVisibility()
                    self?.model.setState(.loaded, for: target)
                } catch {
                    self?.model.setState(.failed(error.localizedDescription), for: target)
                }
                self?.loading.remove(target)
            }
        }

        /// Shows the model's range. While one range is being applied, newer ones replace each other, so dragging never falls behind.
        func updateRange() {
            guard let renderer, let filter, !isApplyingRange, appliedRange != model.range else { return }
            isApplyingRange = true
            Task {
                while appliedRange != model.range {
                    let range = model.range
                    await Self.apply(range, filter: filter, renderer: renderer)
                    appliedRange = range
                }
                isApplyingRange = false
            }
        }

        @concurrent
        private nonisolated static func apply(_ range: SceneRange?, filter: RangeFilter, renderer: SplatRenderer) async {
            await renderer.withChunkAccess { filter.apply(range) }
        }

        @concurrent
        private nonisolated static func reach(_ filter: RangeFilter, from center: SIMD3<Float>) async -> Float? {
            filter.reach(from: center)
        }

        /// Draws only the chunk of the current content. Repeats if the content changes while waiting for the renderer.
        private func updateVisibility() async {
            guard let renderer else { return }
            var applied: ViewerContent?
            while applied != content {
                let target = content
                for (key, id) in chunks { await renderer.setChunkEnabled(id, enabled: key == target) }
                applied = target
            }
        }

        @objc private func handleOrbit(_ recognizer: UIPanGestureRecognizer) {
            let t = recognizer.translation(in: recognizer.view)
            if recognizer.state == .began { lastPan = .zero }
            model.camera.rotate(dx: Float(t.x - lastPan.x), dy: Float(t.y - lastPan.y))
            lastPan = t
        }

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let t = recognizer.translation(in: recognizer.view)
            if recognizer.state == .began { lastTwoFingerPan = .zero }
            let height = Float(recognizer.view?.bounds.height ?? 1)
            model.camera.pan(dx: Float(t.x - lastTwoFingerPan.x), dy: Float(t.y - lastTwoFingerPan.y),
                             viewHeight: height, fovy: ViewerProjection.fovy)
            lastTwoFingerPan = t
        }

        @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            model.camera.zoom(scale: Float(recognizer.scale))
            recognizer.scale = 1
        }

        public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            drawableSize = size
        }

        public func draw(in view: MTKView) {
            // Without chunks, `render` would block the main thread waiting for a sort.
            guard let renderer, !chunks.isEmpty, renderer.isReadyToRender, let commandQueue,
                  let drawable = view.currentDrawable, drawableSize.width > 0 else { return }
            _ = inFlight.wait(timeout: .distantFuture)
            guard let commandBuffer = commandQueue.makeCommandBuffer() else {
                inFlight.signal()
                return
            }
            let semaphore = inFlight
            commandBuffer.addCompletedHandler { _ in semaphore.signal() }

            let aspect = Float(drawableSize.width / drawableSize.height)
            let viewport = SplatRenderer.ViewportDescriptor(
                viewport: MTLViewport(originX: 0, originY: 0, width: drawableSize.width, height: drawableSize.height,
                                      znear: 0, zfar: 1),
                projectionMatrix: ViewerProjection.matrix(aspect: aspect),
                viewMatrix: model.camera.viewMatrix,
                screenSize: SIMD2(Int(drawableSize.width), Int(drawableSize.height)))
            let didRender = (try? renderer.render(viewports: [viewport], colorTexture: drawable.texture,
                                                  colorStoreAction: .store, depthTexture: view.depthStencilTexture,
                                                  rasterizationRateMap: nil, renderTargetArrayLength: 0,
                                                  to: commandBuffer)) ?? false
            if didRender { commandBuffer.present(drawable) }
            commandBuffer.commit()
        }
    }
}

extension SplatViewer.Coordinator: UIGestureRecognizerDelegate {
    public nonisolated func gestureRecognizer(_ g: UIGestureRecognizer,
                                              shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
#endif
