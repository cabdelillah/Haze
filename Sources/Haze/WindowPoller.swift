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
    /// App-wide focus only: the windows stacked under the focused one, front to back, down to
    /// the front app's lowest window. Empty when the app has no other visible windows (or when
    /// app-wide focus is off), so moving unrelated windows doesn't trigger updates.
    var stackBelow: [StackedWindow] = []
}

/// A window under the focused one, as far as the app-wide cutouts care.
struct StackedWindow: Equatable {
    let windowNumber: Int
    /// True for the front app's own windows (cut out of the blur), false for other apps'
    /// windows lying on top of them (they keep the blur).
    let isFrontApp: Bool
    let bounds: CGRect   // CoreGraphics coordinates
}

/// Polls the on-screen window list (no Accessibility or Screen Recording permission needed:
/// bounds, layer, PID and window number are readable without either).
final class WindowPoller {
    var onChange: ((FocusedWindow?) -> Void)?

    private var timer: Timer?
    private(set) var current: FocusedWindow?
    /// Also report the front app's other windows (for app-wide focus).
    var appWide = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let minSize: CGFloat = 50

    /// Normally the window list is read every 3rd tick (10 times a second). While app-wide
    /// cutouts are moving (a window being dragged) every tick counts, so holes track smoothly.
    private static let tickInterval: TimeInterval = 1.0 / 30
    private static let ticksPerPoll = 3
    private var tick = 0
    private var fastUntil = Date.distantPast

    func start() {
        stop()
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tick += 1
            if self.tick % Self.ticksPerPoll == 0 || Date() < self.fastUntil { self.poll() }
        }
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
        let found = Self.frontmostWindow(ownPID: ownPID, minSize: minSize, appWide: appWide)
        if found != current {
            if let found, !found.stackBelow.isEmpty, found.stackBelow != current?.stackBelow {
                fastUntil = Date().addingTimeInterval(1)
            }
            current = found
            onChange?(found)
        }
    }

    static func frontmostWindow(ownPID: pid_t, minSize: CGFloat, appWide: Bool) -> FocusedWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ownPID else { return nil }

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        return focusedWindow(in: list, frontPID: app.processIdentifier, ownPID: ownPID,
                             frontIsFinder: app.bundleIdentifier == "com.apple.finder",
                             minSize: minSize, appWide: appWide)
    }

    /// Picks the focused window from a front-to-back window list (the shape
    /// CGWindowListCopyWindowInfo returns). Pure, so it can be tested with made-up lists.
    static func focusedWindow(in list: [[String: Any]], frontPID: pid_t, ownPID: pid_t,
                              frontIsFinder: Bool, minSize: CGFloat,
                              appWide: Bool = false) -> FocusedWindow? {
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
            var focused = FocusedWindow(windowNumber: number, pid: pid, bounds: bounds,
                                        windowBelow: below?[kCGWindowNumber as String] as? Int)
            if appWide {
                focused.stackBelow = stack(in: list[(index + 1)...], frontPID: frontPID, ownPID: ownPID,
                                           minSize: minSize, isVisible: isVisibleNormalWindow)
            }
            return focused
        }
        return nil
    }

    /// The windows under the focused one, front to back, cut off after the front app's lowest
    /// window (anything further down is blurred anyway). Haze's own overlays are skipped.
    private static func stack(in rest: ArraySlice<[String: Any]>, frontPID: pid_t, ownPID: pid_t,
                              minSize: CGFloat, isVisible: ([String: Any]) -> Bool) -> [StackedWindow] {
        var entries: [StackedWindow] = []
        for info in rest where isVisible(info) {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            let isFront = pid == frontPID
            if isFront && (bounds.width < minSize || bounds.height < minSize) { continue }
            entries.append(StackedWindow(windowNumber: number, isFrontApp: isFront, bounds: bounds))
        }
        guard let last = entries.lastIndex(where: { $0.isFrontApp }) else { return [] }
        return Array(entries[...last])
    }
}
