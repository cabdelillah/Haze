import XCTest
@testable import Haze

/// Tests for the app-wide focus mask: opaque keeps the blur, transparent is a hole.
final class CutoutMaskTests: XCTestCase {
    // A 1000×800 main screen. Window-server coordinates have their origin at the top left.
    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

    private func mask(_ stack: [StackedWindow], screenFrame: CGRect? = nil) -> CGImage {
        OverlayWindow.cutoutMask(for: stack, screenFrame: screenFrame ?? screen,
                                 mainScreenHeight: 800, scale: 1)!
    }

    /// Mask alpha at a point given in window-server (top-left origin) coordinates:
    /// 255 = blurred, 0 = hole. Named `gray` for readability in the assertions.
    private func gray(_ image: CGImage, x: Int, y: Int) -> UInt8 {
        XCTAssertEqual(image.alphaInfo, .premultipliedLast, "a layer mask needs an alpha channel")
        let data = CFDataGetBytePtr(image.dataProvider!.data!)!
        // CGImage rows run top to bottom too; RGBA, so alpha is the 4th byte.
        return data[y * image.bytesPerRow + x * 4 + 3]
    }

    func testAppWindowBecomesHole() {
        let img = mask([StackedWindow(windowNumber: 1, isFrontApp: true,
                                      bounds: CGRect(x: 100, y: 100, width: 300, height: 200))])
        XCTAssertEqual(gray(img, x: 250, y: 200), 0, "inside the app's window: no blur")
        XCTAssertEqual(gray(img, x: 600, y: 600), 255, "elsewhere: blurred")
    }

    func testOtherAppWindowOnTopKeepsItsBlur() {
        // Front to back: another app's window (300…500 wide) lies on top of the app's window.
        let img = mask([
            StackedWindow(windowNumber: 2, isFrontApp: false, bounds: CGRect(x: 300, y: 150, width: 200, height: 200)),
            StackedWindow(windowNumber: 1, isFrontApp: true, bounds: CGRect(x: 100, y: 100, width: 300, height: 200)),
        ])
        XCTAssertEqual(gray(img, x: 150, y: 200), 0, "uncovered part of the app's window: sharp")
        XCTAssertEqual(gray(img, x: 350, y: 200), 255, "part covered by the other app: blurred")
        XCTAssertEqual(gray(img, x: 450, y: 320), 255, "rest of the other app's window: blurred")
    }

    func testOtherAppWindowBelowDoesNotRestoreBlur() {
        // The other app's window is *under* the app's window, so the hole wins.
        let img = mask([
            StackedWindow(windowNumber: 1, isFrontApp: true, bounds: CGRect(x: 100, y: 100, width: 300, height: 200)),
            StackedWindow(windowNumber: 2, isFrontApp: false, bounds: CGRect(x: 300, y: 150, width: 200, height: 200)),
        ])
        XCTAssertEqual(gray(img, x: 350, y: 200), 0)
    }

    func testSecondScreenOffset() {
        // A second screen to the right of the main one; a window on it at global x 1100.
        let right = CGRect(x: 1000, y: 0, width: 1000, height: 800)
        let img = mask([StackedWindow(windowNumber: 1, isFrontApp: true,
                                      bounds: CGRect(x: 1100, y: 100, width: 200, height: 200))],
                       screenFrame: right)
        XCTAssertEqual(gray(img, x: 200, y: 200), 0, "window shows at local x 100…300")
        XCTAssertEqual(gray(img, x: 50, y: 200), 255)
    }
}
