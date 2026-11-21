# Monocle 3.5.1 — teardown notes

Static analysis of `Monocle-3-5-1.dmg`. The app was never run. Source code isn't public: Monocle is a closed-source, paid app by Dominik Kandravý (heyiam.dk).

## What it is
A menu-bar-only focus app (`LSUIElement`). It blurs, tints, desaturates and adds grain to everything except the active window, "noise-cancelling for your screen".

## Bundle
| | |
|---|---|
| Bundle ID | `dk.heyiam.monocle`, version 3.5.1 (build 17) |
| Binary | Universal (arm64 + x86_64), 2.4 MB, Swift + SwiftUI, stripped |
| Toolchain | Xcode 26.4 (17E202), macOS 26.4 SDK, min macOS 14.6 |
| Frameworks | Sparkle 2.9.1 is the only third-party one. Everything else is Apple: AppKit, SwiftUI, Combine, QuartzCore, Carbon, ServiceManagement, UserNotifications, Security |
| Resources | `Assets.car`, `monocle-icon.icns`, `default.metallib` (7 KB, a single `grainShader`) |
| Signing | Developer ID (team Y92YDG7RBQ), hardened runtime, notarized and stapled |

## Architecture (Swift classes in the binary)
- **Core:** `AppDelegate` → `AppOrchestrator` (central coordinator) → `SettingsManager` (UserDefaults + Combine).
- **Window tracking:** `WindowPoller` polls `CGWindowListCopyWindowInfo` (bounds, layer, owner PID, window number) on a timer. `CurrentAppTracker` listens to `NSWorkspaceDidActivateApplication`. The binary doesn't import the Accessibility (AX) API, so the app reads window geometry without AX permission.
- **Overlay:** `ScreenOverlayManager` (one per display) → `OverlayController` → `MonocleBackdropView` / `BackdropBlurView` / `UnderlayView`.
  - The blur uses the private `CABackdropLayer` with `CAFilter` `gaussianBlur` and `colorSaturate` (monochrome). This matches the developer's public remark about "hacking NSVisualEffectView".
  - Tint is a colored layer. Grain is a Metal fragment shader. The "Ambient" mode draws a radial gradient with `CGContextDrawRadialGradient`.
  - The overlay window gets the private `shouldAutoFlattenLayerTree = false` and a private `CGSSetWindowTags` call on the main window-server connection. My guess is that this keeps it on every Space and out of Mission Control.
- **System integration:** `StageManagerObserver` (reads `com.apple.WindowManager`), `SeparateSpacesObserver` (`com.apple.spaces`), and `SystemUIManager`, which auto-hides the Dock and menu bar through AppleScript to System Events.
- **Input:** `HotKeyManager` uses the Carbon `RegisterEventHotKey` API. `ShakeGestureRecognizer` (shake the cursor to toggle, hold a modifier and shake to peek). `CornerPeekDetector`. `DragDetector` (drag-and-drop through the blur).
- **Other:** `AppGroupsManager` (apps that share focus), `ExcludedAppsManager`, `LaunchAtLoginManager` (`SMAppService`), `UpdateManager` (Sparkle), `LicenseManager` + `KeychainWrapper`, `ResetManager`.

## Features (from UI strings)
Deep (fullscreen) and Ambient (gradient) focus modes · blur radius · monochrome · tint (presets or custom hex) · grain · per-screen or global display mode · app-wide focus (all windows of the active app) · app groups · excluded apps · Stage Manager thumbnail blur · auto-hide Dock and menu bar while focused · shake / hold-and-shake peek · hotkeys · launch at login.

### URL scheme automation (`monocle://`)
`toggle` `on` `off` · `mode/{toggle,ambient,deep}` · `blur/0-100` · `grayscale/{on,off,toggle,0-100}` · `tint/opacity/N` · `tint/color/{preset|RRGGBB}` · `grain/N` · `display/{perScreen,global}` · `reveal-all/{on,off,toggle}` · `ignore[/bundleid]` `unignore[/bundleid]` `ignore/toggle` · `settings` · `check-updates` · `quit`

## Sandbox & entitlements
App Sandbox **on**, with many temporary exceptions: Apple Events to Finder and System Events, mach-lookup to `com.apple.windowserver.*` (needed for the private CA and CGS calls), read access to the Dock, Spaces and WindowManager preferences, writes to `~/Library/LaunchAgents/`, `window-management`, `allow-unsigned-executable-memory`, `disable-library-validation`, and outgoing network.

## Network
- **Updates:** Sparkle feed `https://files.heyiam.dk/updates/monocle/appcast.xml`, checked every 12 h. EdDSA-signed. `SUEnableSystemProfiling = true`, so anonymous system info is sent with each check.
- **Licensing:** Gumroad. A form POST to `api.gumroad.com/v2/licenses/verify` (`product_id`, `license_key`, `increment_uses_count`), with `decrement_uses_count` for deactivation. The key is kept in the Keychain. There's a 7-day trial (`trialTimer`).
- No analytics or crash-reporting SDKs were found.

## Deep dive: the blur overlay

Decoded from the arm64 disassembly, with selector names resolved from `__objc_stubs`.

