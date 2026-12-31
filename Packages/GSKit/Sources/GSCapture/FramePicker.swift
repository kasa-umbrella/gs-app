import Foundation
import simd

/// Picks the sharpest of the frames seen within a short time whenever a new photo is needed.
/// `Frame` holds camera buffers, so only the best one so far is kept.
struct FramePicker<Frame> {
    /// Frames compared for one photo span this long.
    var window: TimeInterval = 0.2
    /// Below this (see `Sharpness`) a photo is a plain wall, black, or badly blurred, and training gets nothing from it.
    /// Measured on 476 photos: those below 40 were all of this kind, usable ones started at 90.
    var minSharpness: Float = 40

    enum Result {
        case none
        case photo(Frame)
        /// Nothing in the window was sharp enough.
        case unclear
    }

    private(set) var selector: FrameSelector
    /// Whether a photo is needed here and frames are being compared for it.
    var isComparing: Bool { windowStart != nil }
    private var windowStart: TimeInterval?
    private var best: (frame: Frame, transform: simd_float4x4, sharpness: Float)?

    init(selector: FrameSelector = FrameSelector()) {
        self.selector = selector
    }

    /// Call for every frame. `frame` and `sharpness` are evaluated only when they are needed.
    mutating func add(_ transform: simd_float4x4, time: TimeInterval,
                      sharpness: () -> Float, frame: () -> Frame) -> Result {
        if selector.isCandidate(transform, time: time) {
            if windowStart == nil { windowStart = time }
            let value = sharpness()
            if value > best?.sharpness ?? -1 { best = (frame(), transform, value) }
        }
        guard let start = windowStart, time - start >= window else { return .none }
        defer { reset() }
        guard let best, best.sharpness >= minSharpness else { return .unclear }
        selector.keep(best.transform)
        return .photo(best.frame)
    }

    /// Forgets the frames compared so far, such as when capture is paused.
    mutating func reset() {
        windowStart = nil
        best = nil
    }
}

/// Opens once tracking has been normal and the exposure steady for a while.
/// ARKit still corrects the camera position right after it starts, and the first photos used to be misplaced.
struct StartGate {
    var settleTime: TimeInterval = 1
    /// Start anyway after this long when the exposure keeps changing.
    var timeout: TimeInterval = 3

    private(set) var isOpen = false
    private var normalSince: TimeInterval?
    private var steadySince: TimeInterval?

    /// Call for every frame until it returns true.
    mutating func update(isTracking: Bool, isAdjustingExposure: Bool, time: TimeInterval) -> Bool {
        if isOpen { return true }
        guard isTracking else {
            normalSince = nil
            steadySince = nil
            return false
        }
        let normal = normalSince ?? time
        normalSince = normal
        steadySince = isAdjustingExposure ? nil : steadySince ?? time
        isOpen = steadySince.map { time - $0 >= settleTime } ?? false || time - normal >= timeout
        return isOpen
    }
}

enum Sharpness {
    /// Variance of the Laplacian of 8-bit luma: high for crisp detail, near zero for blur and plain surfaces.
    /// Neighbors are 2 pixels away so that sensor noise counts less. Samples every 4th pixel.
    static func measure(luma: UnsafePointer<UInt8>, width: Int, height: Int, rowBytes: Int) -> Float {
        var sum = 0, squares = 0, count = 0
        for y in stride(from: 4, to: height - 4, by: 4) {
            let row = luma + y * rowBytes
            for x in stride(from: 4, to: width - 4, by: 4) {
                let p = row + x
                let v = 4 * Int(p[0]) - Int(p[-2]) - Int(p[2]) - Int(p[-2 * rowBytes]) - Int(p[2 * rowBytes])
                sum += v
                squares += v * v
                count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = Double(sum) / Double(count)
        return Float(Double(squares) / Double(count) - mean * mean)
    }
}
