import SwiftUI

/// The way of the search field to the top of the screen and back. It is worked out anew for every frame,
/// since SwiftUI gives an animation of this size 60 to 80 frames a second on a screen that has 120.
/// Only small modifiers read `share`, so a frame costs none of the page around them.
@MainActor
@Observable
final class SearchRise {
    /// 0 is the field in its place in the page, 1 the open search.
    private(set) var share: CGFloat = 0
    /// Whether the search is open, or on its way there.
    private(set) var opened = false
    /// Whether the field is out of the page, which it stays until it is back in its place.
    private(set) var lifted = false
    /// How far the field goes to the top of the screen, and the page with it.
    private(set) var climb: CGFloat = 0
    /// Grows each time the field should take the keyboard.
    private(set) var calls = 0

    /// Where the field rests in the page's content, and how far that has scrolled.
    @ObservationIgnored var place: CGFloat = 0
    @ObservationIgnored var scrolled: CGFloat = 0

    @ObservationIgnored private var speed: CGFloat = 0
    @ObservationIgnored private var clock: FrameClock?
    @ObservationIgnored private var landed: (() -> Void)?

    /// How far the field stands below the top of the screen, and what is found with it.
    var below: CGFloat { climb * (1 - share) }
    /// How far the page stands above its place.
    var above: CGFloat { climb * share }

    /// Takes the field up, or back up when it was on its way down.
    func open() {
        guard !opened else {
            calls += 1
            return
        }
        opened = true
        if !lifted {
            // The field of a page that scrolled far comes in from right above the screen.
            climb = max(-2 * SearchField.height, place - scrolled)
            lifted = true
        }
        // A field nobody sees does not always take the keyboard, so it has to be drawn once. The keyboard's
        // own start would swallow the first frames of the way up, which begins after it.
        afterFrame { [weak self] in
            guard let self, opened else { return }
            calls += 1
            afterFrame { [weak self] in
                guard let self, opened else { return }
                run()
            }
        }
    }

    /// Brings the field back. `landed` is called once it is in the page again.
    func close(landed: @escaping () -> Void) {
        opened = false
        self.landed = landed
        run()
    }

    /// Hands the field back to the page at once.
    func land() {
        clock = nil
        (share, speed) = (0, 0)
        opened = false
        lifted = false
        landed?()
        landed = nil
    }

    private func run() {
        guard clock == nil else { return }
        clock = FrameClock { [weak self] passed in self?.step(passed) }
    }

    /// Goes on by one frame. A frame that took long makes it later and never makes it leap.
    private func step(_ passed: Double) {
        let time = min(passed, 1 / 30) * FrameMeter.pace
        let goal: CGFloat = opened ? 1 : 0
        if UIAccessibility.isReduceMotionEnabled {
            share = opened ? min(1, share + time / 0.2) : max(0, share - time / 0.2)
            speed = 0
        } else {
            // A spring without a bounce that is there after 0.42 s.
            let pull = 2 * CGFloat.pi / 0.42
            let off = share - goal
            let drive = speed + pull * off
            let left = exp(-pull * time)
            speed = (speed - pull * drive * time) * left
            share = goal + (off + drive * time) * left
        }
        // Within a tenth of a pixel of its rest, so that the last step does not show.
        guard abs(share - goal) < 0.0004, abs(speed) < 0.02 else { return }
        clock = nil
        (share, speed) = (goal, 0)
        if !opened { land() }
    }
}

/// The page with the genres, which is gone before the open search shows, or the words of both would lie
/// over each other.
struct SearchLeaves: ViewModifier {
    let rise: SearchRise

    func body(content: Content) -> some View {
        content
            .opacity(1 - segment(rise.share, 0, 0.55))
            .allowsHitTesting(!rise.opened)
            .accessibilityHidden(rise.lifted)
    }
}

/// What lies under the open field.
struct SearchComes: ViewModifier {
    let rise: SearchRise

    func body(content: Content) -> some View {
        content
            .opacity(segment(rise.share, 0.4, 0.95))
            .allowsHitTesting(rise.opened)
            .accessibilityHidden(!rise.opened)
    }
}

/// The field out of the page. On its way back it takes no focus, and a tap there opens the search again.
struct SearchClimbs: ViewModifier {
    let rise: SearchRise
    let open: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay {
                Capsule().fill(.clear).contentShape(Capsule())
                    .padding(.horizontal, Theme.gutter)
                    .onTapGesture(perform: open)
                    .allowsHitTesting(!rise.opened)
                    .accessibilityHidden(true)
            }
            .offset(y: rise.below)
            .headroom()
            // The one in the page stands in for it at rest, since it scrolls with the page to the pixel.
            .opacity(rise.lifted ? 1 : 0)
            .allowsHitTesting(rise.lifted)
            .accessibilityHidden(!rise.lifted)
    }
}

/// The field in the page, which leaves its place to the one that climbs.
struct SearchSeat: ViewModifier {
    let rise: SearchRise

    func body(content: Content) -> some View { content.opacity(rise.lifted ? 0 : 1) }
}
