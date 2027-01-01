/// What the lists of the library, its folders and the recents had on them when they were last open, so
/// a page that is opened again has it from its first frame and reads on behind that. One entry a
/// page, and only for the session that read it.
@MainActor
final class LastShown {
    private var held: [String: (session: String, value: Any)] = [:]

    func value<Value>(of page: String, in session: String) -> Value? {
        held[page].flatMap { $0.session == session ? $0.value as? Value : nil }
    }

    func keep<Value>(_ value: Value, of page: String, in session: String) { held[page] = (session, value) }
}
