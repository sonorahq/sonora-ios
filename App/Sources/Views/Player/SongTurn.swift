import SwiftUI
import UIKit

/// Turns from the playing song to its neighbours like pages, under a finger or by itself. The covers of
/// the open player and the song in the bar each have one, and draw what it says lies in their three
/// places.
@MainActor
final class SongTurn {
    /// What the three places hold while a finger or a spring moves them, so a song that starts
    /// halfway does not change them under the finger. After a turn it stays until the player
    /// reports the new song.
    struct Hand {
        var before: Track?
        var middle: Track?
        var after: Track?
        /// The way they are turning with no finger on them, 1 for the next song, or 0.
        fileprivate var turning: CGFloat = 0
        /// Whether they move by themselves, which they also do on their way back to the middle.
        fileprivate var loose = false
        /// Whether the turn is over and the player has yet to report the song it led to.
        fileprivate var waiting = false
    }

    private(set) var hand: Hand?
    /// How far it is from one place to the next.
    private(set) var width: CGFloat = 1

    private let motion: StageMotion
    private let player: Player
    /// The number that says how far the places are pulled.
    private let number: StageNumbers.Name
    /// Measures `width`. It is asked while nothing turns.
    private let measure: () -> CGFloat
    /// Whether the places can be seen turning.
    private let seen: () -> Bool
    /// Told to draw the places, where another song may fade in.
    private let draw: (_ fading: Bool) -> Void

    /// Where the places were when the finger took them, which may be halfway through a spring.
    private var grabbed: CGFloat = 0
    /// The song the player had when this was told last, and the one in the middle.
    private var known: Track?
    private var shown: Track?

    init(
        _ number: StageNumbers.Name, motion: StageMotion, player: Player, width: @escaping () -> CGFloat,
        seen: @escaping () -> Bool, draw: @escaping (_ fading: Bool) -> Void
    ) {
        (self.number, self.motion, self.player, measure, self.seen, self.draw) = (number, motion, player, width, seen, draw)
    }

    /// The song in the middle.
    var middle: Track? { hand == nil ? player.track : hand?.middle }

    /// Shows the playing song, unless a finger has the places. Another song turns them the way a swipe
    /// does, where a swipe could have.
    func refresh() {
        let (last, track) = (known, player.track)
        known = track
        if let last, let track, !Track.same(last, track), !turns(to: track), let forward = way(from: last, to: track),
            turn(to: track, forward: forward)
        {
            return
        }
        if hand?.waiting == true { hand = nil }
        show(fading: true)
    }

    /// Goes back to the playing song when the core has answered and the turn led to another one.
    func settle() {
        guard hand?.waiting == true, !player.waits else { return }
        hand = nil
        show(fading: true)
    }

    private func show(fading: Bool = false) {
        shown = middle
        draw(fading)
    }

    private func gauge() { if hand == nil { width = max(1, measure()) } }

    /// Whether the places are on their way to `track` already, or a finger has them.
    private func turns(to track: Track) -> Bool {
        guard let hand else { return false }
        guard hand.loose else { return true }
        if hand.waiting { return Track.same(hand.middle, track) }
        let goal = hand.turning > 0 ? hand.after : hand.turning < 0 ? hand.before : hand.middle
        return goal == nil || Track.same(goal, track)
    }

    /// Where `track` lies from the song before it, or nil for one from somewhere else. The queue may
    /// have gone on to it already.
    private func way(from last: Track, to track: Track) -> Bool? {
        if let stepped = player.stepped { return stepped }
        let (past, upcoming) = (player.queue.past.map(\.track), player.queue.upcoming.map(\.track))
        if Track.same(upcoming.first, track) || Track.same(past.last, last) { return true }
        if Track.same(past.last, track) || Track.same(upcoming.first, last) { return false }
        func holds(_ list: [Track], _ one: Track) -> Bool { list.contains { Track.same($0, one) } }
        if holds(upcoming, track) || holds(past, last) { return true }
        return holds(past, track) || holds(upcoming, last) ? false : nil
    }

