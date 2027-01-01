import Foundation
import GSModel
import MetalSplatter
import simd

/// Hides the splats of a loaded chunk that are outside a range, by making them transparent in place.
/// Positions stay the same, so nothing has to be sorted or loaded again while the range changes.
///
/// Create it after the chunk's splats are in their final order. Once the chunk is in a renderer,
/// call `apply` only inside `withChunkAccess`.
final class RangeFilter: @unchecked Sendable {
    private let chunk: SplatChunk
    private let original: [EncodedSplatPoint]
    private var center: SIMD3<Float>?
    private var distances: [Float] = []
    private var radius = Float.infinity

    init(chunk: SplatChunk) {
        self.chunk = chunk
        original = Array(UnsafeBufferPointer(start: chunk.splats.values, count: chunk.splats.count))
    }

    func apply(_ range: SceneRange?) {
        if let range, range.center != center {
            distances = distances(from: range.center)
            center = range.center
            write(from: radius, to: range.radius, all: true)
        } else if center != nil {
            write(from: radius, to: range?.radius ?? .infinity, all: false)
        }
    }

    private func write(from old: Float, to new: Float, all: Bool) {
        let splats = chunk.splats.values
        for i in original.indices {
            let isShown = distances[i] <= new
            guard all || isShown != (distances[i] <= old) else { continue }
            splats[i] = isShown ? original[i] : Self.hidden(at: Self.position(of: original[i]))
        }
        radius = new
    }

    func distances(from center: SIMD3<Float>) -> [Float] {
        original.map { simd_distance(Self.position(of: $0), center) }
    }

    /// The distance from `center` that holds 98% of the splats. The rest are strays far away.
    func reach(from center: SIMD3<Float>) -> Float? {
        let sorted = distances(from: center).filter(\.isFinite).sorted()
        return sorted.isEmpty ? nil : sorted[(sorted.count - 1) * 98 / 100]
    }

    private static func hidden(at position: SIMD3<Float>) -> EncodedSplatPoint {
        EncodedSplatPoint(position: position, colorSH0: .zero, opacity: 0, scale: SIMD3(repeating: 1e-3),
                          rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
    }

    /// The position is the first member of the layout shared with MetalSplatter's shaders, but is not public.
    private static func position(of splat: EncodedSplatPoint) -> SIMD3<Float> {
        withUnsafeBytes(of: splat) {
            SIMD3($0.loadUnaligned(fromByteOffset: 0, as: Float.self),
                  $0.loadUnaligned(fromByteOffset: 4, as: Float.self),
                  $0.loadUnaligned(fromByteOffset: 8, as: Float.self))
        }
    }
}
