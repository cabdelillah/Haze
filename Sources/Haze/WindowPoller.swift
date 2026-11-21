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
        let frontPID = app.processIdentifier

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        func isVisibleNormalWindow(_ info: [String: Any]) -> Bool {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { return false }
            if let alpha = info[kCGWindowAlpha as String] as? Double, alpha <= 0.01 { return false }
            return true
        }

        // The list is ordered front to back, so the first match is the focused window.
        for (index, info) in list.enumerated() {
            guard isVisibleNormalWindow(info),
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid == frontPID,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= minSize, bounds.height >= minSize
            else { continue }
            let below = list[(index + 1)...].first(where: isVisibleNormalWindow)
            return FocusedWindow(windowNumber: number, pid: pid, bounds: bounds,
                                 windowBelow: below?[kCGWindowNumber as String] as? Int)
        }
        return nil
    }
}