### 1. Finding the active window (`WindowPoller`)
- `CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0)` runs on a **0.1 s** repeating `NSTimer`.
- For each window it reads `kCGWindowOwnerName`, `kCGWindowLayer`, `kCGWindowNumber`, `kCGWindowBounds` (X/Y/Width/Height), `kCGWindowName` and `kCGWindowOwnerPID`.
- Filters: the window must be at least **50 × 50 pt**, it skips its own "Monocle" windows, and there are special cases for windows owned by **"Adobe"** and **"Raycast"** apps. The pick is the front-most window whose PID matches the frontmost app.
- `lastSignature`, `lastFrame`, `stableFrameCount` and `firedStableConfirmation` act as a debounce. The overlay only re-orders once the frame has been the same for several polls, so it doesn't jitter while you drag a window.
- One-shot timers of 0.3 s, 0.6 s and 2 s handle dwell, fades and Stage Manager settling.

### 2. Placing the overlay: no cutout needed
```swift
let w = NSWindow(contentRect: screen.frame, styleMask: [],      // borderless
                 backing: .buffered, defer: true, screen: screen)
w.hasShadow = false
w.ignoresMouseEvents = true
w.isReleasedWhenClosed = false
w.collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]   // 0x248
w.level = NSWindow.Level(Int(CGWindowLevelForKey(.normalWindow)))    // key 4
w.contentView = NSHostingView(rootView: OverlayView())               // SwiftUI
w.orderWindow(.below, relativeTo: focusedCGWindowNumber)             // ← the trick
```
The overlay sits at the **same level as normal app windows** and is ordered **directly below the focused window**, even though that window belongs to another process. Everything behind it gets blurred, and the focused window stays sharp because it's on top. No masks or rectangles are needed. The ordering is redone whenever the poller sees a new focused window. In some states it uses `.above` or `orderFront` instead (likely Deep or fullscreen mode).

Right after ordering, the window gets:
- `contentView.layer.setValue(false, forKey: "shouldAutoFlattenLayerTree")` (private)
- `CGSSetWindowTags(CGSMainConnectionID(), windowNumber, &tags, 64)` with **bit 48** set. What this bit does isn't documented. It's probably for Spaces or Exposé behaviour.

### 3. The blur layer (`MonocleBackdropView`)
```swift
let backdrop = CABackdropLayer()                      // private QuartzCore class
backdrop.scale = radius > 0 ? 0.25 : 1.0              // renders at ¼ resolution: big GPU saving
backdrop.bleedAmount = 10
backdrop.disablesOccludedBackdropBlurs = true
backdrop.allowsSubstituteColor = true
backdrop.windowServerAware = true                     // samples pixels from OTHER apps' windows
backdrop.allowsInPlaceFiltering = false
backdrop.allowsGroupBlending = true
backdrop.ignoresOffscreenGroups = true

let blur = CAFilter(type: kCAFilterGaussianBlur)!;  blur.name = "gaussianBlur"
blur.setValue(true, forKey: "inputNormalizeEdges")
blur.setValue(50.0, forKey: "inputRadius")
let sat  = CAFilter(type: kCAFilterColorSaturate)!; sat.name = "colorSaturate"
sat.setValue(1.0, forKey: "inputAmount")              // 0 = full monochrome
backdrop.filters = [blur, sat]
```
Live updates call `setValue(_, forKeyPath: "filters.gaussianBlur.inputRadius")` and `"filters.colorSaturate.inputAmount"` inside a `CATransaction` with ease-in-ease-out timing. `windowServerAware` is what lets the layer blur other apps' content. It's also why the sandbox needs the `com.apple.windowserver.*` mach-lookup exceptions.

### 4. Layers on top of the blur
- **Tint:** a coloured layer with adjustable opacity.
- **Grain:** `default.metallib` holds a single `[[stitchable]] half4 grainShader(float2 position, half4 color, float intensity)`. That's a SwiftUI `.colorEffect(ShaderLibrary.grainShader(...))` shader, which builds noise from a hash of integer pixel positions.
- **Radial mask:** a gradient drawn into a `CGBitmapContext` with `CGContextDrawRadialGradient` is set as the overlay layer's `mask`, centred using `NSEvent.mouseLocation`. This is probably the shake-to-peek / corner-peek "spotlight" or the Ambient vignette (my inference).
- Fades use `NSAnimationContext.runAnimationGroup` on `alphaValue` with ease-in timing.

### Public-API recipe (no private calls)
Use the same window placement trick, but replace `CABackdropLayer` with an `NSVisualEffectView` (`.behindWindow` blending, `.fullScreenUI` material). Blur strength is then fixed, and you can't do monochrome. Monocle uses the private layer specifically to get the adjustable radius, ¼-scale rendering and saturation control.

## Takeaways if you want to build something similar
1. Track the frontmost window with `CGWindowListCopyWindowInfo` polling plus workspace notifications. This avoids asking for AX permission.
2. Put one borderless, click-through `NSWindow` on each screen at normal window level, and `orderWindow(.below, relativeTo:)` the focused window's number. You don't need a cutout.
3. For real live blur of other apps you need `CABackdropLayer` (private). The public `NSVisualEffectView` is the safer fallback, but its blur strength can't be changed.
4. Sparkle + Gumroad covers distribution outside the App Store.
