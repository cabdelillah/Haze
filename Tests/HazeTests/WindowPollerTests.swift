import XCTest
@testable import Haze

/// Tests for picking the focused window out of a front-to-back window list.
final class WindowPollerTests: XCTestCase {
    private let haze: pid_t = 1, finder: pid_t = 2, textEdit: pid_t = 3, chrome: pid_t = 4

    /// A fake CGWindowListCopyWindowInfo entry.
    private func window(_ number: Int, pid: pid_t, layer: Int = 0, alpha: Double = 1,
                        size: CGFloat = 400) -> [String: Any] {
        [kCGWindowNumber as String: number,
         kCGWindowOwnerPID as String: pid,
         kCGWindowLayer as String: layer,
         kCGWindowAlpha as String: alpha,
         kCGWindowBounds as String: CGRect(x: 0, y: 0, width: size, height: size).dictionaryRepresentation]
    }

    private func pick(_ list: [[String: Any]], front: pid_t, frontIsFinder: Bool = false) -> FocusedWindow? {
        WindowPoller.focusedWindow(in: list, frontPID: front, ownPID: haze,
                                   frontIsFinder: frontIsFinder, minSize: 50)
    }

    func testFrontAppWindowOnTop() {
        let w = pick([window(10, pid: textEdit), window(99, pid: haze), window(20, pid: chrome)], front: textEdit)
        XCTAssertEqual(w?.windowNumber, 10)
        XCTAssertEqual(w?.windowBelow, 99)
    }

    func testDesktopClickWithBuriedFinderWindowFocusesNothing() {
        let list = [window(10, pid: textEdit), window(99, pid: haze), window(30, pid: finder)]
        XCTAssertNil(pick(list, front: finder, frontIsFinder: true))
    }

    func testFinderWindowInFrontIsFocused() {
        let list = [window(30, pid: finder), window(99, pid: haze), window(10, pid: textEdit)]
        XCTAssertEqual(pick(list, front: finder, frontIsFinder: true)?.windowNumber, 30)
    }

    func testFinderWindowWithOnlyHazeAboveIsFocused() {
        let list = [window(99, pid: haze), window(30, pid: finder)]
        XCTAssertEqual(pick(list, front: finder, frontIsFinder: true)?.windowNumber, 30)
    }

    func testOtherAppsStillFocusWhenBriefDuringLaunch() {
        // Only Finder gets the "buried window" treatment; a launching app's window may
        // briefly sit under another app's.
        let list = [window(20, pid: chrome), window(10, pid: textEdit)]
        XCTAssertEqual(pick(list, front: textEdit)?.windowNumber, 10)
    }

    func testSkipsInvisibleAndTinyWindows() {
        let list = [window(11, pid: textEdit, alpha: 0), window(12, pid: textEdit, size: 20), window(13, pid: textEdit)]
        XCTAssertEqual(pick(list, front: textEdit)?.windowNumber, 13)
    }

    func testIgnoresWindowsAboveNormalLevel() {
        let list = [window(14, pid: textEdit, layer: 25), window(15, pid: textEdit)]
        XCTAssertEqual(pick(list, front: textEdit)?.windowNumber, 15)
    }

    func testReportsWindowThatSlippedBetweenFocusAndBlur() {
        let list = [window(10, pid: textEdit), window(20, pid: chrome), window(99, pid: haze)]
        XCTAssertEqual(pick(list, front: textEdit)?.windowBelow, 20)
    }

    func testNoWindowForFrontApp() {
        XCTAssertNil(pick([window(20, pid: chrome)], front: textEdit))
    }

    // MARK: App-wide focus

    private func pickAppWide(_ list: [[String: Any]], front: pid_t) -> FocusedWindow? {
        WindowPoller.focusedWindow(in: list, frontPID: front, ownPID: haze,
                                   frontIsFinder: false, minSize: 50, appWide: true)
    }

    func testAppWideListsWindowsDownToAppsLowestWindow() {
        // TextEdit A, Haze, Calculator, TextEdit B, Chrome: Chrome is below the app's lowest
        // window, so it's irrelevant; Haze's overlay is skipped.
        let list = [window(10, pid: textEdit), window(99, pid: haze), window(40, pid: chrome),
                    window(11, pid: textEdit), window(41, pid: chrome)]
        let stack = pickAppWide(list, front: textEdit)?.stackBelow
        XCTAssertEqual(stack?.map(\.windowNumber), [40, 11])
        XCTAssertEqual(stack?.map(\.isFrontApp), [false, true])
    }

    func testAppWideStackEmptyWhenAppHasOneWindow() {
        let list = [window(10, pid: textEdit), window(99, pid: haze), window(40, pid: chrome)]
        XCTAssertEqual(pickAppWide(list, front: textEdit)?.stackBelow, [])
    }

    func testAppWideSkipsTinyAppWindows() {
        let list = [window(10, pid: textEdit), window(40, pid: chrome), window(12, pid: textEdit, size: 10)]
        XCTAssertEqual(pickAppWide(list, front: textEdit)?.stackBelow, [])
    }

    func testStackNotReportedWhenAppWideOff() {
        let list = [window(10, pid: textEdit), window(40, pid: chrome), window(11, pid: textEdit)]
        XCTAssertEqual(pick(list, front: textEdit)?.stackBelow, [])
    }
}
