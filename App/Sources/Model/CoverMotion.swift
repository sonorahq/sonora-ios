import Accessibility
import ImageIO
import UIKit

/// Covers that move, which only Subsonic accounts' do.
///
/// A Subsonic server that has an animated cover keeps its frames in the original file behind the
/// sized copy that lists, pages and the player's still ask for; that copy is a still. So a cover
/// that may move asks for the original behind an address the core's Subsonic client handed out and
/// plays its frames over the still. Nothing else changes for it: the rows, the cards, the bar and
/// every other account keep the still, and so does a cover while the system asks pictures to keep
/// still.
enum CoverMotion {
    /// The longest side an original may have to be played, in pixels: the size a still is kept at,
    /// which fills the widest phone. A larger original costs more per frame than a cover can show.
    private static let widest = 1400

    /// Whether `provider` is a Subsonic account's. The core names an account's service first, then
    /// an id of its own after a dash.
    static func isSubsonic(_ provider: String?) -> Bool {
        guard let provider else { return false }
        return String(provider.prefix { $0 != "-" }) == "subsonic"
    }

    /// The unmodified art behind a Subsonic cover address, where the animation of a cover that has
    /// one lives. Only the exact address shape the core's Subsonic client hands out is rewritten;
    /// another service's address and one reshaped are refused, as on the desktop.
    static func original(_ address: String?) -> String? {
        guard let address,
            let size = address.range(of: "&size=", options: .backwards),
            let id = address[..<size.lowerBound].range(of: "&id=", options: .backwards),
            let art = address[..<id.lowerBound].range(of: "/rest/getCoverArt?")
        else { return nil }
        let origin = address[..<art.lowerBound]
        let authority: Substring
        if origin.hasPrefix("https://") {
            authority = origin.dropFirst(8)
        } else if origin.hasPrefix("http://") {
            authority = origin.dropFirst(7)
        } else {
            return nil
        }
        let (number, cover) = (address[size.upperBound...], address[id.upperBound..<size.lowerBound])
        guard !number.isEmpty, !cover.isEmpty, !cover.contains("&"), !authority.isEmpty,
            !authority.contains("?"), !authority.contains("#")
        else { return nil }
        return String(address[..<size.lowerBound])
    }

