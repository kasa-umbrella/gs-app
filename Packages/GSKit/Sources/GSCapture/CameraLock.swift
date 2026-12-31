#if os(iOS)
import ARKit
import AVFoundation

/// Keeps exposure and white balance the same in every photo of a capture.
/// Training assumes a surface looks the same from everywhere; automatic exposure breaks that.
enum CameraLock {
    private static var device: AVCaptureDevice? { ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera }

    static var isAdjusting: Bool {
        device.map { $0.isAdjustingExposure || $0.isAdjustingWhiteBalance } ?? false
    }

    static func lock() { set(exposure: .locked, whiteBalance: .locked) }
    static func unlock() { set(exposure: .continuousAutoExposure, whiteBalance: .continuousAutoWhiteBalance) }

    /// If the camera cannot be configured, capture goes on with automatic settings.
    private static func set(exposure: AVCaptureDevice.ExposureMode, whiteBalance: AVCaptureDevice.WhiteBalanceMode) {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
        if device.isWhiteBalanceModeSupported(whiteBalance) { device.whiteBalanceMode = whiteBalance }
    }
}
#endif
