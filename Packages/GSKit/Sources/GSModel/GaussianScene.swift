import simd
import Foundation
import SwiftData

/// One Gaussian Splatting scene: its capture, training state and result.
/// Large files live in the scene's folder (see `SceneStore`); this record holds the small state.
@Model
public final class GaussianScene {
    @Attribute(.unique) public var id: UUID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date
    public var status: SceneStatus
    /// 0...1, used while training and when interrupted.
    public var progress: Double
    public var preset: TrainingPreset
    /// Number of photos in the capture.
    public var frameCount: Int
    /// Whether `capture/` still exists.
    public var hasCaptureData: Bool
    /// Whether `scene.ply` exists. A retrain keeps the previous result viewable until it finishes.
    public var hasScene: Bool
    /// Orbit center (x, y, z) in ARKit world coordinates. Set when capture starts.
    public var orbitCenter: [Float]?
    /// Viewpoint the viewer opens with, in ARKit world coordinates. Set when training finishes.
    public var initialPose: CameraPose?
    public var failureReason: String?
    /// Center (x, y, z) and distance of what the photos were aimed at. Set when training finishes,
    /// or when the range is first opened for scenes trained before that.
    public var subjectCenter: [Float]?
    public var subjectDistance: Float?
    /// Only what is within this distance of the subject is shown and shared. Nil shows everything.
    public var rangeRadius: Float?

    public init(id: UUID = UUID(), name: String, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.status = .capturing
        self.progress = 0
        self.preset = .standard
        self.frameCount = 0
        self.hasCaptureData = true
        self.hasScene = false
        self.orbitCenter = nil
        self.initialPose = nil
        self.failureReason = nil
        self.subjectCenter = nil
        self.subjectDistance = nil
        self.rangeRadius = nil
    }

    public var orbitCenterVector: SIMD3<Float>? {
        guard let c = orbitCenter, c.count == 3 else { return nil }
        return SIMD3(c[0], c[1], c[2])
    }

    public var subject: SceneSubject? {
        get {
            guard let c = subjectCenter, c.count == 3, let subjectDistance else { return nil }
            return SceneSubject(center: SIMD3(c[0], c[1], c[2]), distance: subjectDistance)
        }
        set {
            subjectCenter = newValue.map { [$0.center.x, $0.center.y, $0.center.z] }
            subjectDistance = newValue?.distance
        }
    }

    public var range: SceneRange? {
        guard let subject, let rangeRadius else { return nil }
        return SceneRange(center: subject.center, radius: rangeRadius)
    }

    public func touch() { updatedAt = .now }
}

public enum SceneStatus: String, Codable, Sendable {
    /// Photos are being taken, or taken but training has not been started.
    case capturing
    case training
    case interrupted
    case ready
    case failed
}

public enum TrainingPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case fast
    case standard
    case quality

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fast: "速さ優先"
        case .standard: "標準"
        case .quality: "きれい"
        }
    }
}

/// A 4x4 camera-to-world matrix, row-major, in ARKit world coordinates (OpenGL camera convention).
public struct CameraPose: Codable, Sendable, Equatable {
    public var cameraToWorld: [Float]

    public init(cameraToWorld: [Float]) {
        precondition(cameraToWorld.count == 16)
        self.cameraToWorld = cameraToWorld
    }

    public init(_ matrix: simd_float4x4) {
        var values = [Float](repeating: 0, count: 16)
        for row in 0..<4 {
            for column in 0..<4 {
                values[row * 4 + column] = matrix[column][row]
            }
        }
        self.cameraToWorld = values
    }

    public var matrix: simd_float4x4 {
        var m = simd_float4x4()
        for row in 0..<4 {
            for column in 0..<4 {
                m[column][row] = cameraToWorld[row * 4 + column]
            }
        }
        return m
    }

    public var position: SIMD3<Float> {
        SIMD3(cameraToWorld[3], cameraToWorld[7], cameraToWorld[11])
    }
}
