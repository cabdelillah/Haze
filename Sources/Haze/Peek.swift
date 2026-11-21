import AppKit
import CoreGraphics

/// Which modifier keys, held on their own, lift the blur.
enum PeekKey: String, CaseIterable {
    case off
    case controlOption
    case optionCommand
    case controlCommand

    var title: String {
        switch self {
        case .off: return "Off"
        case .controlOption: return "⌃⌥  Control-Option"
        case .optionCommand: return "⌥⌘  Option-Command"
        case .controlCommand: return "⌃⌘  Control-Command"
        }
    }

    /// The exact set of modifiers that must be down (and nothing else).
    var flags: CGEventFlags? {
        switch self {
        case .off: return nil
        case .controlOption: return [.maskControl, .maskAlternate]
        case .optionCommand: return [.maskAlternate, .maskCommand]
        case .controlCommand: return [.maskControl, .maskCommand]
        }
    }
}

/// The peek decision, kept free of timers and system calls so it can be unit-tested.
struct PeekState {
    /// How long the keys must be held before the blur lifts, so quick shortcuts don't flicker it.
    static let holdDelay: TimeInterval = 0.25

    private(set) var isPeeking = false
    private var holdStart: TimeInterval?
    /// Once another key interrupts a hold, wait for the modifiers to be released before
    /// peeking again, so ⌃⌥ + arrow keys never turns into a peek.
    private var interrupted = false

    /// Feed one sample. Returns the new peeking state when it changes, nil otherwise.
    @discardableResult
    mutating func update(modifiersMatch: Bool, otherKeyDown: Bool, now: TimeInterval) -> Bool? {
        guard modifiersMatch else {
            holdStart = nil
            interrupted = false
            return setPeeking(false)
        }
        if otherKeyDown || interrupted {
            interrupted = true
            holdStart = nil
            return setPeeking(false)
        }
        if holdStart == nil { holdStart = now }
        if let start = holdStart, now - start >= Self.holdDelay {
            return setPeeking(true)
        }
        return nil
    }

    private mutating func setPeeking(_ value: Bool) -> Bool? {
        guard value != isPeeking else { return nil }
        isPeeking = value
        return value
    }
}

/// Watches the keyboard state 20 times a second. Reading which keys are down needs no
/// Accessibility or Input Monitoring permission, unlike monitoring key events.
final class PeekDetector {
    var key: PeekKey = .off {
        didSet { if key == .off { reset() } }
    }
    var onChange: ((Bool) -> Void)?

    private var timer: Timer?
    private var state = PeekState()

    /// Modifier key codes (⇧ ⌃ ⌥ ⌘ on both sides, Caps Lock, Fn); everything else counts as
    /// "another key".
    private static let modifierKeyCodes: Set<CGKeyCode> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]
    private static let relevantFlags: CGEventFlags = [.maskShift, .maskControl, .maskAlternate,
                                                      .maskCommand, .maskSecondaryFn]

    func start() {
        // 20 checks a second is plenty against the 0.25 s hold delay; the tolerance lets macOS
        // batch these wake-ups with others.
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.sample() }
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func sample() {
        guard let wanted = key.flags else { return }
        let current = CGEventSource.flagsState(.combinedSessionState).intersection(Self.relevantFlags)
        let match = current == wanted
        // Only scan the other keys while the modifiers match; that's the only time it matters.
        let otherDown = match && Self.anyNonModifierKeyDown()
        if let changed = state.update(modifiersMatch: match, otherKeyDown: otherDown,
                                      now: ProcessInfo.processInfo.systemUptime) {
            onChange?(changed)
        }
    }

    private func reset() {
        if let changed = state.update(modifiersMatch: false, otherKeyDown: false,
                                      now: ProcessInfo.processInfo.systemUptime) {
            onChange?(changed)
        }
    }

    private static func anyNonModifierKeyDown() -> Bool {
        for code in CGKeyCode(0)...CGKeyCode(127) where !modifierKeyCodes.contains(code) {
            if CGEventSource.keyState(.combinedSessionState, key: code) { return true }
        }
        return false
    }
}
