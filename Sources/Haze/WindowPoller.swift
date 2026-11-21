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
///
/// Reading the window list is the main cost of running Haze, so the rate adapts:
/// 4 times a second when nothing is happening, 10 for a couple of seconds after a click, app
/// switch or window change, and 30 while app-wide cutouts are moving (a window being dragged).
final class WindowPoller {
    var onChange: ((FocusedWindow?) -> Void)?

    private var timer: Timer?
    private(set) var current: FocusedWindow?
    /// Also report the front app's other windows (for app-wide focus).
    var appWide = false
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let minSize: CGFloat = 50

    /// The front app, kept up to date from activation notifications. Asking NSWorkspace and
    /// NSRunningApplication on every poll costs a LaunchServices round trip each time.
    private(set) var frontPID: pid_t?
    private(set) var frontBundleID: String?

    enum Pace: Equatable {
        case idle, active, tracking
        var interval: TimeInterval {
            switch self {
            case .idle: return 0.25
            case .active: return 0.1
            case .tracking: return 1.0 / 30
            }
        }
    }
    private(set) var pace: Pace = .active
    private var activeUntil = Date.distantPast
    private var trackingUntil = Date.distantPast
    private static let activeDuration: TimeInterval = 2

    func start() {
        stop()
        if frontPID == nil { setFrontApp(NSWorkspace.shared.frontmostApplication) }
        activeUntil = Date().addingTimeInterval(Self.activeDuration)
        schedule(.active)
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Call when the front app changes (from NSWorkspace.didActivateApplicationNotification).
    func setFrontApp(_ app: NSRunningApplication?) {
        frontPID = app?.processIdentifier
        frontBundleID = app?.bundleIdentifier
    }

    /// Something probably changed (a click, an app switch): poll quickly for a while.
    func nudge() {
        activeUntil = Date().addingTimeInterval(Self.activeDuration)
        if pace == .idle { schedule(.active) }
    }

    private func schedule(_ newPace: Pace) {
        pace = newPace
        timer?.invalidate()
        let t = Timer(timeInterval: newPace.interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = newPace.interval * 0.2   // lets macOS batch Haze's wake-ups with others
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        poll()
        let now = Date()
        let wanted: Pace = now < trackingUntil ? .tracking : (now < activeUntil ? .active : .idle)
        if wanted != pace { schedule(wanted) }
    }

    /// Re-run immediately (e.g. right after an app activation notification).
    func poll() {
        let found = frontmostWindow()
        if found != current {
            let now = Date()
            activeUntil = now.addingTimeInterval(Self.activeDuration)
            if let found, !found.stackBelow.isEmpty, found.stackBelow != current?.stackBelow {
                trackingUntil = now.addingTimeInterval(1)
            }
            current = found
            onChange?(found)
        }
    }

    private func frontmostWindow() -> FocusedWindow? {
        guard let frontPID, frontPID != ownPID else { return nil }
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        return Self.focusedWindow(in: list, frontPID: frontPID, ownPID: ownPID,
                                  frontIsFinder: frontBundleID == "com.apple.finder",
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
