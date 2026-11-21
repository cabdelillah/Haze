# Haze

A macOS menu-bar app that blurs everything except the window you're working in.

Haze sits behind your focused window and blurs, dims or desaturates the rest of the screen. Switch apps and the blur follows. Clicks pass straight through it, so you can still click any blurred window to bring it forward.

## Features

- **Live blur** behind the focused window, on every display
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

## How it works

| File | What it does |
|---|---|
| `WindowPoller.swift` | Reads the on-screen window list every 0.1 s and finds the frontmost app's top window |
| `Overlay.swift` | One borderless, click-through window per display, ordered directly **below** the focused window. There's no cutout: the focused window simply sits on top of the blur. |
| `BlurViews.swift` | The two blur engines: `CABackdropLayer` with Gaussian-blur and saturation filters, or `NSVisualEffectView` |
| `WindowServer.swift` | Private window-server tweaks the backdrop engine needs |
| `AppDelegate.swift` | Menu, settings, excluded apps, app-launch handling |
| `HotKey.swift`, `ShortcutRecorder.swift` | Global shortcut using Carbon `RegisterEventHotKey` |
| `LoginItem.swift` | Open at Login using `SMAppService` |

## Caveats

- The default blur engine relies on undocumented macOS APIs. A future macOS release could break it; if that happens, switch to **Blur Engine → Visual Effect** in the menu.
- Because of those private APIs, Haze can't be distributed through the Mac App Store.
- Full-screen apps and multi-display setups haven't been tested much yet.
