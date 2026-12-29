import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Images rendered during training. Renders are in camera sensor orientation (landscape);
/// the app is portrait-only, so they are turned 90° clockwise to stand upright.
enum TrainingImages {
    static func uprightImage(rgba: Data, width: Int, height: Int) -> CGImage? {
        var rotated = Data(count: rgba.count)
        rgba.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            rotated.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                let s = src.bindMemory(to: UInt32.self)
                let d = dst.bindMemory(to: UInt32.self)
                let newWidth = height
                for y in 0..<height {
                    for x in 0..<width {
                        d[x * newWidth + (height - 1 - y)] = s[y * width + x]
                    }
                }
            }
        }
        return makeImage(rgba: rotated, width: height, height: width)
    }

    static func makeImage(rgba: Data, width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: rgba as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    static func centerSquare(_ image: CGImage) -> CGImage? {
        let side = min(image.width, image.height)
        return image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side))
    }

    static func jpeg(_ image: CGImage, quality: Double = 0.85) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
