import Foundation
import GSModel
import simd

/// Finds what the photos were aimed at, from the LiDAR depth in the middle of each photo.
enum SubjectFinder {
    static let depthRange: ClosedRange<Float> = 0.1...4
    /// Fewer depth pixels than this in the middle of a photo say nothing about the subject.
    static let minimumSamples = 200
    static let minimumPhotos = 4

    /// Returns nil when too few photos have depth in the middle, such as a distant view.
    static func find(in frames: some Sequence<DepthFrame>) -> SceneSubject? {
        var points: [SIMD3<Float>] = []
        var distances: [Float] = []
        for frame in frames {
            guard let distance = centerDepth(of: frame) else { continue }
            let m = frame.cameraToWorld
            let position = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            let forward = -SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
            points.append(position + distance * forward)
            distances.append(distance)
        }
        guard points.count >= minimumPhotos else { return nil }
        // The median keeps a few photos of something else from moving the center.
        let center = SIMD3(median(points.map(\.x)), median(points.map(\.y)), median(points.map(\.z)))
        return SceneSubject(center: center, distance: median(distances))
    }

    /// Median depth of the middle fifth of the photo in each direction.
    private static func centerDepth(of frame: DepthFrame) -> Float? {
        var samples: [Float] = []
        for y in (frame.height * 2 / 5)..<(frame.height * 3 / 5) {
            for x in (frame.width * 2 / 5)..<(frame.width * 3 / 5) {
                let i = y * frame.width + x
                if frame.confidence[i] >= 1, depthRange.contains(frame.depth[i]) { samples.append(frame.depth[i]) }
            }
        }
        return samples.count >= minimumSamples ? median(samples) : nil
    }

    private static func median(_ values: [Float]) -> Float { values.sorted()[values.count / 2] }
}
