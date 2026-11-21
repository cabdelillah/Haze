import AppKit

/// A small window that waits for the next key combination and hands it back.
/// ⎋ cancels, ⌫ on its own clears the shortcut.
final class ShortcutRecorder: NSObject, NSWindowDelegate {
    enum Result { case recorded(Shortcut), cleared, cancelled }

    private var panel: NSPanel?
    private var monitor: Any?
    private var completion: ((Result) -> Void)?
    private let hint = NSTextField(labelWithString: "")

    func begin(current: Shortcut?, completion: @escaping (Result) -> Void) {
        finish(.cancelled)   // close any recorder that's already open
        self.completion = completion

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 130),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "Toggle Shortcut"
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.delegate = self

        let title = NSTextField(labelWithString: "Press the new shortcut")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.alignment = .center
        title.frame = NSRect(x: 20, y: 80, width: 280, height: 22)

        hint.stringValue = "Current: \(current?.display ?? "none")"
        hint.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        hint.alignment = .center
        hint.frame = NSRect(x: 20, y: 52, width: 280, height: 20)

        let help = NSTextField(labelWithString: "Use ⌘, ⌥ or ⌃ plus a key.  ⎋ cancels · ⌫ clears")
        help.font = .systemFont(ofSize: 11)
        help.textColor = .secondaryLabelColor
        help.alignment = .center
        help.frame = NSRect(x: 10, y: 18, width: 300, height: 16)

        panel.contentView?.addSubview(title)
        panel.contentView?.addSubview(hint)
        panel.contentView?.addSubview(help)
        panel.center()

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event)
            return nil   // swallow every key while recording
        }

        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func handle(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods.isEmpty && event.keyCode == 53 { finish(.cancelled); return }   // ⎋
        if mods.isEmpty && (event.keyCode == 51 || event.keyCode == 117) { finish(.cleared); return }  // ⌫ ⌦
        guard let shortcut = Shortcut(event: event) else {
            hint.stringValue = "Add ⌘, ⌥ or ⌃"
            NSSound.beep()
            return
        }
        finish(.recorded(shortcut))
    }

    func windowWillClose(_ notification: Notification) { finish(.cancelled) }

    private func finish(_ result: Result) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let done = completion
        completion = nil
        if let panel {
            self.panel = nil
            panel.delegate = nil
            panel.close()
        }
        done?(result)
    }
}
