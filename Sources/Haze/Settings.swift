import AppKit

enum BlurEngine: String, CaseIterable {
    case backdrop   // private CABackdropLayer: adjustable radius + monochrome
    case visualEffect  // public NSVisualEffectView: fixed blur

    var title: String {
        switch self {
        case .backdrop: return "Backdrop (adjustable, private API)"
        case .visualEffect: return "Visual Effect (public API)"
        }
    }
}

/// Persisted settings. Every change calls `onChange`.
final class Settings {
    static let shared = Settings()
    var onChange: (() -> Void)?

    private let d = UserDefaults.standard

    private init() {
        d.register(defaults: [
            "enabled": true,
            "radius": 30.0,
            "monochrome": 0.0,
            "tintOpacity": 0.15,
            "engine": BlurEngine.backdrop.rawValue,
            "appWideFocus": true,
            "peekKey": PeekKey.controlOption.rawValue,
        ])
    }

    /// Modifier keys that lift the blur while held.
    var peekKey: PeekKey {
        get { PeekKey(rawValue: d.string(forKey: "peekKey") ?? "") ?? .controlOption }
        set { d.set(newValue.rawValue, forKey: "peekKey"); onChange?() }
    }

    /// Keep every window of the front app sharp, not just its top window.
    var appWideFocus: Bool {
        get { d.bool(forKey: "appWideFocus") }
        set { d.set(newValue, forKey: "appWideFocus"); onChange?() }
    }

    var enabled: Bool {
        get { d.bool(forKey: "enabled") }
        set { d.set(newValue, forKey: "enabled"); onChange?() }
    }
    /// Blur radius in points, 0...100.
    var radius: Double {
        get { d.double(forKey: "radius") }
        set { d.set(newValue, forKey: "radius"); onChange?() }
    }
    /// 0 = full color, 1 = grayscale.
    var monochrome: Double {
        get { d.double(forKey: "monochrome") }
        set { d.set(newValue, forKey: "monochrome"); onChange?() }
    }
    /// Opacity of the black tint drawn over the blur, 0...0.8.
    var tintOpacity: Double {
        get { d.double(forKey: "tintOpacity") }
        set { d.set(newValue, forKey: "tintOpacity"); onChange?() }
    }
    var engine: BlurEngine {
        get { BlurEngine(rawValue: d.string(forKey: "engine") ?? "") ?? .backdrop }
        set { d.set(newValue.rawValue, forKey: "engine"); onChange?() }
    }

    /// Bundle IDs of apps that never get blurred: while one is in front, the overlay hides.
    var excludedBundleIDs: [String] {
        get { d.stringArray(forKey: "excludedBundleIDs") ?? [] }
        set { d.set(newValue, forKey: "excludedBundleIDs"); onChange?() }
    }

    func isExcluded(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excludedBundleIDs.contains(bundleID)
    }

    /// The global toggle shortcut, or nil if the user cleared it.
    var shortcut: Shortcut? {
        get {
            if d.bool(forKey: "shortcutCleared") { return nil }
            guard d.object(forKey: "shortcutKeyCode") != nil,
                  let key = d.string(forKey: "shortcutKey") else { return .default }
            return Shortcut(keyCode: UInt32(d.integer(forKey: "shortcutKeyCode")),
                            modifiers: NSEvent.ModifierFlags(rawValue: UInt(d.integer(forKey: "shortcutModifiers"))),
                            key: key)
        }
        set {
            if let s = newValue {
                d.set(false, forKey: "shortcutCleared")
                d.set(Int(s.keyCode), forKey: "shortcutKeyCode")
                d.set(Int(s.modifiers.rawValue), forKey: "shortcutModifiers")
                d.set(s.key, forKey: "shortcutKey")
            } else {
                d.set(true, forKey: "shortcutCleared")
            }
            onChange?()
        }
    }
}

/// A key plus modifiers, e.g. ⌥⌘B.
struct Shortcut: Equatable {
    var keyCode: UInt32
    var modifiers: NSEvent.ModifierFlags
    /// What to show for the key itself ("B", "Space", "F5", "←").
    var key: String

    static let `default` = Shortcut(keyCode: 11 /* kVK_ANSI_B */, modifiers: [.option, .command], key: "B")

    /// Modifiers in Apple's standard order: ⌃⌥⇧⌘.
    var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + key
    }

    /// Builds a shortcut from a key press. Returns nil if it has no ⌘, ⌥ or ⌃: a bare key
    /// or Shift+key would swallow normal typing everywhere.
    init?(event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !mods.intersection([.command, .option, .control]).isEmpty else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: mods,
                  key: Self.keyName(code: event.keyCode, characters: event.charactersIgnoringModifiers))
    }

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift])
        self.key = key
    }

    private static let specialKeys: [UInt16: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    private static func keyName(code: UInt16, characters: String?) -> String {
        if let name = specialKeys[code] { return name }
        let chars = (characters ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return chars.isEmpty ? "Key \(code)" : chars.uppercased()
    }
}
