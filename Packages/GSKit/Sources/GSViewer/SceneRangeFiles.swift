import CoreGraphics
import Foundation
import GSModel
import Metal
import MetalSplatter
import simd

/// The files that follow a scene's range: the cropped scene to share, and the thumbnail.
/// `scene.ply` itself is never changed.
public enum SceneRangeFiles {
    static let thumbnailSize = 720

    /// Call before saving the range, so that a range is never set without its files.
    @concurrent
    public static func write(range: SceneRange?, camera: OrbitCamera, store: SceneStore, sceneID: UUID) async throws {
        let url = store.sceneURL(sceneID)
        if let range {
            let cropped = try ScenePLY.crop(Data(contentsOf: url, options: .mappedIfSafe), to: range)
            try store.prepareSharedFolder(sceneID)
            try SceneStore.write(cropped, to: store.croppedSceneURL(sceneID))
        }
        // Without a new picture the old one stays, which is better than failing.
        if let image = try? await thumbnail(url: url, range: range, camera: camera), let jpeg = JPEG.encode(image) {
            try SceneStore.write(jpeg, to: store.thumbnailURL(sceneID))
        }
    }

    enum RenderError: Error { case unavailable }

    /// Draws the scene as the viewer opens it, cut to the middle square.
    static func thumbnail(url: URL, range: SceneRange?, camera: OrbitCamera, size: Int = thumbnailSize) async throws -> CGImage {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw RenderError.unavailable }
        let renderer = try SplatRenderer(device: device, colorFormat: .bgra8Unorm_srgb, depthFormat: .depth32Float,
                                         sampleCount: 1, maxViewCount: 1, maxSimultaneousRenders: 1)
        let id = try await SplatSceneLoader.add(url: url, to: renderer, range: range).id
        await renderer.setChunkEnabled(id, enabled: true)

        func texture(_ format: MTLPixelFormat, _ storage: MTLStorageMode) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            d.usage = .renderTarget
            d.storageMode = storage
            guard let texture = device.makeTexture(descriptor: d) else { throw RenderError.unavailable }
            return texture
        }
        let color = try texture(.bgra8Unorm_srgb, .shared)
        let depth = try texture(.depth32Float, .private)
        guard let buffer = queue.makeCommandBuffer() else { throw RenderError.unavailable }
        let viewport = SplatRenderer.ViewportDescriptor(
            viewport: MTLViewport(originX: 0, originY: 0, width: Double(size), height: Double(size), znear: 0, zfar: 1),
            projectionMatrix: ViewerProjection.matrix(aspect: 1, fovy: ViewerProjection.squareFovy),
            viewMatrix: camera.viewMatrix, screenSize: SIMD2(size, size))
        guard try renderer.render(viewports: [viewport], colorTexture: color, colorStoreAction: .store,
                                  depthTexture: depth, rasterizationRateMap: nil, renderTargetArrayLength: 0,
                                  sortTimeout: 5, to: buffer) else { throw RenderError.unavailable }
        buffer.commit()
        await buffer.completed()
        guard buffer.status == .completed else { throw RenderError.unavailable }

        var pixels = Data(count: size * size * 4)
        pixels.withUnsafeMutableBytes {
            color.getBytes($0.baseAddress!, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        }
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw RenderError.unavailable }
        return image
    }
}
