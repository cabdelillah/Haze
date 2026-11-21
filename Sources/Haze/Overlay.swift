import AppKit

/// One full-screen, click-through window per display. It is ordered directly *below* the
/// focused window, so that window simply sits on top of the blur. With app-wide focus, holes are
/// cut where the app's other windows show through (see `setCutouts`).
final class OverlayWindow: NSWindow {
    private let container = NSView()
    private let tintView = NSView()
    private let maskLayer = CAShapeLayer()
    private var cutoutStack: [StackedWindow] = []
    /// Corner radius for the holes. Slightly under macOS's window radius, so a hole never
    /// reveals the blurred-out desktop past a window's rounded corner.
    private static let cutoutCornerRadius: CGFloat = 10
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
        WindowServer.setTag(bit: 48, on: self.windowNumber)
    }

    /// Keep the front app's other windows sharp by masking holes into the blur where they show.
    /// `stack` runs front to back; painting it back to front clears the app's windows and puts
    /// the blur back over any other app's window lying on top of them.
    func setCutouts(_ stack: [StackedWindow]) {
        guard stack != cutoutStack else { return }
        cutoutStack = stack
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let mainHeight = NSScreen.screens.first?.frame.height ?? frame.height
        guard let path = Self.cutoutPath(for: stack, screenFrame: frame, mainScreenHeight: mainHeight) else {
            container.layer?.mask = nil
            return
        }
        // A vector mask: updating a path is cheap, where re-uploading a full-screen bitmap on
        // every frame of a drag cost ~40% CPU.
        maskLayer.frame = container.bounds
        maskLayer.fillRule = .evenOdd
        maskLayer.fillColor = NSColor.black.cgColor
        maskLayer.path = path
        container.layer?.mask = maskLayer
    }

    /// A visible piece of one of the front app's windows. `whole` means nothing covers that
    /// window, so its hole can keep the window's rounded corners.
    struct Hole: Equatable {
        var rect: CGRect
        var whole: Bool
    }

    /// The parts of the front app's windows that show, in this screen's coordinates.
    /// Painted back to front: an app window adds its rect, another app's window lying on top
    /// removes its rect. The result is a set of non-overlapping rectangles.
    static func holes(for stack: [StackedWindow], screenFrame: CGRect, mainScreenHeight: CGFloat) -> [Hole] {
        let screen = CGRect(origin: .zero, size: screenFrame.size)
        func local(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX - screenFrame.minX, y: mainScreenHeight - r.maxY - screenFrame.minY,
                   width: r.width, height: r.height)
        }
        var holes: [Hole] = []
        for entry in stack.reversed() {
            let r = local(entry.bounds)
            guard r.intersects(screen) else { continue }
            // Anything newer (in front) wins over what's behind it.
            holes = holes.flatMap { subtract(r, from: $0) }
            if entry.isFrontApp { holes.append(Hole(rect: r, whole: true)) }
        }
        return holes
    }

    /// The mask path for one screen: the whole screen plus each hole. With the even-odd rule
    /// the holes are left unfilled, so the blur doesn't show there. Nil when there are no holes.
    static func cutoutPath(for stack: [StackedWindow], screenFrame: CGRect, mainScreenHeight: CGFloat) -> CGPath? {
        let holes = holes(for: stack, screenFrame: screenFrame, mainScreenHeight: mainScreenHeight)
        guard !holes.isEmpty else { return nil }
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: screenFrame.size))
        for hole in holes {
            if hole.whole {
                path.addRoundedRect(in: hole.rect, cornerWidth: cutoutCornerRadius, cornerHeight: cutoutCornerRadius)
            } else {
                path.addRect(hole.rect)
            }
        }
        return path
    }

    /// `hole` minus `cut`, as up to four rectangles (strips above, below, left and right).
    private static func subtract(_ cut: CGRect, from hole: Hole) -> [Hole] {
        let a = hole.rect
        let i = a.intersection(cut)
        guard !i.isNull, i.width > 0, i.height > 0 else { return [hole] }
        var out: [CGRect] = []
        if i.minY > a.minY { out.append(CGRect(x: a.minX, y: a.minY, width: a.width, height: i.minY - a.minY)) }
        if a.maxY > i.maxY { out.append(CGRect(x: a.minX, y: i.maxY, width: a.width, height: a.maxY - i.maxY)) }
        if i.minX > a.minX { out.append(CGRect(x: a.minX, y: i.minY, width: i.minX - a.minX, height: i.height)) }
        if a.maxX > i.maxX { out.append(CGRect(x: i.maxX, y: i.minY, width: a.maxX - i.maxX, height: i.height)) }
        return out.map { Hole(rect: $0, whole: false) }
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
    /// Peek lifts the blur without changing where it's stacked.
    private var peeking = false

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
        overlays.forEach { $0.setCutouts(window.stackBelow) }
        setVisible(true)
    }

    /// Fade the blur out while the peek keys are held, and back in when they're released.
    func setPeeking(_ peek: Bool) {
        guard peek != peeking else { return }
        peeking = peek
        guard visible else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = peek ? 0.15 : 0.25
            ctx.timingFunction = CAMediaTimingFunction(name: peek ? .easeOut : .easeInEaseOut)
            overlays.forEach { $0.animator().alphaValue = peek ? 0 : 1 }
        }
    }

    private func setVisible(_ show: Bool) {
        guard show != visible else { return }
        visible = show
        let target: CGFloat = show && !peeking ? 1 : 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = show ? 0.25 : 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: show ? .easeOut : .easeIn)
            overlays.forEach { $0.animator().alphaValue = target }
        } completionHandler: { [weak self] in
            guard let self, !self.visible else { return }
            self.overlays.forEach { $0.orderOut(nil) }
            self.orderedBelow = nil
        }
    }
}