    /// Turns to `track` from wherever the places are drawn. False where nobody would see it.
    private func turn(to track: Track, forward: Bool) -> Bool {
        guard seen(), !UIAccessibility.isReduceMotionEnabled else { return false }
        gauge()
        let (here, speed) = (motion.now(number), motion.speed(number))
        var place = here
        var next = Hand(middle: shown)
        if let hand, !hand.waiting { next = hand }
        if Track.same(next.middle, track) {
            next.turning = 0
        } else {
            next.turning = forward ? 1 : -1
            if forward, !Track.same(next.after, track) {
                // One that is on screen already becomes the middle one, and the new one follows it.
                if here < -1, next.after != nil {
                    next = Hand(before: next.middle, middle: next.after, turning: 1)
                    place += width
                }
                next.after = track
            } else if !forward, !Track.same(next.before, track) {
                if here > 1, next.before != nil {
                    next = Hand(middle: next.before, after: next.middle, turning: -1)
                    place -= width
                }
                next.before = track
            }
        }
        next.loose = true
        hand = next
        show()
        if place != here { motion.set(number, to: place) }
        motion.spring([(number, -next.turning * width)], .direct, speed: speed) { [weak self] in self?.turned(to: track) }
        return true
    }

    /// Takes the places from where they are drawn. A turn that is still finishing counts as done.
    func take() {
        gauge()
        let (past, next) = (player.queue.past.last?.track, player.queue.upcoming.first?.track)
        let here = motion.now(number)
        if let old = hand, old.turning != 0 {
            let forward = old.turning > 0
            grabbed = here + old.turning * width
            hand = Hand(
                before: forward ? old.middle : past, middle: forward ? old.after : old.before,
                after: forward ? next : old.middle)
        } else {
            grabbed = here
            hand = Hand(before: past, middle: hand?.middle ?? player.track, after: next)
        }
        show()
        motion.set(number, to: grabbed)
    }

    /// Whether there is a song that way. The player may know of one the queue does not show yet.
    private func leads(forward: Bool) -> Bool {
        forward ? hand?.after != nil || player.playback.hasNext : hand?.before != nil
    }

    func pull(_ way: CGFloat) {
        let distance = grabbed + way
        motion.set(number, to: leads(forward: distance < 0) ? distance : distance * 0.22)
    }

    /// Lets go of the places. The song changes at once and they finish their turn.
    func letGo(_ way: CGFloat, speed: CGFloat) {
        let distance = grabbed + way
        // A quick finger turns the way it went, though the places may still be behind on the turn before.
        let quick = abs(speed) > 380
        let far = quick ? way * speed > 0 : abs(distance) > width * 0.28
        let forward = quick ? speed < 0 : distance < 0
        guard far, leads(forward: forward) else {
            motion.spring([(number, 0)], StageCurve.direct.calm, speed: speed) { [weak self] in
                self?.hand = nil
                self?.show()
            }
            hand?.loose = true
            return
        }
        Haptic.tap()
        let goal = forward ? hand?.after : hand?.before
        hand?.turning = forward ? 1 : -1
        hand?.loose = true
        motion.spring([(number, forward ? -width : width)], StageCurve.direct.calm, speed: speed) { [weak self] in
            self?.turned(to: goal)
        }
        if forward { player.next() } else { player.stepBack() }
    }

    private func turned(to goal: Track?) {
        let there = goal == nil || Track.same(player.track, goal)
        hand = there ? nil : Hand(before: nil, middle: goal, after: nil, loose: true, waiting: true)
        show()
        motion.set(number, to: goal == nil ? width : 0)
        settle()
        // One nobody had seen before the turn comes in after the old one has gone.
        if goal == nil { motion.spring([(number, 0)], StageCurve.direct.calm) }
    }
}
