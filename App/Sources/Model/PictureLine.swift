import Foundation

/// Brings pictures from the web through the core, a few at a time from each server.
///
/// The core cannot stop a picture it has begun. One that nobody waits for any longer soon gives its place up
/// and arrives behind the others, where whoever asks for it again finds it.
actor PictureLine {
    /// Asks the core for the picture at an address. Set once, before any view asks.
    nonisolated(unsafe) var fetch: (@Sendable (String) async throws -> Data)?

    /// How many pictures one server is asked for at a time.
    private static let abreast = 6
    /// How many that nobody waits for may still be arriving before nothing new begins. Each may hold as much
    /// memory as the core lets a picture take.
    private static let astray = 16

    /// How long a picture that nobody waits for keeps its place. Most arrive within it, so a server is not asked
    /// for more at a time while a list flies past, and one that hangs does not hold up what is on screen.
    private static let grace = Duration.milliseconds(500)

    /// What waits for a place at its server, in the order it was asked for.
    private struct Turn {
        let id: UUID
        let host: String
        let called: CheckedContinuation<Bool, Never>
    }

    private var queue: [Turn] = []
    /// The places taken, each with its server.
    private var seated: [UUID: String] = [:]
    /// The pictures on their way that nobody waits for.
    private var left: Set<UUID> = []
    private var arriving: [String: Task<Data?, Never>] = [:]

    /// The bytes at `url`, or nil when they do not come. A caller that is cancelled while it waits for its turn
    /// gets nil and nothing is asked for. Later on it still gets the bytes.
    func data(at url: URL) async -> Data? {
        let address = url.absoluteString
        if let running = arriving[address] { return await running.value }
        let id = UUID()
        guard await sit(id, at: url.host() ?? "") else { return nil }
        guard !Task.isCancelled, let fetch else {
            rise(id)
            return nil
        }
        let task = Task { try? await fetch(address) }
        arriving[address] = task
        let data = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task {
                try? await Task.sleep(for: Self.grace)
                await self.leave(id)
            }
        }
        arriving[address] = nil
        rise(id)
        return data
    }

    /// Takes a place at `host`, once one is free. Answers false when the caller was cancelled before that.
    private func sit(_ id: UUID, at host: String) async -> Bool {
        if hasRoom(host) {
            seated[id] = host
            return true
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { called in
                if Task.isCancelled {
                    called.resume(returning: false)
                } else {
                    queue.append(Turn(id: id, host: host, called: called))
                }
            }
        } onCancel: {
            Task { await self.skip(id) }
        }
    }

    private func hasRoom(_ host: String) -> Bool {
        left.count < Self.astray && seated.values.count { $0 == host } < Self.abreast
    }

    private func skip(_ id: UUID) {
        guard let place = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: place).called.resume(returning: false)
    }

    /// Gives up the place of a picture nobody waits for, which goes on arriving.
    private func leave(_ id: UUID) {
        guard seated.removeValue(forKey: id) != nil else { return }
        left.insert(id)
        call()
    }

    private func rise(_ id: UUID) {
        seated[id] = nil
        left.remove(id)
        call()
    }

    /// Gives the free places to those who have waited longest for them.
    private func call() {
        queue.removeAll { turn in
            guard hasRoom(turn.host) else { return false }
            seated[turn.id] = turn.host
            turn.called.resume(returning: true)
            return true
        }
    }
}
