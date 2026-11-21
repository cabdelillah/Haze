import XCTest
@testable import Haze

/// Tests for when holding the peek keys lifts the blur.
final class PeekStateTests: XCTestCase {
    private var state = PeekState()

    /// Feeds samples 1/30 s apart from `start`, returning the last change reported.
    @discardableResult
    private func hold(from start: TimeInterval, to end: TimeInterval, match: Bool = true,
                      otherKey: Bool = false) -> Bool? {
        var last: Bool?
        var t = start
        while t <= end + 1e-9 {
            if let c = state.update(modifiersMatch: match, otherKeyDown: otherKey, now: t) { last = c }
            t += 1.0 / 30
        }
        return last
    }

    func testShortTapDoesNotPeek() {
        XCTAssertNil(hold(from: 0, to: 0.2))
        XCTAssertFalse(state.isPeeking)
    }

    func testHoldingPastDelayPeeks() {
        XCTAssertEqual(hold(from: 0, to: 0.3), true)
        XCTAssertTrue(state.isPeeking)
    }

    func testReleasingEndsPeek() {
        hold(from: 0, to: 0.5)
        XCTAssertEqual(state.update(modifiersMatch: false, otherKeyDown: false, now: 0.6), false)
        XCTAssertFalse(state.isPeeking)
    }

    func testShortcutWithAnotherKeyNeverPeeks() {
        // ⌃⌥ held, then an arrow key pressed and held: a shortcut, not a peek.
        hold(from: 0, to: 0.1)
        XCTAssertNil(hold(from: 0.13, to: 0.6, otherKey: true))
        // Arrow released but modifiers still held: still not a peek until they're released.
        XCTAssertNil(hold(from: 0.63, to: 1.2))
        XCTAssertFalse(state.isPeeking)
    }

    func testPressingAnotherKeyDuringPeekEndsIt() {
        hold(from: 0, to: 0.5)
        XCTAssertEqual(state.update(modifiersMatch: true, otherKeyDown: true, now: 0.55), false)
    }

    func testCanPeekAgainAfterReleasing() {
        hold(from: 0, to: 0.1)
        hold(from: 0.13, to: 0.2, otherKey: true)
        state.update(modifiersMatch: false, otherKeyDown: false, now: 0.3)
        XCTAssertEqual(hold(from: 0.4, to: 0.8), true)
    }

    func testWrongModifiersDoNotPeek() {
        XCTAssertNil(hold(from: 0, to: 1, match: false))
    }
}
