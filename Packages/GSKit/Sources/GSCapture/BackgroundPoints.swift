import Foundation
import simd

/// Starting points for what LiDAR cannot measure: buildings, hills and the sky.
/// Without them training stretches nearby Gaussians to paint the background, so it appears in front.
/// The distance is unknown, so points are spread along the pixel's ray and training sorts them out.
public struct BackgroundPointBuilder: Sendable {
    /// Points added when every pixel of every photo is background. Fewer background pixels add fewer points.
    public var maxPoints: Int = 40_000
    /// Starts where `PointCloudBuilder` stops using LiDAR.
    public var minDistance: Float = 4
    public var maxDistance: Float = 40

    public init() {}

    /// `frameCount` is the number of frames in `frames`, which is read one frame at a time.
    /// The same input always gives the same points.
    public func build(frames: some Sequence<DepthFrame>, frameCount: Int) -> [ColoredPoint] {
        guard frameCount > 0 else { return [] }
        var random = SplitMix64(state: 0)
        var points: [ColoredPoint] = []
        for frame in frames {
            var pixels = frame.depth.indices.filter { isBackground(frame.depth[$0]) }
            let share = Double(pixels.count) / Double(frame.depth.count)
            let count = min(pixels.count, Int(Double(maxPoints) / Double(frameCount) * share))
            for n in 0..<count {
                pixels.swapAt(n, Int.random(in: n..<pixels.count, using: &random))
                let i = pixels[n]
                // Even in log distance: nearby background needs denser points than far background.
                let depth = exp(Float.random(in: log(minDistance)...log(maxDistance), using: &random))
                let position = frame.worldPoint(u: Float(i % frame.width) + 0.5, v: Float(i / frame.width) + 0.5, depth: depth)
                points.append(ColoredPoint(position: position,
                                           color: SIMD3(frame.rgb[i * 3], frame.rgb[i * 3 + 1], frame.rgb[i * 3 + 2])))
            }
        }
        return points
    }

    /// Low confidence alone does not count: dark or shiny things nearby have it too.
    private func isBackground(_ depth: Float) -> Bool {
        !depth.isFinite || depth <= 0 || depth > minDistance
    }
}

private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
