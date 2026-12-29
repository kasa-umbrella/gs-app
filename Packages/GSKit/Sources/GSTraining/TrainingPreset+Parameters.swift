import Foundation
import GSModel
import MsplatBridge
#if canImport(Darwin)
import Darwin
#endif

extension TrainingPreset {
    /// Image downscale passed to the dataset (4 → 480×360, 2 → 960×720 for 1920×1440 photos).
    public var downscale: Int {
        switch self {
        case .fast, .standard: 4
        case .quality: 2
        }
    }

    public var steps: Int {
        switch self {
        case .fast: 1000
        case .standard, .quality: 2000
        }
    }

    /// Densification runs after `warmupLength` and until half of the steps.
    public var warmupLength: Int {
        switch self {
        case .fast: 200
        case .standard, .quality: 500
        }
    }

    public var shDegreeInterval: Int {
        switch self {
        case .fast: 500
        case .standard, .quality: 1000
        }
    }

    /// Memory for Gaussians and training buffers, from measurements on the garden scene.
    var fixedMemoryBytes: UInt64 {
        switch self {
        case .fast: 850_000_000
        case .standard: 1_850_000_000
        case .quality: 2_200_000_000
        }
    }

    /// msplat keeps each loaded image as float RGB, about three times over.
    public func requiredMemoryBytes(frameCount: Int, imageWidth: Int, imageHeight: Int) -> UInt64 {
        let w = UInt64(imageWidth / downscale), h = UInt64(imageHeight / downscale)
        return UInt64(frameCount) * w * h * 3 * 4 * 3 + fixedMemoryBytes
    }

    func msplatConfig() -> MSPConfig {
        let config = MSPConfig()
        config.iterations = steps
        config.shDegree = 1
        config.shDegreeInterval = shDegreeInterval
        config.warmupLength = warmupLength
        config.numDownscales = 0
        config.keepCrs = true
        config.backgroundRed = 0
        config.backgroundGreen = 0
        config.backgroundBlue = 0
        return config
    }
}

public enum MemoryBudget {
    /// Memory the app can still allocate.
    public static func availableBytes() -> UInt64 {
        #if os(iOS)
        return UInt64(os_proc_available_memory())
        #else
        return ProcessInfo.processInfo.physicalMemory / 2
        #endif
    }

    /// Presets that fit in the memory available now.
    public static func allowedPresets(frameCount: Int, imageWidth: Int, imageHeight: Int,
                                      available: UInt64 = availableBytes()) -> Set<TrainingPreset> {
        Set(TrainingPreset.allCases.filter {
            $0.requiredMemoryBytes(frameCount: frameCount, imageWidth: imageWidth, imageHeight: imageHeight) <= available
        })
    }
}
