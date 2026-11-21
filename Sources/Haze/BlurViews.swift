import AppKit
import QuartzCore

/// Anything that can blur what's behind the overlay window.
protocol BlurSurface: NSView {
    var supportsRadius: Bool { get }
    var supportsMonochrome: Bool { get }
    func apply(radius: Double, monochrome: Double, animated: Bool)
}

// MARK: - Private engine (CABackdropLayer)

/// Live, adjustable blur of other apps' windows using the private `CABackdropLayer` + `CAFilter`.
/// The same approach Monocle uses. Private API: fine for a personal tool, rejected by the App Store,
/// and may break in a future macOS release.
final class BackdropBlurView: NSView, BlurSurface {
    let supportsRadius = true
    let supportsMonochrome = true

    private let backdrop: CALayer

    /// Returns nil when the private classes aren't available on this macOS.
    init?(frame: NSRect, radius: Double, monochrome: Double) {
        guard let layerClass = NSClassFromString("CABackdropLayer") as? CALayer.Type,
              let blur = Self.makeFilter("gaussianBlur"),
              let saturate = Self.makeFilter("colorSaturate")
        else { return nil }

        backdrop = layerClass.init()
        super.init(frame: frame)

        blur.setValue("gaussianBlur", forKey: "name")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        blur.setValue(radius, forKey: "inputRadius")
        saturate.setValue("colorSaturate", forKey: "name")
        saturate.setValue(1.0 - monochrome, forKey: "inputAmount")

        // Same settings Monocle ships with.
        backdrop.setValue(radius > 0 ? 0.25 : 1.0, forKey: "scale") // render at 1/4 resolution
        backdrop.setValue(10.0, forKey: "bleedAmount")
        backdrop.setValue(true, forKey: "windowServerAware")       // sample other apps' windows
        backdrop.setValue(true, forKey: "disablesOccludedBackdropBlurs")
        backdrop.setValue(true, forKey: "allowsSubstituteColor")
        backdrop.setValue(false, forKey: "allowsInPlaceFiltering")
        backdrop.setValue(true, forKey: "allowsGroupBlending")
        backdrop.setValue(true, forKey: "ignoresOffscreenGroups")
        backdrop.filters = [blur, saturate]

        wantsLayer = true
        layer?.addSublayer(backdrop)
        backdrop.frame = bounds
        backdrop.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func apply(radius: Double, monochrome: Double, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.25)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        backdrop.setValue(radius, forKeyPath: "filters.gaussianBlur.inputRadius")
        backdrop.setValue(1.0 - monochrome, forKeyPath: "filters.colorSaturate.inputAmount")
        backdrop.setValue(radius > 0 ? 0.25 : 1.0, forKey: "scale")
        CATransaction.commit()
    }

    private static func makeFilter(_ type: String) -> NSObject? {
        guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
        let sel = NSSelectorFromString("filterWithType:")
        guard cls.responds(to: sel) else { return nil }
        return cls.perform(sel, with: type)?.takeUnretainedValue() as? NSObject
    }
}

// MARK: - Public engine (NSVisualEffectView)

/// App Store-safe fallback. Blur strength is fixed by the material and there's no monochrome.
final class VisualEffectBlurView: NSVisualEffectView, BlurSurface {
    let supportsRadius = false
    let supportsMonochrome = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .fullScreenUI
        blendingMode = .behindWindow
        state = .active
        isEmphasized = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func apply(radius: Double, monochrome: Double, animated: Bool) {
        // Radius 0 means "no blur": hide the effect view so only the tint remains.
        animator().alphaValue = radius > 0 ? 1 : 0
    }
}
