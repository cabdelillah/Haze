<p align="center"><img src="Resources/AppIcon.png" width="160" alt="Haze icon"></p>

# Haze

A macOS menu-bar app that blurs everything except the window you're working in.

Haze sits behind your focused window and blurs, dims or desaturates the rest of the screen. Switch apps and the blur follows. Clicks pass straight through it, so you can still click any blurred window to bring it forward.

## Features

- **Live blur** behind the focused window, on every display
- **App-wide focus** (on by default): every window of the app you're using stays sharp, even when another app's window sits between them. Turn it off with **Keep All App Windows Sharp** in the menu to keep only the top window sharp.
- **Peek**: hold **⌃⌥** (Control-Option) on its own and the blur fades away until you let go. Pick other keys, or turn it off, under **Peek** in the menu. Holding the keys as part of a shortcut (⌃⌥ plus another key) doesn't trigger it.
- **Blur, Monochrome and Dim** sliders in the menu
- **Global shortcut** to toggle the blur (default **⌥⌘B**). Change it from the menu.
- **Excluded apps**: the blur hides while one of these apps is in front
- **Open at Login**
- Two blur engines:
  - **Backdrop** (default): adjustable radius and monochrome. Uses private macOS APIs.
  - **Visual Effect**: public APIs only, with a fixed blur strength and no monochrome
- Needs no Accessibility, Screen Recording or Input Monitoring permission

## Install

1. Download `Haze-<version>.dmg` from [Releases](../../releases).
2. Open it and drag **Haze** into **Applications**.
3. The first time, open it from Terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Haze.app && open /Applications/Haze.app
   ```

   Haze is ad-hoc signed and not notarized, so macOS blocks the first launch of a downloaded copy. This command removes the download flag. You can also use **System Settings → Privacy & Security → Open Anyway**.

Haze runs only in the menu bar (the half-filled circle). It has no Dock icon.

## Build from source

Requires macOS 14 or later and Xcode (Swift 5.10 or later).

```bash
./build-app.sh            # builds Haze.app here
./build-app.sh --install  # builds, copies to /Applications, relaunches
./build-app.sh --dmg      # builds dist/Haze-<version>.dmg
```

The version number is set at the top of `build-app.sh`.

```bash
swift test                      # unit tests
swift Scripts/make-icon.swift   # regenerates Resources/AppIcon.icns and AppIcon.png
```

## How it works

| File | What it does |
|---|---|
| `WindowPoller.swift` | Reads the on-screen window list (4×/s when idle, 10×/s after clicks and app switches, 30×/s while app-wide cutouts move) and finds the front app's top window |
| `Overlay.swift` | One borderless, click-through window per display, ordered directly **below** the focused window, which simply sits on top of the blur. For app-wide focus, a layer mask cuts holes where the app's other windows show, painted back to front so other apps' windows lying on top of them stay blurred. |
| `BlurViews.swift` | The two blur engines: `CABackdropLayer` with Gaussian-blur and saturation filters, or `NSVisualEffectView` |
| `WindowServer.swift` | Private window-server tweaks the backdrop engine needs |
| `AppDelegate.swift` | Menu, settings, excluded apps, app-launch handling |
| `HotKey.swift`, `ShortcutRecorder.swift` | Global shortcut using Carbon `RegisterEventHotKey` |
| `Peek.swift` | Reads which keys are down 20 times a second (`CGEventSource.flagsState`/`keyState`, which need no permission) and lifts the blur while the peek keys are held alone |
| `LoginItem.swift` | Open at Login using `SMAppService` |

## Behaviour in special cases

- **Launching an app:** the blur stays put while the app opens its first window, then moves under it.
- **Clicking the desktop:** nothing is focused, so the blur hides until you pick a window.
- **Full-screen apps:** a full-screen app gets its own Space with no blur, and the blur comes back when you leave it.
- **Mission Control:** Haze stays out of it, so the window thumbnails aren't blurred.
- **Sleep, lock and display changes:** the overlays are rebuilt once things settle.

## Performance

Measured on an Apple silicon MacBook (CPU use of the Haze process):

| Situation | CPU |
|---|---|
| Idle | ~0.15% (window list read 4×/s) |
| While you click around and switch apps | ~0.4% (10×/s for 2 s after each click or switch) |
| Dragging a window with app-wide focus holes | ~2% (30×/s, holes drawn as a vector mask) |

Each read of the window list costs about 0.36 ms; that's what the polling rates trade against.

## Caveats

- The default blur engine relies on undocumented macOS APIs. A future macOS release could break it; if that happens, switch to **Blur Engine → Visual Effect** in the menu.
- Because of those private APIs, Haze can't be distributed through the Mac App Store.
- Multi-display setups haven't been tested yet. With several displays, the screens without the focused window are blurred completely.
