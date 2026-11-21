import AppKit

/// One full-screen, click-through window per display. It is ordered directly *below* the
/// focused window, so that window simply sits on top of the blur. With app-wide focus, holes are
/// cut where the app's other windows show through (see `setCutouts`).
final class OverlayWindow: NSWindow {
    private let container = NSView()
    private let tintView = NSView()
    private let maskLayer = CALayer()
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
        // Rendered at 1x: a few MB per update instead of 4x that on Retina, which matters
        // while a window is being dragged. The slightly soft hole edge isn't noticeable.
        guard stack.contains(where: { $0.isFrontApp }),
              let mask = Self.cutoutMask(for: stack, screenFrame: frame, mainScreenHeight: mainHeight, scale: 1)
        else {
            container.layer?.mask = nil
            return
        }
        maskLayer.frame = container.bounds
        maskLayer.contents = mask
        container.layer?.mask = maskLayer
    }

    /// Paints the cutout mask for one screen. A layer mask uses alpha: opaque keeps the blur,
    /// transparent is a hole. `screenFrame` is the screen in Cocoa coordinates; stack bounds are
    /// window-server coordinates (top-left origin on the main display of height `mainScreenHeight`).
    static func cutoutMask(for stack: [StackedWindow], screenFrame: CGRect, mainScreenHeight: CGFloat,
                           scale: CGFloat) -> CGImage? {
        let size = screenFrame.size
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))

        func local(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX - screenFrame.minX, y: mainScreenHeight - r.maxY - screenFrame.minY,
                   width: r.width, height: r.height)
        }
        // Back to front: the app's windows clear the blur, other apps' windows lying on top of
        // them put it back.
        for entry in stack.reversed() {
            let r = local(entry.bounds)
            guard r.intersects(CGRect(origin: .zero, size: size)) else { continue }
            if entry.isFrontApp {
                ctx.setBlendMode(.clear)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: cutoutCornerRadius,
                                   cornerHeight: cutoutCornerRadius, transform: nil))
                ctx.fillPath()
                ctx.setBlendMode(.normal)
            } else {
                ctx.fill(r)
            }
        }
        return ctx.makeImage()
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
