import AppKit
import CoreGraphics

/// The window Haze keeps sharp.
struct FocusedWindow: Equatable {
    let windowNumber: Int
    let pid: pid_t
    let bounds: CGRect   // CoreGraphics coordinates (origin top-left of main display)
    /// The visible normal-level window directly beneath it. When the blur is in place this
    /// is one of Haze's overlays; anything else means a window slipped in between
    /// (an app was unhidden, a background app raised a window) and the blur must re-stack.
    let windowBelow: Int?
}

/// Polls the on-screen window list (no Accessibility or Screen Recording permission needed:
/// bounds, layer, PID and window number are readable without either).
final class WindowPoller {
    var onChange: ((FocusedWindow?) -> Void)?

    private var timer: Timer?
    private(set) var current: FocusedWindow?
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let minSize: CGFloat = 50

    func start(interval: TimeInterval = 0.1) {
        stop()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Re-run immediately (e.g. right after an app activation notification).
    func poll() {
        let found = Self.frontmostWindow(ownPID: ownPID, minSize: minSize)
        if found != current {
            current = found
            onChange?(found)
        }
    }

    static func frontmostWindow(ownPID: pid_t, minSize: CGFloat) -> FocusedWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ownPID else { return nil }

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        return focusedWindow(in: list, frontPID: app.processIdentifier, ownPID: ownPID,
                             frontIsFinder: app.bundleIdentifier == "com.apple.finder", minSize: minSize)
    }

    /// Picks the focused window from a front-to-back window list (the shape
    /// CGWindowListCopyWindowInfo returns). Pure, so it can be tested with made-up lists.
    static func focusedWindow(in list: [[String: Any]], frontPID: pid_t, ownPID: pid_t,
                              frontIsFinder: Bool, minSize: CGFloat) -> FocusedWindow? {
        func isVisibleNormalWindow(_ info: [String: Any]) -> Bool {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { return false }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { return false }
            return true
        }

        // Clicking the desktop makes Finder the front app without raising its windows. Its top
        // window can then sit under other apps' windows; treat that as "nothing focused" instead
        // of stacking the blur under a buried window.
        var otherAppWindowAbove = false

        // The list is ordered front to back, so the first match is the focused window.
        for (index, info) in list.enumerated() {
            guard isVisibleNormalWindow(info),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t else { continue }
            if pid != frontPID {
                if pid != ownPID { otherAppWindowAbove = true }
                continue
            }
            guard let number = info[kCGWindowNumber as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= minSize, bounds.height >= minSize
            else { continue }
            if frontIsFinder && otherAppWindowAbove { return nil }
            let below = list[(index + 1)...].first(where: isVisibleNormalWindow)
            return FocusedWindow(windowNumber: number, pid: pid, bounds: bounds,
                                 windowBelow: below?[kCGWindowNumber as String] as? Int)
        }
        return nil
    }
}
