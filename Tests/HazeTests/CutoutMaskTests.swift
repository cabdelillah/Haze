import XCTest
@testable import Haze

/// Tests for the app-wide focus mask: a path that covers the screen except for holes where the
/// front app's other windows show.
final class CutoutMaskTests: XCTestCase {
    // A 1000×800 main screen. Window-server coordinates have their origin at the top left.
    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

    private func app(_ n: Int, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> StackedWindow {
        StackedWindow(windowNumber: n, isFrontApp: true, bounds: CGRect(x: x, y: y, width: w, height: h))
    }
    private func other(_ n: Int, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> StackedWindow {
        StackedWindow(windowNumber: n, isFrontApp: false, bounds: CGRect(x: x, y: y, width: w, height: h))
    }

    private func path(_ stack: [StackedWindow], screenFrame: CGRect? = nil) -> CGPath? {
        OverlayWindow.cutoutPath(for: stack, screenFrame: screenFrame ?? screen, mainScreenHeight: 800)
    }

    /// Whether the blur shows at a point given as screen-local x and top-down y.
    private func blurred(_ path: CGPath, x: CGFloat, y: CGFloat) -> Bool {
        path.contains(CGPoint(x: x, y: 800 - y), using: .evenOdd)
    }

    func testNoAppWindowsMeansNoMask() {
        XCTAssertNil(path([]))
        XCTAssertNil(path([other(2, 0, 0, 100, 100)]))
    }

    func testAppWindowBecomesHole() {
        let p = path([app(1, 100, 100, 300, 200)])!
        XCTAssertFalse(blurred(p, x: 250, y: 200), "inside the app's window: no blur")
        XCTAssertTrue(blurred(p, x: 600, y: 600), "elsewhere: blurred")
    }

    func testOtherAppWindowOnTopKeepsItsBlur() {
        // Front to back: another app's window (x 300…500) lies on top of the app's window.
        let p = path([other(2, 300, 150, 200, 200), app(1, 100, 100, 300, 200)])!
        XCTAssertFalse(blurred(p, x: 150, y: 200), "uncovered part of the app's window: sharp")
        XCTAssertTrue(blurred(p, x: 350, y: 200), "part covered by the other app: blurred")
        XCTAssertTrue(blurred(p, x: 450, y: 320), "rest of the other app's window: blurred")
    }

    func testOtherAppWindowBelowDoesNotRestoreBlur() {
        let p = path([app(1, 100, 100, 300, 200), other(2, 300, 150, 200, 200)])!
        XCTAssertFalse(blurred(p, x: 350, y: 200))
    }

    func testOverlappingAppWindowsStayHoles() {
        // Two of the app's windows overlap; with even-odd filling an overlap would flip back to
        // blurred unless the holes are kept disjoint.
        let p = path([app(1, 100, 100, 300, 200), app(3, 250, 150, 300, 200)])!
        XCTAssertFalse(blurred(p, x: 300, y: 200), "overlap of the two windows")
        XCTAssertFalse(blurred(p, x: 150, y: 150))
        // The back window's visible part is split into pieces; check inside each one.
        XCTAssertFalse(blurred(p, x: 500, y: 320), "lower strip of the back window")
        XCTAssertFalse(blurred(p, x: 500, y: 250), "right strip of the back window")
        XCTAssertTrue(blurred(p, x: 700, y: 250), "just outside both windows")
    }

    func testOnlyUncoveredWindowsKeepRoundedCorners() {
        let holes = OverlayWindow.holes(for: [other(2, 300, 150, 200, 200), app(1, 100, 100, 300, 200),
                                              app(3, 700, 500, 200, 100)],
                                        screenFrame: screen, mainScreenHeight: 800)
        XCTAssertEqual(holes.filter(\.whole).count, 1, "only window 3 is fully visible")
        XCTAssertTrue(holes.filter { !$0.whole }.allSatisfy { $0.rect.width > 0 && $0.rect.height > 0 })
    }

    func testSecondScreenOffset() {
        // A second screen to the right of the main one; a window on it at global x 1100.
        let right = CGRect(x: 1000, y: 0, width: 1000, height: 800)
        let p = path([app(1, 1100, 100, 200, 200)], screenFrame: right)!
        XCTAssertFalse(blurred(p, x: 200, y: 200), "window shows at local x 100…300")
        XCTAssertTrue(blurred(p, x: 50, y: 200))
    }
}