    /// Whether the bytes at `data` hold a cover that moves: more than one frame, none larger than a
    /// phone can use. Only the header is read.
    static func moves(_ data: Data) -> Bool {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options), CGImageSourceGetType(source) != nil,
            CGImageSourceGetCount(source) > 1,
            let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
            let width = facts[kCGImagePropertyPixelWidth] as? Int,
            let height = facts[kCGImagePropertyPixelHeight] as? Int
        else { return false }
        return min(width, height) > 0 && max(width, height) <= widest
    }

    /// `image` cut to the middle of the shape with `ratio` width over height, which is the shape
    /// the lock screen's animated artwork asks for. A picture already of that shape comes back as
    /// it is.
    static func fitted(_ image: UIImage, ratio: CGFloat) -> UIImage {
        guard let cg = image.cgImage, ratio > 0 else { return image }
        let (width, height) = (CGFloat(cg.width), CGFloat(cg.height))
        guard width > 0, height > 0 else { return image }
        let has = width / height
        guard abs(has - ratio) > 0.001 else { return image }
        var cut = CGRect(x: 0, y: 0, width: width, height: height)
        if has > ratio {
            cut.size.width = max(1, (height * ratio).rounded(.down))
            cut.origin.x = ((width - cut.size.width) / 2).rounded(.down)
        } else {
            cut.size.height = max(1, (width / ratio).rounded(.down))
            cut.origin.y = ((height - cut.size.height) / 2).rounded(.down)
        }
        guard let piece = cg.cropping(to: cut) else { return image }
        return UIImage(cgImage: piece, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Whether the system lets a cover move now: the app is in front, the listener has not asked
    /// for less motion, animated images may play by themselves and the phone is not saving power.
    @MainActor
    static var allowed: Bool {
        UIApplication.shared.applicationState == .active && !UIAccessibility.isReduceMotionEnabled
            && AccessibilitySettings.animatedImagesEnabled && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// The notices that may change whether a cover may move. A cover that changed its mind late
    /// would play on for a song the listener never sees end.
    static let notices: [Notification.Name] = [
        UIAccessibility.reduceMotionStatusDidChangeNotification,
        AccessibilitySettings.animatedImagesEnabledDidChangeNotification,
        Notification.Name.NSProcessInfoPowerStateDidChange,
        UIApplication.didBecomeActiveNotification,
        UIApplication.didEnterBackgroundNotification,
    ]
}

/// Plays the frames of one cover over the still that is already on a picture view.
///
/// The frames come from `CGAnimateImageDataWithBlock`, a frame at a time and timed by the file
/// itself, on the main queue. The film stops the moment the view says the cover is out of sight or
/// the system asks pictures to keep still, and picks up at the last frame when it comes back. It
/// draws nothing when the bytes hold a single frame, so a cover without an animation keeps its still.
@MainActor
final class CoverFilm {
    /// Where the frames are drawn. The film writes to it only while it moves.
    weak var picture: UIImageView?
    /// Told when the first frame has gone up over the still and when the film stops, so that the
    /// view that holds the picture can put its still back or lay it down again.
    var onChange: ((Bool) -> Void)?

    /// Whether frames are on the picture now.
    private(set) var moving = false

    /// The address of the cover asked for last, and whether it is in sight.
    private var wanted: String?
    private var visible = false
    /// What the bytes of `wanted` hold: the film when they move, or nil when they are a still. It
    /// is absent until they arrived, and kept so that a cover coming back into sight is not asked
    /// for again.
    private var read: (address: String, film: Data?)?
    /// The bytes on their way for `wanted`.
    private var fetching: Task<Void, Never>?
    /// Counts the asks for bytes. The answer to an older ask is dropped even when it arrives late,
    /// since the core cannot stop a picture it has begun.
    private var ask = 0
    /// Goes up whenever a run of frames begins or is given up, so that the block of an older run
    /// does nothing.
    private var run = 0
    /// Whether the block of a run is still being called.
    private var running = false
    /// The frame shown last, from which a run picks up when the cover comes back into sight.
    private var reached = 0
    private var watches: [NSObjectProtocol] = []

    init() {
        watches = CoverMotion.notices.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    deinit {
        for notice in watches { NotificationCenter.default.removeObserver(notice) }
    }

    /// Asks for the cover at `address` to play while `visible`, or to keep still. `address` is the
    /// original file behind a Subsonic cover; nil lets the picture stand still.
    func play(_ address: String?, visible: Bool) {
        if address != wanted {
            wanted = address
            stop()
            // The bytes on their way for the last cover still arrive for whoever else waits for
            // them, but their answer is not wanted here any more.
            ask += 1
            fetching = nil
            read = nil
            reached = 0
        }
        self.visible = visible
        refresh()
    }

    /// Starts or stops the frames, to match what is asked and what the system allows.
    private func refresh() {
        guard visible, CoverMotion.allowed, let wanted else {
            stop()
            return
        }
        guard let read, read.address == wanted else {
            stop()
            fetch(wanted)
            return
        }
        if let film = read.film {
            begin(film)
        } else {
            stop()
        }
    }

    /// Reads the bytes of `address` and keeps what they hold. A cover asked for again while its
    /// bytes are on their way is not asked for twice. Bytes that did not come are not kept, so the
    /// next time the cover is asked for they are asked for again.
    private func fetch(_ address: String) {
        guard fetching == nil, read?.address != address else { return }
        ask += 1
        let token = ask
        fetching = Task { [weak self] in
            let bytes = await ImageStore.shared.bytes(for: address)
            guard let self, self.ask == token else { return }
            self.fetching = nil
            guard self.wanted == address, let bytes else { return }
            self.read = (address, CoverMotion.moves(bytes) ? bytes : nil)
            self.refresh()
        }
    }

    /// Begins a run of frames from the last one shown, or lets the run that is playing go on.
    private func begin(_ film: Data) {
        guard !running, picture != nil else { return }
        run += 1
        let run = run
        running = true
        let options: [CFString: Any] = [
            kCGImageAnimationStartIndex: reached,
            kCGImageAnimationLoopCount: UInt32.max,
        ]
        let status = CGAnimateImageDataWithBlock(film as CFData, options as CFDictionary) { [weak self] index, frame, stop in
            MainActor.assumeIsolated {
                guard let self, self.run == run, self.running else {
                    stop.pointee = true
                    return
                }
                guard self.visible, CoverMotion.allowed, let picture = self.picture else {
                    // The cover may not move any more, though nothing has said so yet. The run is
                    // let go here rather than left as one that is always being called.
                    stop.pointee = true
                    self.stop()
                    return
                }
                self.reached = index
                picture.image = UIImage(cgImage: frame)
                guard !self.moving else { return }
                self.moving = true
                self.onChange?(true)
            }
        }
        guard status == 0 else {
            stop()
            return
        }
    }

    /// Lets the frames go. The block of the run, should it be called again, then stops the animation.
    private func stop() {
        guard running || moving else { return }
        run += 1
        running = false
        if moving {
            moving = false
            onChange?(false)
        }
    }
}
