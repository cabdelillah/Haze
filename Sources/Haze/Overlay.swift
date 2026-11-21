import AppKit

/// One full-screen, click-through window per display. It never draws a cutout: it is ordered
/// directly *below* the focused window, so that window simply sits on top of the blur.
final class OverlayWindow: NSWindow {
    private let container = NSView()
    private let tintView = NSView()
    private(set) var blurView: BlurSurface
    let screenID: CGDirectDisplayID

    init(screen: NSScreen, settings: Settings) {
        screenID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) ?? 0
        blurView = Self.makeBlur(engine: settings.engine, frame: NSRect(origin: .zero, size: screen.frame.size), settings: settings)

        super.init(contentRect: NSRect(origin: .zero, size: screen.frame.size),
                   styleMask: [.borderless], backing: .buffered, defer: true)
        setFrame(screen.frame, display: false)

        isOpaque = false
        // Not fully clear: a 0.001-alpha background keeps the window composited everywhere
        // (Monocle does exactly this).
        backgroundColor = NSColor.white.withAlphaComponent(0.001)
        // Have the window server host our layer tree so CABackdropLayer can sample other apps.
        // Toggled off then on, as Monocle does, to force the re-host.
        setPrivateFlag("canHostLayersInWindowServer", false)
        setPrivateFlag("canHostLayersInWindowServer", true)
        hasShadow = false
        ignoresMouseEvents = true          // clicks go straight through to the blurred windows
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Same level as ordinary app windows, so it can be stacked between them.
        level = .normal
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .fullScreenNone]
        alphaValue = 0

        container.frame = NSRect(origin: .zero, size: screen.frame.size)
        container.autoresizingMask = [.width, .height]
        container.wantsLayer = true
        contentView = container

        blurView.frame = container.bounds
        blurView.autoresizingMask = [.width, .height]
        container.addSubview(blurView)

        tintView.frame = container.bounds
        tintView.autoresizingMask = [.width, .height]
        tintView.wantsLayer = true
        tintView.layer?.backgroundColor = NSColor.black.cgColor
        container.addSubview(tintView)

        applyStyle(settings, animated: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Stack directly under `windowNumber` (a window of any app), then reapply the private
    /// window-server tweaks Monocle uses after every re-order.
    func place(below windowNumber: Int) {
        order(.below, relativeTo: windowNumber)
        setPrivateFlag("shouldAutoFlattenLayerTree", false)
        WindowServer.setTag(bit: 48, on: self.windowNumber)
    }

    /// KVC on private NSWindow properties, skipped if the property doesn't exist
    /// (setValue(_:forKey:) on an unknown key would crash).
    private func setPrivateFlag(_ key: String, _ value: Bool) {
        let setter = "set" + key.prefix(1).uppercased() + key.dropFirst() + ":"
        guard responds(to: NSSelectorFromString(setter)) else {
            NSLog("Haze: NSWindow has no \(key); skipping")
            return
        }
        setValue(value, forKey: key)
    }

    func applyStyle(_ s: Settings, animated: Bool) {
        let engineMatches = (s.engine == .backdrop) == (blurView is BackdropBlurView)
        if !engineMatches {
            let replacement = Self.makeBlur(engine: s.engine, frame: container.bounds, settings: s)
            replacement.autoresizingMask = [.width, .height]
            container.replaceSubview(blurView, with: replacement)
            blurView = replacement
        }
        blurView.apply(radius: s.radius, monochrome: s.monochrome, animated: animated)
        tintView.layer?.opacity = Float(s.tintOpacity)
    }

    private static func makeBlur(engine: BlurEngine, frame: NSRect, settings s: Settings) -> BlurSurface {
        if engine == .backdrop,
           let v = BackdropBlurView(frame: frame, radius: s.radius, monochrome: s.monochrome) {
            return v
        }
        return VisualEffectBlurView(frame: frame)
    }
}

/// Owns the overlays and keeps them stacked under whatever window is focused.
final class OverlayManager {
    private var overlays: [OverlayWindow] = []
    private let settings: Settings
    private var orderedBelow: Int?     // window number we're currently stacked under
    private var visible = false

    init(settings: Settings) {
        self.settings = settings
        rebuild()
    }

    /// Recreate overlays, e.g. after displays are added, removed or rearranged.
    func rebuild() {
        overlays.forEach { $0.orderOut(nil) }
        overlays = NSScreen.screens.map { OverlayWindow(screen: $0, settings: settings) }
        orderedBelow = nil
        visible = false
    }

    /// Whether a window number belongs to one of the overlays.
    func owns(windowNumber: Int) -> Bool {
        overlays.contains { $0.windowNumber == windowNumber }
    }

    var activeEngineIsPrivate: Bool {
        overlays.first.map { $0.blurView is BackdropBlurView } ?? false
    }

    func applyStyle(animated: Bool = true) {
        overlays.forEach { $0.applyStyle(settings, animated: animated) }
    }

    /// Call whenever the focused window changes (or nil when nothing should stay sharp).
    func focus(on window: FocusedWindow?, force: Bool = false) {
        guard settings.enabled, let window else {
            setVisible(false)
            return
        }
        if force || orderedBelow != window.windowNumber || !visible {
            for o in overlays {
                o.place(below: window.windowNumber)
            }
            orderedBelow = window.windowNumber
        }
        setVisible(true)
    }

    private func setVisible(_ show: Bool) {
        guard show != visible else { return }
        visible = show
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = show ? 0.25 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: show ? .easeOut : .easeIn)
            overlays.forEach { $0.animator().alphaValue = show ? 1 : 0 }
        } completionHandler: { [weak self] in
            guard let self, !self.visible else { return }
            self.overlays.forEach { $0.orderOut(nil) }
            self.orderedBelow = nil
        }
    }
}
