import Foundation
import GSCapture
import Metal
import MetalSplatter
import SplatIO
import Testing
import simd
@testable import GSViewer

struct PointCloudLoaderTests {
    let points = [
        ColoredPoint(position: SIMD3(1, -2, 3.5), color: SIMD3(4, 5, 6)),
        ColoredPoint(position: SIMD3(-0.25, 0, 10), color: SIMD3(255, 0, 128)),
    ]

    @Test func readsWhatTheCaptureWrites() throws {
        let splats = try PointCloudLoader.parse(PointCloudPLY.encode(points))
        #expect(splats.map(\.position) == points.map(\.position))
        #expect(splats.map(\.color.asSRGBUInt8) == points.map(\.color))
        #expect(splats.allSatisfy { $0.opacity.asLinearFloat == 1 })
    }

    @Test func rejectsBrokenFiles() {
        let data = PointCloudPLY.encode(points)
        #expect(throws: PointCloudLoader.LoadError.truncated) { try PointCloudLoader.parse(data.dropLast()) }
        #expect(throws: PointCloudLoader.LoadError.empty) { try PointCloudLoader.parse(PointCloudPLY.encode([])) }
        #expect(throws: PointCloudLoader.LoadError.unsupportedFormat) { try PointCloudLoader.parse(Data("ply\n".utf8)) }
    }

    /// Draws a point in front of the camera and checks its color, then hides it as the viewer does.
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
    func pointIsDrawnUntilItsChunkIsDisabled() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).ply")
        defer { try? FileManager.default.removeItem(at: url) }
        try PointCloudPLY.write([ColoredPoint(position: SIMD3(0, 0, -0.1), color: SIMD3(255, 0, 0))], to: url)

        let renderer = try SplatRenderer(device: device, colorFormat: .bgra8Unorm_srgb, depthFormat: .depth32Float,
                                         sampleCount: 1, maxViewCount: 1, maxSimultaneousRenders: 3)
        let id = await renderer.addChunk(try await PointCloudLoader.loadChunk(url: url, device: device))
        let shown = try centerPixel(renderer, device: device)
        #expect(shown.z > 200 && shown.y < 30 && shown.x < 30)

        await renderer.setChunkEnabled(id, enabled: false)
        #expect(try centerPixel(renderer, device: device) == .zero)
    }

    /// Blue, green and red of the middle pixel.
    private func centerPixel(_ renderer: SplatRenderer, device: MTLDevice) throws -> SIMD3<UInt8> {
        let size = 64
        func texture(_ format: MTLPixelFormat, _ storage: MTLStorageMode) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            d.usage = .renderTarget
            d.storageMode = storage
            return try #require(device.makeTexture(descriptor: d))
        }
        let color = try texture(.bgra8Unorm_srgb, .shared)
        let depth = try texture(.depth32Float, .private)
        let buffer = try #require(device.makeCommandQueue()?.makeCommandBuffer())
        let viewport = SplatRenderer.ViewportDescriptor(
            viewport: MTLViewport(originX: 0, originY: 0, width: Double(size), height: Double(size), znear: 0, zfar: 1),
            projectionMatrix: ViewerProjection.matrix(aspect: 1), viewMatrix: matrix_identity_float4x4,
            screenSize: SIMD2(size, size))
        let didRender = try renderer.render(viewports: [viewport], colorTexture: color, colorStoreAction: .store,
                                            depthTexture: depth, rasterizationRateMap: nil, renderTargetArrayLength: 0,
                                            sortTimeout: 5, to: buffer)
        #expect(didRender)
        buffer.commit()
        buffer.waitUntilCompleted()
        var pixel = [UInt8](repeating: 0, count: 4)
        color.getBytes(&pixel, bytesPerRow: size * 4, from: MTLRegionMake2D(size / 2, size / 2, 1, 1), mipmapLevel: 0)
        return SIMD3(pixel[0], pixel[1], pixel[2])
    }
}
