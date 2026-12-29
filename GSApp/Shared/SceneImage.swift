import GSModel
import ImageIO
import SwiftUI
import UIKit

/// Loads scene pictures from disk, downsampled.
enum SceneImageLoader {
    /// Photos are stored in sensor orientation; the app is portrait-only, so they are shown turned right.
    static func photo(at url: URL, maxPixelSize: Int) -> UIImage? {
        guard let cg = thumbnail(url, maxPixelSize: maxPixelSize) else { return nil }
        return UIImage(cgImage: cg, scale: 1, orientation: .right)
    }

    /// Thumbnails and previews are written upright.
    static func upright(at url: URL, maxPixelSize: Int) -> UIImage? {
        thumbnail(url, maxPixelSize: maxPixelSize).map { UIImage(cgImage: $0) }
    }

    private static func thumbnail(_ url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The best picture for a scene card: the result, the training preview, or the first photo.
    static func cardImage(for id: UUID, store: SceneStore = .shared, maxPixelSize: Int = 400) -> UIImage? {
        if let image = upright(at: store.thumbnailURL(id), maxPixelSize: maxPixelSize) { return image }
        if let image = upright(at: store.previewURL(id), maxPixelSize: maxPixelSize) { return image }
        return photo(at: store.firstImageURL(id), maxPixelSize: maxPixelSize)
    }
}

/// A square picture that fills its frame.
struct SquareImage: View {
    let image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: 12))
    }
}
