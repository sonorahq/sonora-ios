import SwiftUI
import UIKit

/// Covers by address, kept in memory for as long as the system lets them stay. The files
/// themselves are cached on disk, under an address that never signs the listener in.
actor ImageStore {
    static let shared = ImageStore()

    /// Safe to read from anywhere, so a view that comes back on screen has its cover at once.
    nonisolated(unsafe) private let cache = NSCache<NSString, UIImage>()
    /// The covers some view still holds, also those the cache dropped, so that a card opens with the
    /// picture its row shows.
    nonisolated(unsafe) private let held = NSMapTable<NSString, UIImage>.strongToWeakObjects()
    private let lock = NSLock()
    private var loading: [String: Load] = [:]
    /// Every page keeps the light it shows, so this only spares the next visit the work. Safe to read
    /// from anywhere, like the covers.
    nonisolated(unsafe) private let lights = NSCache<NSString, Light>()
    /// Only the player asks for these, so the songs around the playing one are enough.
    private let tones = NSCache<NSString, CoverTones>()
    /// The covers on disk.
    private let disk = URLCache(memoryCapacity: 8 << 20, diskCapacity: 256 << 20)
    /// Brings what is not on disk.
    private let line = PictureLine()
    /// Names the file of a cover that came with a download.
    nonisolated(unsafe) private var kept: (@Sendable (String) -> String?)?

    /// A download on its way and how many views wait for it.
    private struct Load {
        let id = UUID()
        let task: Task<UIImage?, Never>
        var waiting = 0
    }

    /// What a cover does to the page around it.
    final class Light: Sendable {
        let palette: Palette
        /// The cover blurred to nothing but light, for the top of a page.
        let glow: UIImage?

        init(palette: Palette, glow: UIImage?) {
            self.palette = palette
            self.glow = glow
        }
    }

    init() {
        cache.totalCostLimit = 128 * 1024 * 1024
        tones.countLimit = 8
        lights.countLimit = 64
        // The first versions kept such covers under their whole address.
        if !UserDefaults.standard.bool(forKey: "covers-unsigned") {
            disk.removeAllCachedResponses()
            UserDefaults.standard.set(true, forKey: "covers-unsigned")
        }
    }

    /// Has the covers come through `core`, which refuses the addresses no cover should lead to. Called once,
    /// before any view asks.
    nonisolated func open(_ core: Sonora) {
        kept = { core.offlineCover(address: $0) }
        line.fetch = { try await core.picture(address: $0) }
    }

    /// Sent when covers that did not load are worth another try.
    static let hopeful = Notification.Name("sonora.covers")

    /// The picture at `address` if it is in memory already.
    nonisolated func ready(_ address: String?) -> UIImage? {
        guard let key = address as NSString? else { return nil }
        return cache.object(forKey: key) ?? lock.withLock { held.object(forKey: key) }
    }

    /// The light of the cover at `address` if it was read already.
    nonisolated func lit(_ address: String?) -> Light? {
        address.flatMap { lights.object(forKey: $0 as NSString) }
    }

    /// The picture at `address`, or nil when it is no web address or does not load. Two views
    /// asking for the same cover share one download. It gives up its place once every one of them is
    /// cancelled, so rows that flew past do not hold up the covers of those on screen.
    func image(for address: String?) async -> UIImage? {
        guard let address, let url = URL(string: address), url.scheme?.hasPrefix("http") == true else { return nil }
        if let cached = ready(address) { return cached }
        guard !Task.isCancelled else { return nil }
        var load = loading[address] ?? Load(task: download(url))
        load.waiting += 1
        loading[address] = load
        let (id, task) = (load.id, load.task)
        let image = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { await self.leave(address, load: id) }
        }
        if loading[address]?.id == id { loading[address] = nil }
        if let image {
            cache.setObject(image, forKey: address as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
            lock.withLock { held.setObject(image, forKey: address as NSString) }
        }
        return image
    }

    /// Counts one waiting view out of a download and stops it when that was the last one.
    private func leave(_ address: String, load id: UUID) {
        guard var load = loading[address], load.id == id else { return }
        load.waiting -= 1
        loading[address] = load.waiting > 0 ? load : nil
        if load.waiting == 0 { load.task.cancel() }
    }

    /// Reads a cover from a download, from the disk or from the web, in that order. What came from the web is
    /// written down even when nobody waits for it any longer, so a row that comes back does not ask again.
    private func download(_ url: URL) -> Task<UIImage?, Never> {
        let (line, disk, kept) = (line, disk, kept)
        return Task {
            let address = url.absoluteString
            if let file = kept?(address), let data = try? Data(contentsOf: URL(fileURLWithPath: file)),
                let image = await PictureData.image(data)
            {
                return image
            }
            guard let key = URL(string: coverKey(address: address)) else { return nil }
            let request = URLRequest(url: key)
            if let held = disk.cachedResponse(for: request), let image = await PictureData.image(held.data) { return image }
            guard let data = await line.data(at: url), PictureData.reads(data) else { return nil }
            let headers = ["Cache-Control": "max-age=31536000"]
            if let answer = HTTPURLResponse(url: key, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) {
                disk.storeCachedResponse(CachedURLResponse(response: answer, data: data), for: request)
            }
            return Task.isCancelled ? nil : await PictureData.image(data)
        }
    }

    /// The bytes at `address` itself, from the disk or from the web, in that order. A cover that may
    /// move asks for its original this way: its frames are all in that file, which is not a picture to
    /// draw as it is. What came from the web is written down even when nobody waits for it any longer,
    /// so a song that comes back does not ask again. Nil when the address is no web address, the bytes
    /// do not come, or they are not a picture small enough to read.
    func bytes(for address: String?) async -> Data? {
        guard let address, let url = URL(string: address), url.scheme?.hasPrefix("http") == true,
            let key = URL(string: coverKey(address: address))
        else { return nil }
        let request = URLRequest(url: key)
        if let held = disk.cachedResponse(for: request), PictureData.reads(held.data) { return held.data }
        guard let data = await line.data(at: url), PictureData.reads(data) else { return nil }
        let headers = ["Cache-Control": "max-age=31536000"]
        if let answer = HTTPURLResponse(url: key, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) {
            disk.storeCachedResponse(CachedURLResponse(response: answer, data: data), for: request)
        }
        return Task.isCancelled ? nil : data
    }

    /// The colours and the light of the cover at `address`, read once and kept.
    func light(of address: String?) async -> Light? {
        guard let address else { return nil }
        if let known = lights.object(forKey: address as NSString) { return known }
        guard let image = await image(for: address) else { return nil }
        let light = await Task.detached { Light(palette: .of(image), glow: image.softened()) }.value
        lights.setObject(light, forKey: address as NSString)
        return light
    }

    /// The cover at `address` made ready for the player's backdrop.
    func tones(of address: String?) async -> CoverTones? {
        guard let address else { return nil }
        if let known = tones.object(forKey: address as NSString) { return known }
        guard let image = await image(for: address) else { return nil }
        guard let made = await Task.detached(operation: { CoverTones(image) }).value else { return nil }
        tones.setObject(made, forKey: address as NSString)
        return made
    }
}
