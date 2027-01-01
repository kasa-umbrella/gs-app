import Foundation
import simd

/// The part of a scene that is shown and shared: everything within `radius` of `center`.
/// ARKit world coordinates, meters.
public struct SceneRange: Sendable, Equatable {
    public var center: SIMD3<Float>
    public var radius: Float

    public init(center: SIMD3<Float>, radius: Float) {
        self.center = center
        self.radius = radius
    }

    public func contains(_ point: SIMD3<Float>) -> Bool { simd_distance(point, center) <= radius }
}

/// What the photos were aimed at.
public struct SceneSubject: Sendable, Equatable {
    public var center: SIMD3<Float>
    /// How far away the photos were taken, in meters.
    public var distance: Float

    public init(center: SIMD3<Float>, distance: Float) {
        self.center = center
        self.distance = distance
    }
}

/// Maps a slider (0...1) to a radius. Each step multiplies the radius, so small subjects are as easy
/// to cut out as large ones. The right end shows everything.
public struct RangeScale: Sendable, Equatable {
    public let minimum: Float
    public let maximum: Float

    /// - Parameter reach: The distance from the subject that holds nearly all of the scene.
    public init(subject: SceneSubject, reach: Float) {
        minimum = max(subject.distance * 0.2, 0.02)
        maximum = max(reach, minimum * 4)
    }

    /// The radius at `position`, or nil for everything.
    public func radius(at position: Double) -> Float? {
        guard position < 1 else { return nil }
        return minimum * pow(maximum / minimum, Float(max(position, 0)))
    }

    public func position(of radius: Float?) -> Double {
        guard let radius else { return 1 }
        return Double(min(max(log(radius / minimum) / log(maximum / minimum), 0), 1))
    }
}
