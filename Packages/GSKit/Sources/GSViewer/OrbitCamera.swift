import Foundation
import GSModel
import simd

/// A camera that circles a target point. Coordinates are ARKit world coordinates (y up, meters).
public struct OrbitCamera: Sendable, Equatable {
    public var target: SIMD3<Float>
    /// Angle around the y axis.
    public var yaw: Float
    /// Angle above the horizontal plane.
    public var pitch: Float
    public var distance: Float

    public static let pitchLimit: Float = 1.45
    public static let distanceRange: ClosedRange<Float> = 0.05...50

    public init(target: SIMD3<Float>, yaw: Float, pitch: Float, distance: Float) {
        self.target = target
        self.yaw = yaw
        self.pitch = pitch
        self.distance = distance
    }

    /// Places the camera at `pose`'s position, looking at `target`.
    /// Without a target, it looks 1 m ahead of the pose.
    public init(pose: CameraPose, target: SIMD3<Float>?) {
        let m = pose.matrix
        let position = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let forward = -SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        var center = target ?? (position + simd_normalize(forward))
        var offset = position - center
        if simd_length(offset) < 1e-3 {
            center = position + simd_normalize(forward)
            offset = position - center
        }
        let d = simd_length(offset)
        self.init(target: center,
                  yaw: atan2(offset.x, offset.z),
                  pitch: asin(max(-1, min(1, offset.y / d))),
                  distance: d)
    }

    /// The camera a scene opens with.
    public init(initialPose: CameraPose?, orbitCenter: SIMD3<Float>?) {
        if let initialPose {
            self.init(pose: initialPose, target: orbitCenter)
        } else {
            self.init(target: orbitCenter ?? .zero, yaw: 0, pitch: 0.3, distance: 1.5)
        }
    }

    public var eye: SIMD3<Float> {
        target + distance * SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
    }

    public var viewMatrix: simd_float4x4 {
        let f = simd_normalize(target - eye)
        let r = simd_normalize(simd_cross(f, SIMD3(0, 1, 0)))
        let u = simd_cross(r, f)
        let e = eye
        return simd_float4x4(rows: [
            SIMD4(r.x, r.y, r.z, -simd_dot(r, e)),
            SIMD4(u.x, u.y, u.z, -simd_dot(u, e)),
            SIMD4(-f.x, -f.y, -f.z, simd_dot(f, e)),
            SIMD4(0, 0, 0, 1),
        ])
    }

    public var pose: CameraPose { CameraPose(viewMatrix.inverse) }

    /// Drag: horizontal turns around the target, vertical tilts. Values are in points.
    public mutating func rotate(dx: Float, dy: Float) {
        yaw -= dx * 0.008
        pitch = max(-Self.pitchLimit, min(Self.pitchLimit, pitch + dy * 0.008))
    }

    /// Pinch: scale > 1 moves closer.
    public mutating func zoom(scale: Float) {
        guard scale > 0 else { return }
        distance = max(Self.distanceRange.lowerBound, min(Self.distanceRange.upperBound, distance / scale))
    }

    /// Two-finger drag: moves the target in the view plane. `viewHeight` is in points.
    public mutating func pan(dx: Float, dy: Float, viewHeight: Float, fovy: Float) {
        let view = viewMatrix
        let right = SIMD3(view[0][0], view[1][0], view[2][0])
        let up = SIMD3(view[0][1], view[1][1], view[2][1])
        let metersPerPoint = 2 * distance * tan(fovy / 2) / max(viewHeight, 1)
        target += (-dx * right + dy * up) * metersPerPoint
    }
}

public enum ViewerProjection {
    /// Vertical field of view, close to the iPhone wide camera held upright.
    public static let fovy: Float = 65 * .pi / 180

    /// Field of view of the middle square of a 3:4 photo.
    static let squareFovy: Float = 2 * atan(tan(fovy / 2) * 3 / 4)

    public static func matrix(aspect: Float, fovy: Float = fovy, near: Float = 0.01, far: Float = 100) -> simd_float4x4 {
        let ys = 1 / tan(fovy / 2)
        let xs = ys / aspect
        let zs = far / (near - far)
        return simd_float4x4(columns: (
            SIMD4(xs, 0, 0, 0),
            SIMD4(0, ys, 0, 0),
            SIMD4(0, 0, zs, -1),
            SIMD4(0, 0, zs * near, 0)
        ))
    }
}
