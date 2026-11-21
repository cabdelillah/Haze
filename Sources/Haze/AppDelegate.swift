import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings.shared
    private let poller = WindowPoller()
    private let peek = PeekDetector()
    private var overlays: OverlayManager!
    private var statusItem: NSStatusItem!
    private var observers: [NSObjectProtocol] = []
    private var mouseMonitor: Any?
    private var toggleHotKey: HotKey?
    private let recorder = ShortcutRecorder()
    private var isRecordingShortcut = false

    /// The last app the user was in other than Haze. Opening Haze's menu doesn't change it,
    /// so "Exclude <app>" refers to the app you were just using.
    private var lastOtherApp: NSRunningApplication?

    private var enabledItem: NSMenuItem!
    private var appWideItem: NSMenuItem!
    private var shortcutItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var excludedMenu: NSMenu!
    private var engineItems: [BlurEngine: NSMenuItem] = [:]
    private var peekItems: [PeekKey: NSMenuItem] = [:]
    private var radiusSlider: SliderMenuView!
    private var monoSlider: SliderMenuView!
    private var tintSlider: SliderMenuView!

    private static let privateEngineAvailable =
        NSClassFromString("CABackdropLayer") != nil && NSClassFromString("CAFilter") != nil

    func applicationDidFinishLaunching(_ note: Notification) {
        overlays = OverlayManager(settings: settings)
        rememberFrontmostApp(NSWorkspace.shared.frontmostApplication)
        buildStatusItem()

        poller.appWide = settings.appWideFocus
        poller.onChange = { [weak self] _ in self?.refreshFocus() }
        settings.onChange = { [weak self] in self?.settingsChanged() }

        let ws = NSWorkspace.shared.notificationCenter
        let nc = NotificationCenter.default
        observers = [
            // React instantly to app switches instead of waiting for the next poll.
            ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.rememberFrontmostApp(app)
                self?.poller.setFrontApp(app)
                self?.poller.nudge()
                self?.poller.poll()
            },
            ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.poller.nudge()
                self?.poller.poll()
                self?.refreshFocus(force: true)
            },
            nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.overlays.rebuild()
                self?.refreshFocus(force: true)
            },
        ]
        // After sleep, display sleep or a lock/user switch, displays can come back rearranged
        // or with stale window-server state. Rebuild the overlays once things settle.
        for name in [NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleRecovery()
            })
        }

        // Clicks and drags usually mean windows are about to change, so poll quickly for a bit.
        // Watching mouse events (unlike key events) needs no permission.
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged]
        ) { [weak self] _ in self?.poller.nudge() }

        peek.key = settings.peekKey
        peek.onChange = { [weak self] peeking in self?.overlays.setPeeking(peeking) }
        peek.start()

        registerHotKey()
        poller.start()
        refreshMenu()
    }

    // MARK: Focus

    /// When an app was activated, for the launch grace period below.
    private var lastActivation = Date.distantPast
    private var recheckWork: DispatchWorkItem?
    /// An app launched from the Dock becomes active before its window exists. Keep the blur
    /// where it is for this long instead of fading it out and back in.
    private static let launchGrace: TimeInterval = 3
    /// Longer wait for apps that are still starting up (Xcode, Android Studio, ...).
    private static let maxLaunchWait: TimeInterval = 15

    /// Stack the blur under the focused window, unless its app is excluded.
    private func refreshFocus(force: Bool = false) {
        recheckWork?.cancel()
        recheckWork = nil
        guard let window = poller.current else {
            if shouldWaitForWindow() {
                // Leave the blur as it is; the poller reorders it as soon as the window shows up.
                let work = DispatchWorkItem { [weak self] in self?.refreshFocus() }
                recheckWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
            } else {
                overlays.focus(on: nil)
            }
            return
        }
        // The focused window always belongs to the front app, whose bundle ID is already cached.
        let bundleID = window.pid == poller.frontPID
            ? poller.frontBundleID
            : NSRunningApplication(processIdentifier: window.pid)?.bundleIdentifier
        // Something got between the focused window and the blur: put the blur back under it.
        let displaced = window.windowBelow.map { !overlays.owns(windowNumber: $0) } ?? true
        overlays.focus(on: settings.isExcluded(bundleID) ? nil : window, force: force || displaced)
    }

    private var recoveryWork: DispatchWorkItem?

    /// Rebuild the overlays a moment after wake/unlock (several notifications can arrive at once).
    private func scheduleRecovery() {
        recoveryWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.overlays.rebuild()
            self.poller.setFrontApp(NSWorkspace.shared.frontmostApplication)
            self.poller.nudge()
            self.poller.poll()
            self.refreshFocus(force: true)
        }
        recoveryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// True while the front app has just been activated (or is still launching) and may not
    /// have opened its window yet.
    private func shouldWaitForWindow() -> Bool {
        guard settings.enabled else { return false }
        // Finder with no usable window means the desktop was clicked: drop the blur right away.
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" { return false }
        let elapsed = Date().timeIntervalSince(lastActivation)
        if elapsed < Self.launchGrace { return true }
        if elapsed < Self.maxLaunchWait,
           let app = NSWorkspace.shared.frontmostApplication, !app.isFinishedLaunching {
            return true
        }
        return false
    }

    private func rememberFrontmostApp(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastOtherApp = app
        lastActivation = Date()
    }

    private func settingsChanged() {
        overlays.applyStyle(animated: false)   // sliders fire continuously; animating each tick lags
        if poller.appWide != settings.appWideFocus {
            poller.appWide = settings.appWideFocus
            poller.poll()
        }
        if peek.key != settings.peekKey { peek.key = settings.peekKey }
        refreshFocus()
        refreshMenu()
    }

    // MARK: Shortcut

    private func registerHotKey() {
        toggleHotKey = nil   // unregister the old one first
        guard !isRecordingShortcut, let s = settings.shortcut else { return }
        toggleHotKey = HotKey(keyCode: s.keyCode, modifiers: s.modifiers) { [weak self] in
            self?.toggleEnabled()
        }
        if toggleHotKey == nil {
            NSLog("Haze: \(s.display) is already taken by another app; global toggle disabled")
        }
    }

    @objc private func recordShortcut() {
        isRecordingShortcut = true
        registerHotKey()   // releases the current shortcut so it can be pressed while recording
        let previous = settings.shortcut
        recorder.begin(current: previous) { [weak self] result in
            guard let self else { return }
            self.isRecordingShortcut = false
            switch result {
            case .recorded(let s): self.settings.shortcut = s
            case .cleared: self.settings.shortcut = nil
            case .cancelled: break
            }
            self.registerHotKey()
            if case .recorded(let s) = result, self.toggleHotKey == nil {
                self.settings.shortcut = previous
                self.registerHotKey()
                self.alert("\(s.display) is already used by another app.",
                           "Haze kept \(previous?.display ?? "no shortcut"). Try a different combination.")
            }
            self.refreshMenu()
            self.returnToPreviousApp()
        }
    }

    /// Haze activates itself to show a window; hand focus back afterwards.
    private func returnToPreviousApp() {
        lastOtherApp?.activate()
    }

    // MARK: Menu bar

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self

        enabledItem = item("Blur Background", #selector(toggleEnabled))
        menu.addItem(enabledItem)
        appWideItem = item("Keep All App Windows Sharp", #selector(toggleAppWide))
        appWideItem.toolTip = "On: every window of the app you're using stays sharp. Off: only its top window."
        menu.addItem(appWideItem)
        menu.addItem(.separator())

        radiusSlider = SliderMenuView(title: "Blur", min: 0, max: 100, value: settings.radius) { [weak self] v in
            self?.settings.radius = v
        }
        monoSlider = SliderMenuView(title: "Monochrome", min: 0, max: 1, value: settings.monochrome) { [weak self] v in
            self?.settings.monochrome = v
        }
        tintSlider = SliderMenuView(title: "Dim", min: 0, max: 0.8, value: settings.tintOpacity) { [weak self] v in
            self?.settings.tintOpacity = v
        }
        for view in [radiusSlider!, monoSlider!, tintSlider!] {
            let i = NSMenuItem()
            i.view = view
            menu.addItem(i)
        }
        menu.addItem(.separator())

        excludedMenu = NSMenu()
        let excludedParent = NSMenuItem(title: "Excluded Apps", action: nil, keyEquivalent: "")
        excludedParent.submenu = excludedMenu
        menu.addItem(excludedParent)

        let engineMenu = NSMenu()
        for engine in BlurEngine.allCases {
            let i = item(engine.title, #selector(selectEngine(_:)))
            i.representedObject = engine.rawValue
            engineMenu.addItem(i)
            engineItems[engine] = i
        }
        let engineParent = NSMenuItem(title: "Blur Engine", action: nil, keyEquivalent: "")
        engineParent.submenu = engineMenu

        let peekMenu = NSMenu()
        let peekHint = NSMenuItem(title: "Hold these keys on their own to see through the blur",
                                  action: nil, keyEquivalent: "")
        peekHint.isEnabled = false
        peekMenu.addItem(peekHint)
        peekMenu.addItem(.separator())
        for key in PeekKey.allCases {
            let i = item(key.title, #selector(selectPeekKey(_:)))
            i.representedObject = key.rawValue
            peekMenu.addItem(i)
            peekItems[key] = i
        }
        let peekParent = NSMenuItem(title: "Peek", action: nil, keyEquivalent: "")
        peekParent.submenu = peekMenu
        menu.addItem(peekParent)
        menu.addItem(engineParent)
        menu.addItem(.separator())

        shortcutItem = item("Toggle Shortcut…", #selector(recordShortcut))
        menu.addItem(shortcutItem)
        loginItem = item("Open at Login", #selector(toggleLoginItem))
        menu.addItem(loginItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Haze", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    private func refreshMenu() {
        let shortcut = settings.shortcut
        enabledItem.state = settings.enabled ? .on : .off
        appWideItem.state = settings.appWideFocus ? .on : .off
        // Show the shortcut next to the toggle when it's a plain character.
        if let s = shortcut, toggleHotKey != nil, s.key.count == 1 {
            enabledItem.keyEquivalent = s.key.lowercased()
            enabledItem.keyEquivalentModifierMask = s.modifiers
        } else {
            enabledItem.keyEquivalent = ""
        }

        if let s = shortcut {
            shortcutItem.title = toggleHotKey == nil && !isRecordingShortcut
                ? "Toggle Shortcut: \(s.display) (taken by another app)…"
                : "Toggle Shortcut: \(s.display)…"
        } else {
            shortcutItem.title = "Toggle Shortcut: None…"
        }

        loginItem.state = LoginItem.isEnabled ? .on : (LoginItem.needsApproval ? .mixed : .off)
        loginItem.toolTip = LoginItem.needsApproval
            ? "Waiting for approval in System Settings → General → Login Items." : nil

        let privateActive = overlays.activeEngineIsPrivate
        for (engine, i) in engineItems { i.state = engine == settings.engine ? .on : .off }
        for (key, i) in peekItems { i.state = key == settings.peekKey ? .on : .off }
        engineItems[.backdrop]?.isEnabled = Self.privateEngineAvailable
        monoSlider.isEnabledControl = privateActive   // the public engine can't desaturate
        radiusSlider.value = settings.radius
        monoSlider.value = settings.monochrome
        tintSlider.value = settings.tintOpacity

        let symbol = settings.enabled ? "circle.lefthalf.filled" : "circle.dashed"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Haze")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    private func rebuildExcludedMenu() {
        excludedMenu.removeAllItems()

        if let app = lastOtherApp, let id = app.bundleIdentifier {
            let name = app.localizedName ?? id
            let toggle = item("Exclude \(name)", #selector(toggleExcludedApp(_:)))
            toggle.representedObject = id
            toggle.state = settings.isExcluded(id) ? .on : .off
            toggle.image = app.icon.map(Self.menuIcon)
            excludedMenu.addItem(toggle)
            excludedMenu.addItem(.separator())
        }

        let ids = settings.excludedBundleIDs
        if ids.isEmpty {
            let none = NSMenuItem(title: "No excluded apps", action: nil, keyEquivalent: "")
            none.isEnabled = false
            excludedMenu.addItem(none)
        } else {
            let header = NSMenuItem(title: "Click an app to include it again", action: nil, keyEquivalent: "")
            header.isEnabled = false
            excludedMenu.addItem(header)
            for id in ids.sorted(by: { Self.appName(for: $0).localizedCaseInsensitiveCompare(Self.appName(for: $1)) == .orderedAscending }) {
                let i = item(Self.appName(for: id), #selector(toggleExcludedApp(_:)))
                i.representedObject = id
                i.state = .on
                i.image = Self.appIcon(for: id)
                excludedMenu.addItem(i)
            }
        }

        excludedMenu.addItem(.separator())
        excludedMenu.addItem(item("Add App…", #selector(addExcludedApp)))
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
        rebuildExcludedMenu()
    }

    // MARK: Actions

    @objc private func toggleEnabled() { settings.enabled.toggle() }

    @objc private func toggleAppWide() { settings.appWideFocus.toggle() }

    @objc private func selectPeekKey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let key = PeekKey(rawValue: raw) else { return }
        settings.peekKey = key
    }

    @objc private func selectEngine(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let e = BlurEngine(rawValue: raw) else { return }
        settings.engine = e
    }

    @objc private func toggleLoginItem() {
        LoginItem.set(!LoginItem.isEnabled)
        refreshMenu()
    }

    @objc private func toggleExcludedApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var ids = settings.excludedBundleIDs
        if let index = ids.firstIndex(of: id) { ids.remove(at: index) } else { ids.append(id) }
        settings.excludedBundleIDs = ids
    }

    @objc private func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose Apps to Exclude"
        panel.prompt = "Exclude"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        defer { returnToPreviousApp() }
        guard panel.runModal() == .OK else { return }

        var ids = settings.excludedBundleIDs
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier, !ids.contains(id) else { continue }
            ids.append(id)
        }
        settings.excludedBundleIDs = ids
    }

    // MARK: Helpers

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    private func alert(_ message: String, _ info: String) {
        let a = NSAlert()
        a.messageText = message
        a.informativeText = info
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    private static func appURL(for bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    private static func appName(for bundleID: String) -> String {
        guard let url = appURL(for: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private static func appIcon(for bundleID: String) -> NSImage? {
        guard let url = appURL(for: bundleID) else { return nil }
        return menuIcon(NSWorkspace.shared.icon(forFile: url.path))
    }

    private static func menuIcon(_ image: NSImage) -> NSImage {
        let copy = image.copy() as! NSImage
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}
