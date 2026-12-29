import Foundation
import GSModel
import Metal
import MetalSplatter
import Observation
import SplatIO
import simd

/// State of a viewer: the camera, and whether the scene has loaded.
@MainActor
@Observable
public final class SplatViewerModel {
    public var camera: OrbitCamera
    public private(set) var isLoaded = false
    public private(set) var loadError: String?
    public let sceneURL: URL

    public init(sceneURL: URL, initialPose: CameraPose?, orbitCenter: SIMD3<Float>?) {
        self.sceneURL = sceneURL
        if let initialPose {
            camera = OrbitCamera(pose: initialPose, target: orbitCenter)
        } else {
            let target = orbitCenter ?? .zero
            camera = OrbitCamera(target: target, yaw: 0, pitch: 0.3, distance: 1.5)
        }
    }

    /// The viewpoint shown now, for "今の視点にする".
    public var currentPose: CameraPose { camera.pose }

    func markLoaded() { isLoaded = true }
    func markFailed(_ message: String) { loadError = message }
}

/// Loads a scene.ply into MetalSplatter.
public enum SplatSceneLoader {
    public static func loadChunk(url: URL, device: MTLDevice) async throws -> SplatChunk {
        let points = try await AutodetectSceneReader(url).readAll()
        return try SplatChunk(device: device, from: points)
    }
}

#if os(iOS)
import MetalKit
import SwiftUI
import UIKit

/// Shows a scene.ply. One finger orbits, pinch zooms, two fingers pan.
public struct SplatViewer: UIViewRepresentable {
    let model: SplatViewerModel

    public init(model: SplatViewerModel) {
        self.model = model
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

    public func updateUIView(_ view: MTKView, context: Context) {}

    public static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
        view.delegate = nil
        view.isPaused = true
    }

    @MainActor
    public final class Coordinator: NSObject, MTKViewDelegate {
        let model: SplatViewerModel
        private var renderer: SplatRenderer?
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

            let colorFormat = view.colorPixelFormat, depthFormat = view.depthStencilPixelFormat
            let url = model.sceneURL
            Task { [weak self] in
                do {
                    let renderer = try SplatRenderer(device: device, colorFormat: colorFormat, depthFormat: depthFormat,
                                                     sampleCount: 1, maxViewCount: 1, maxSimultaneousRenders: 3)
                    let chunk = try await SplatSceneLoader.loadChunk(url: url, device: device)
                    await renderer.addChunk(chunk)
                    self?.renderer = renderer
                    self?.model.markLoaded()
                } catch {
                    self?.model.markFailed(error.localizedDescription)
                }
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
            guard let renderer, renderer.isReadyToRender, let commandQueue,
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
