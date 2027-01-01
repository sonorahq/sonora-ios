import ImageIO
import UIKit

/// Turns the bytes of a picture into one to draw. Anyone may have made them, so what the header claims is
/// read before anything is decoded.
enum PictureData {
    /// The longest side a cover is kept at, in pixels, which fills the widest phone. A music server
    /// may send the scan it was given, many times that size.
    private static let longest = 1400
    /// The most pixels a picture may have. A few kilobytes can claim any number, and all of them would be decoded.
    private static let most: Double = 50_000_000

    /// Whether `data` is a picture small enough to decode.
    static func reads(_ data: Data) -> Bool { opened(data) != nil }

    /// The picture in `data`, decoded, and drawn smaller first when it is larger than any screen. Nil for anything
    /// that is no picture or claims too many pixels.
    static func image(_ data: Data) async -> UIImage? {
        guard let (source, side) = opened(data) else { return nil }
        guard side > longest else {
            guard let image = UIImage(data: data), max(image.size.width, image.size.height) <= CGFloat(longest) else { return nil }
            // Decoding here keeps the first draw of a scrolling list off the main thread.
            return await image.byPreparingForDisplay() ?? image
        }
        return await Shrinker.shared.shrink(source, to: longest)
    }

    /// `data` ready to be read, with the longest side of its picture in pixels.
    private static func opened(_ data: Data) -> (CGImageSource, Int)? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let facts = CGImageSourceCopyPropertiesAtIndex(source, index, options) as? [CFString: Any],
            let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, Double(width) * Double(height) <= most
        else { return nil }
        return (source, max(width, height))
    }

    /// Makes the small versions one after another, since each may take hundreds of megabytes on the way.
    private actor Shrinker {
        static let shared = Shrinker()

        func shrink(_ source: CGImageSource, to side: Int) -> UIImage? {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ]
            let small = CGImageSourceCreateThumbnailAtIndex(
                source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary)
            return small.map { UIImage(cgImage: $0) }
        }
    }
}
