import Foundation
import simd

/// Decides which camera frames become photos of the capture.
public struct FrameSelector: Sendable {
    /// Keep a frame when the camera moved this far since the last kept one (meters)...
    public var minDistance: Float = 0.10
    /// ...or turned this much (radians).
    public var minAngle: Float = 10 * .pi / 180
    /// Frames taken while moving faster than this are likely blurred.
    public var maxSpeed: Float = 0.8
    public var maxAngularSpeed: Float = 1.2
    public var maxFrames: Int = 150
    /// Moving too fast for this long while a photo is needed is worth telling the user.
    public var tooFastDelay: TimeInterval = 0.3

    public private(set) var keptCount = 0
    private var lastKept: simd_float4x4?
    private var previous: (transform: simd_float4x4, time: TimeInterval)?
    /// Since when a photo has been needed but every frame was too fast.
    private var tooFastSince: TimeInterval?

    public init(keptCount: Int = 0) {
        self.keptCount = keptCount
    }

    /// Returns true if a photo is needed here and this frame may become it. Call for every frame with normal tracking.
    public mutating func isCandidate(_ transform: simd_float4x4, time: TimeInterval) -> Bool {
        defer { previous = (transform, time) }
        guard keptCount < maxFrames, isPhotoNeeded(at: transform) else {
            tooFastSince = nil
            return false
        }
        if let previous, time > previous.time {
            let dt = Float(time - previous.time)
            let speed = Self.distance(previous.transform, transform) / dt
            let turn = Self.angle(previous.transform, transform) / dt
            if speed > maxSpeed || turn > maxAngularSpeed {
                tooFastSince = tooFastSince ?? time
                return false
            }
        }
        tooFastSince = nil
        return true
    }

    /// Whether photos are being missed because the camera moves too fast.
    public func isTooFast(time: TimeInterval) -> Bool {
        tooFastSince.map { time - $0 >= tooFastDelay } ?? false
    }

    private func isPhotoNeeded(at transform: simd_float4x4) -> Bool {
        guard let lastKept else { return true }
        return Self.distance(lastKept, transform) >= minDistance || Self.angle(lastKept, transform) >= minAngle
    }

    /// Records that the frame taken at `transform` was kept.
    public mutating func keep(_ transform: simd_float4x4) {
        lastKept = transform
        keptCount += 1
    }

    static func distance(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
        simd_distance(SIMD3(a.columns.3.x, a.columns.3.y, a.columns.3.z), SIMD3(b.columns.3.x, b.columns.3.y, b.columns.3.z))
    }

    static func angle(_ a: simd_float4x4, _ b: simd_float4x4) -> Float {
        let ra = simd_float3x3(SIMD3(a.columns.0.x, a.columns.0.y, a.columns.0.z),
                               SIMD3(a.columns.1.x, a.columns.1.y, a.columns.1.z),
                               SIMD3(a.columns.2.x, a.columns.2.y, a.columns.2.z))
        let rb = simd_float3x3(SIMD3(b.columns.0.x, b.columns.0.y, b.columns.0.z),
                               SIMD3(b.columns.1.x, b.columns.1.y, b.columns.1.z),
                               SIMD3(b.columns.2.x, b.columns.2.y, b.columns.2.z))
        let r = ra.transpose * rb
        let trace = r[0][0] + r[1][1] + r[2][2]
        return acos(min(1, max(-1, (trace - 1) / 2)))
    }
}

/// What to do to get the photos that are still missing.
public enum CoverageHint: Sendable, Equatable {
    /// Which side around the orbit center still has no photos.
    case left
    case right
    /// The view is blurred, plain or too dark, so no photo is being taken.
    case unclear
    /// The camera moves too fast, so no photo is being taken.
    case tooFast

    public var message: String {
        switch self {
        case .left: "左側がまだ撮れていません"
        case .right: "右側がまだ撮れていません"
        case .unclear: "はっきり写っていません"
        case .tooFast: "ゆっくり動いてください"
        }
    }
}

/// Splits the horizontal circle around the orbit center into 12 directions of 30 degrees
/// and tracks which ones have photos.
public struct CoverageTracker: Sendable {
    public static let binCount = 12
    public let center: SIMD3<Float>
    public private(set) var covered = [Bool](repeating: false, count: binCount)
    private var lastHint: CoverageHint?

    public init(center: SIMD3<Float>) {
        self.center = center
    }

    public var coveredCount: Int { covered.filter { $0 }.count }

    static func azimuth(of p: SIMD3<Float>, around center: SIMD3<Float>) -> Float {
        atan2(p.z - center.z, p.x - center.x)
    }

    static func bin(_ azimuth: Float) -> Int {
        let a = azimuth < 0 ? azimuth + 2 * .pi : azimuth
        return min(binCount - 1, Int(a / (2 * .pi) * Float(binCount)))
    }

    public mutating func record(cameraPosition: SIMD3<Float>) {
        covered[Self.bin(Self.azimuth(of: cameraPosition, around: center))] = true
    }

    /// The side to move to so that the nearest uncovered direction gets photos, or nil when all are covered.
    public mutating func hint(cameraToWorld m: simd_float4x4) -> CoverageHint? {
        guard covered.contains(false), covered.contains(true) else { return nil }
        let position = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let current = Self.azimuth(of: position, around: center)
        let step = 2 * Float.pi / Float(Self.binCount)
        var best: (distance: Float, azimuth: Float)?
        for (i, isCovered) in covered.enumerated() where !isCovered {
            let target = (Float(i) + 0.5) * step
            var d = remainder(target - current, 2 * .pi)
            d = abs(d)
            if best == nil || d < best!.distance - 1e-3 { best = (d, target) }
        }
        guard let best else { return nil }
        let radius = max(0.3, simd_length(SIMD2(position.x - center.x, position.z - center.z)))
        let goal = SIMD3(center.x + radius * cos(best.azimuth), position.y, center.z + radius * sin(best.azimuth))
        let right = SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let side = simd_dot(goal - position, right)
        let hint: CoverageHint
        if abs(side) < 0.02, let lastHint {
            hint = lastHint
        } else {
            hint = side >= 0 ? .right : .left
        }
        lastHint = hint
        return hint
    }
}
