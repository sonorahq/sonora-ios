import AVFoundation
import CryptoKit
import ImageIO
import UIKit

/// Turns the animated original behind a Subsonic cover into the short movie the lock screen plays,
/// and keeps it. The system asks for a movie only where it shows the artwork, and takes a local
/// file it can play itself, so the frames the app plays in the player are written once into a small
/// H.264 file and read from there by every lock screen after.
actor CoverVideo {
    static let shared = CoverVideo()

    /// The shapes the system asks animated artwork in: a square for the 1×1 key, and three units
    /// wide for every four high for the 3×4 key. Each key takes only artwork of its own shape.
    enum Shape: String, Sendable {
        case square = ""
        case tall = "-34"

        /// How wide and how high the movie is written, in pixels, and the shape the frames are cut
        /// to. The height is even, as H.264 asks.
        var width: Int { 720 }
        var height: Int { self == .square ? 720 : 960 }
        var ratio: CGFloat { CGFloat(width) / CGFloat(height) }
        /// What the movie's name ends in, so each shape keeps a file of its own.
        var suffix: String { rawValue }
    }

    /// How long the movie may be: the system plays a loop of thirty seconds at most.
    private static let longest: TimeInterval = 29
    /// The most frames a movie may hold.
    private static let most = 900
    /// The time base of the movie's frames, which holds every delay to a six-hundredth of a second.
    private static let scale: Int32 = 600
    /// What a frame with no delay of its own lasts, the shortest a frame may last, and the longest.
    private static let usual: TimeInterval = 1 / 15
    private static let least: TimeInterval = 1 / 60
    private static let mostOne: TimeInterval = 5

    /// What each original came to: the movie's file, or nil when it does not move or could not be
    /// written. Kept so a cover is read once, and a still is not read again.
    private var made: [String: URL?] = [:]
    /// What is being written now, so two asks for one cover share the work.
    private var writing: [String: Task<URL?, Never>] = [:]

    /// The movie of `shape` for the original at `address`, or nil when it cannot be shown on the
    /// lock screen: not a picture, a still, or a file that could not be written.
    func file(for address: String?, shape: Shape) async -> URL? {
        guard let address else { return nil }
        let name = Self.name(for: address) + shape.suffix
        if let known = made[name] { return known }
        if let running = writing[name] { return await running.value }
        let task = Task { () -> URL? in
            guard let folder = Self.folder() else { return nil }
            let file = folder.appendingPathComponent(name + ".mov")
            if FileManager.default.fileExists(atPath: file.path) { return file }
            guard let data = await ImageStore.shared.bytes(for: address), CoverMotion.moves(data) else { return nil }
            let written = await Task.detached { await Self.write(data, to: file, shape: shape) }.value
            return written ? file : nil
        }
        writing[name] = task
        let file = await task.value
        writing[name] = nil
        made[name] = file
        return file
    }

    /// The name a movie is kept under: the cover's address without whatever signs the listener in,
    /// so that a new token, or another song of the same cover, finds the same file.
    private static func name(for address: String) -> String {
        SHA256.hash(data: Data(coverKey(address: address).utf8)).prefix(16).map { String(format: "%02x", $0) }
            .joined()
    }

    /// The folder the movies are kept in, made when it is first needed.
    private static func folder() -> URL? {
        let manager = FileManager.default
        guard let caches = manager.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = caches.appendingPathComponent("CoverFilms", isDirectory: true)
        if !manager.fileExists(atPath: folder.path) {
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder
    }

    /// Writes the frames of the picture in `data` into an H.264 movie of `shape` at `file`. False
    /// when the file could not be written.
    private static func write(_ data: Data, to file: URL, shape: Shape) async -> Bool {
        guard let frames = opened(data), CGImageSourceGetCount(frames) > 1 else { return false }
        let total = CGImageSourceGetCount(frames)
        var plan: [(index: Int, delay: TimeInterval)] = []
        var length: TimeInterval = 0
        for index in 0..<total {
            let delay = Self.delay(of: frames, at: index)
            if length + delay > longest, !plan.isEmpty { break }
            plan.append((index, delay))
            length += delay
            if plan.count >= most { break }
        }
        guard let (width, height) = size(of: frames), width > 0, height > 0 else { return false }
        let (outWidth, outHeight) = (shape.width, shape.height)

        let manager = FileManager.default
        try? manager.removeItem(at: file)
        guard let writer = try? AVAssetWriter(outputURL: file, fileType: .mov) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outWidth,
            AVVideoHeightKey: outHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_500_000,
                AVVideoMaxKeyFrameIntervalKey: 30,
            ] as [String: Any],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outWidth,
                kCVPixelBufferHeightKey as String: outHeight,
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            ])
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else {
            NSLog("Sonora: the cover movie could not begin: %@", String(describing: writer.error))
            try? manager.removeItem(at: file)
            return false
        }
        writer.startSession(atSourceTime: .zero)

        func gaveUp() -> Bool {
            writer.cancelWriting()
            try? manager.removeItem(at: file)
            return false
        }

        var ticks: Int64 = 0
        for frame in plan {
            guard let image = CGImageSourceCreateImageAtIndex(frames, frame.index, nil),
                let buffer = pixelBuffer(adaptor.pixelBufferPool, width: outWidth, height: outHeight)
            else { return gaveUp() }
            draw(image, into: buffer, width: outWidth, height: outHeight)
            var waited = 0
            while !input.isReadyForMoreMediaData, writer.status == .writing, waited < 400 {
                Thread.sleep(forTimeInterval: 0.005)
                waited += 1
            }
            guard writer.status == .writing else { return gaveUp() }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: ticks, timescale: scale)) else {
                NSLog("Sonora: a cover movie frame was refused: %@", String(describing: writer.error))
                return gaveUp()
            }
            // Every frame lasts a whole number of ticks, and at least one, so no two share a moment.
            ticks += max(1, Int64((frame.delay * Double(scale)).rounded()))
        }
        writer.endSession(atSourceTime: CMTime(value: ticks, timescale: scale))
        input.markAsFinished()
        let finished: Bool = await withCheckedContinuation { continuation in
            writer.finishWriting { continuation.resume(returning: writer.status == .completed) }
        }
        if !finished {
            NSLog("Sonora: a cover movie was not finished: %@", String(describing: writer.error))
            try? manager.removeItem(at: file)
        }
        return finished
    }

    /// The picture in `data`, opened for reading without keeping its frames.
    private static func opened(_ data: Data) -> CGImageSource? {
        CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    /// The size of the first frame of `source`, in pixels.
    private static func size(of source: CGImageSource) -> (width: Int, height: Int)? {
        guard let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0
        else { return nil }
        return (width, height)
    }

    /// How long the frame at `index` stays, from the file's own timing. A frame with no delay of
    /// its own lasts a fifteenth of a second, and none is shown faster than sixty a second.
    private static func delay(of source: CGImageSource, at index: Int) -> TimeInterval {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let timings: [(dictionary: CFString, unclamped: CFString, clamped: CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
        ]
        for timing in timings {
            guard let list = properties?[timing.dictionary] as? [CFString: Any] else { continue }
            guard let seconds = (list[timing.unclamped] as? NSNumber)?.doubleValue
                ?? (list[timing.clamped] as? NSNumber)?.doubleValue
            else { continue }
            guard seconds.isFinite, seconds > 0 else { return usual }
            return min(mostOne, max(least, seconds))
        }
        return usual
    }

    /// A buffer of the movie's own shape, from the writer's pool where it has one.
    private static func pixelBuffer(_ pool: CVPixelBufferPool?, width: Int, height: Int) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        if let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let made { return made }
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: NSDictionary(),
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &made)
            == kCVReturnSuccess
        else { return nil }
        return made
    }

    /// Draws `image` into `buffer`, cut to its middle of the movie's shape and fitted to its width
    /// and height.
    private static func draw(_ image: CGImage, into buffer: CVPixelBuffer, width outWidth: Int, height outHeight: Int) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer), let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: base, width: outWidth, height: outHeight, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        let (width, height) = (CGFloat(image.width), CGFloat(image.height))
        let target = CGFloat(outWidth) / CGFloat(outHeight)
        let has = width / height
        let cutWidth: CGFloat
        let cutHeight: CGFloat
        if has > target {
            cutWidth = height * target
            cutHeight = height
        } else {
            cutWidth = width
            cutHeight = width / target
        }
        let zoom = CGFloat(outWidth) / cutWidth
        context.interpolationQuality = .high
        context.clear(CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
        context.draw(
            image,
            in: CGRect(
                x: -(width - cutWidth) / 2 * zoom, y: -(height - cutHeight) / 2 * zoom, width: width * zoom,
                height: height * zoom))
    }
}
