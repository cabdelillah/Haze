import AppKit
import Carbon.HIToolbox

/// A labelled slider that lives inside an NSMenu.
final class SliderMenuView: NSView {
    private let label = NSTextField(labelWithString: "")
    private let slider = NSSlider()
    private let onChange: (Double) -> Void

    var value: Double {
        get { slider.doubleValue }
        set { slider.doubleValue = newValue }
    }
    var isEnabledControl: Bool {
        get { slider.isEnabled }
        set { slider.isEnabled = newValue; label.textColor = newValue ? .labelColor : .disabledControlTextColor }
    }

    init(title: String, min: Double, max: Double, value: Double, onChange: @escaping (Double) -> Void) {
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 44))
        label.stringValue = title
        label.font = .menuFont(ofSize: 0)
        label.frame = NSRect(x: 20, y: 24, width: 200, height: 16)
        slider.minValue = min
        slider.maxValue = max
        slider.doubleValue = value
        slider.isContinuous = true
        slider.controlSize = .small
        slider.frame = NSRect(x: 18, y: 4, width: 206, height: 18)
        slider.target = self
        slider.action = #selector(changed)
        addSubview(label)
        addSubview(slider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func changed() { onChange(slider.doubleValue) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
app.run()
