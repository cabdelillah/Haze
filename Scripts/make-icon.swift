// Renders Haze's app icon: a crisp window floating over hazy, blurred color.
//
//   swift Scripts/make-icon.swift            -> Resources/AppIcon.icns (+ Resources/AppIcon.png)
//   swift Scripts/make-icon.swift out.png    -> just a 1024 px PNG preview
import AppKit
import CoreImage

let S: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.displayP3)!

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 0xff) / 255, CGFloat((hex >> 8) & 0xff) / 255, CGFloat(hex & 0xff) / 255, a,
    ])!
}

func context(_ size: CGFloat = S) -> CGContext {
    CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

/// Apple-style continuous-corner squircle (superellipse) filling `rect`.
func squircle(_ rect: CGRect, exponent n: CGFloat = 5) -> CGPath {
    let p = CGMutablePath()
    let a = rect.width / 2, b = rect.height / 2, cx = rect.midX, cy = rect.midY
    for i in 0...720 {
        let t = CGFloat(i) / 720 * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
    }
    p.closeSubpath()
    return p
}

func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func linearGradient(_ ctx: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
    let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

// Icon body on Apple's macOS grid: 824 px tile centred in the 1024 canvas, ~22.5% corners.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = roundedRect(tile, 185)

/// Blur a drawing with CoreImage.
func blur(_ image: CGImage, sigma: Double) -> CGImage {
    let out = CIImage(cgImage: image).clampedToExtent()
        .applyingGaussianBlur(sigma: sigma)
        .cropped(to: CGRect(x: 0, y: 0, width: S, height: S))
    return CIContext(options: [.workingColorSpace: space]).createCGImage(out, from: out.extent)!
}

/// A simple window shape: rounded body plus a title bar with three dots.
func drawWindow(_ c: CGContext, _ r: CGRect, body: CGColor, bar: CGColor, dots: Bool) {
    c.saveGState()
    c.addPath(roundedRect(r, 44)); c.clip()
    c.setFillColor(body); c.fill(r)
    c.setFillColor(bar); c.fill(CGRect(x: r.minX, y: r.maxY - 56, width: r.width, height: 56))
    if dots {
        for (i, hex) in [UInt32(0xFF5F57), 0xFEBC2E, 0x28C840].enumerated() {
            c.setFillColor(color(hex, 0.9))
            c.fillEllipse(in: CGRect(x: r.minX + 30 + CGFloat(i) * 32, y: r.maxY - 38, width: 20, height: 20))
        }
    }
    c.restoreGState()
}

// MARK: 1. The "background windows": vivid shapes, then heavily blurred into haze.
let haze: CGImage = {
    let c = context()
    // Deep base so the haze reads as light glowing through glass. Drawn over the whole canvas
    // and clipped only after blurring, so the tile's edge stays crisp.
    linearGradient(c, [color(0x1A1033), color(0x0B1530)], from: CGPoint(x: 0, y: S), to: CGPoint(x: 0, y: 0))

    // Big colour fields: the desktop, heavily diffused.
    let blobs: [(CGRect, UInt32, CGFloat)] = [
        (CGRect(x: 60, y: 520, width: 520, height: 440), 0xFF4F8B, 1.0),   // pink, top left
        (CGRect(x: 470, y: 560, width: 500, height: 420), 0xFF9A3D, 1.0),  // orange, top right
        (CGRect(x: 40, y: 60, width: 500, height: 480), 0x6D4BFF, 1.0),    // violet, bottom left
        (CGRect(x: 500, y: 40, width: 480, height: 500), 0x18C8F0, 1.0),   // cyan, bottom right
        (CGRect(x: 330, y: 330, width: 360, height: 360), 0xB46CFF, 0.85), // lilac, centre
    ]
    for (r, hex, a) in blobs {
        c.addPath(roundedRect(r, 120))
        c.setFillColor(color(hex, a))
        c.fillPath()
    }
    return blur(c.makeImage()!, sigma: 70)
}()

// MARK: 1b. Two other windows, out of focus behind the sharp one.
let ghosts: CGImage = {
    let c = context()
    drawWindow(c, CGRect(x: 150, y: 470, width: 380, height: 300),
               body: color(0xFFFFFF, 0.42), bar: color(0xFFFFFF, 0.55), dots: true)
    drawWindow(c, CGRect(x: 520, y: 220, width: 360, height: 290),
               body: color(0xFFFFFF, 0.36), bar: color(0xFFFFFF, 0.5), dots: true)
    return blur(c.makeImage()!, sigma: 16)
}()

// MARK: 2. Compose the icon.
let ctx = context()

// Soft drop shadow under the tile.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: color(0x000000, 0.45))
ctx.addPath(tilePath)
ctx.setFillColor(color(0x120C26))
ctx.fillPath()
ctx.restoreGState()

// Haze, clipped to the tile.
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
ctx.draw(haze, in: CGRect(x: 0, y: 0, width: S, height: S))
ctx.draw(ghosts, in: CGRect(x: 0, y: 0, width: S, height: S))
// Gentle vignette to deepen the edges.
let vignette = CGGradient(colorsSpace: space,
                          colors: [color(0x000000, 0), color(0x0A0620, 0.35)] as CFArray,
                          locations: [0.6, 1])!
ctx.drawRadialGradient(vignette, startCenter: CGPoint(x: S / 2, y: S / 2), startRadius: 0,
                       endCenter: CGPoint(x: S / 2, y: S / 2), endRadius: 560, options: [])
ctx.restoreGState()

// The focused window: crisp and bright, lifted off the haze by its shadow.
let win = CGRect(x: 272, y: 290, width: 480, height: 390)
let winPath = roundedRect(win, 54)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -26), blur: 60, color: color(0x07041A, 0.55))
ctx.addPath(winPath)
ctx.setFillColor(color(0xFFFFFF))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(winPath); ctx.clip()
linearGradient(ctx, [color(0xFFFFFF), color(0xF1EEFA)], from: CGPoint(x: 0, y: win.maxY), to: CGPoint(x: 0, y: win.minY))

// Title bar with traffic lights.
let barHeight: CGFloat = 70
ctx.setFillColor(color(0xF4F1FB))
ctx.fill(CGRect(x: win.minX, y: win.maxY - barHeight, width: win.width, height: barHeight))
ctx.setFillColor(color(0xE4DFF0))
ctx.fill(CGRect(x: win.minX, y: win.maxY - barHeight - 2, width: win.width, height: 2))
for (i, hex) in [UInt32(0xFF5F57), 0xFEBC2E, 0x28C840].enumerated() {
    let d: CGFloat = 26
    ctx.setFillColor(color(hex))
    ctx.fillEllipse(in: CGRect(x: win.minX + 40 + CGFloat(i) * 40, y: win.maxY - barHeight / 2 - d / 2, width: d, height: d))
}

// Content: a headline bar and a few text lines, in the haze's colours.
let left = win.minX + 44
var y = win.maxY - barHeight - 72
ctx.addPath(roundedRect(CGRect(x: left, y: y, width: 250, height: 30), 15))
ctx.saveGState(); ctx.clip()
linearGradient(ctx, [color(0x7C5CFF), color(0xFF5E8A)], from: CGPoint(x: left, y: 0), to: CGPoint(x: left + 250, y: 0))
ctx.restoreGState()
y -= 58
for w: CGFloat in [400, 360, 384, 250] {
    ctx.addPath(roundedRect(CGRect(x: left, y: y, width: w, height: 20), 10))
    ctx.setFillColor(color(0xD9D3E8))
    ctx.fillPath()
    y -= 44
}
ctx.restoreGState()

// Hairline edge on the window for a glassy finish.
ctx.addPath(roundedRect(win.insetBy(dx: 1, dy: 1), 53))
ctx.setStrokeColor(color(0xFFFFFF, 0.9))
ctx.setLineWidth(2)
ctx.strokePath()

// Tile finish: top sheen and a thin inner highlight, like macOS's glass icons.
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
linearGradient(ctx, [color(0xFFFFFF, 0.16), color(0xFFFFFF, 0)],
               from: CGPoint(x: 0, y: tile.maxY), to: CGPoint(x: 0, y: tile.midY + 60))
ctx.restoreGState()
ctx.addPath(squircle(tile.insetBy(dx: 1.5, dy: 1.5)))
ctx.setStrokeColor(color(0xFFFFFF, 0.22))
ctx.setLineWidth(3)
ctx.strokePath()

let master = ctx.makeImage()!

// MARK: 3. Write PNG(s) and the .icns.
func writePNG(_ image: CGImage, size: Int, to url: URL) {
    let c = context(CGFloat(size))
    c.interpolationQuality = .high
    c.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let args = CommandLine.arguments
if args.count > 1 {
    writePNG(master, size: 1024, to: URL(fileURLWithPath: args[1]))
    print("Wrote \(args[1])")
    exit(0)
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let resources = root.appendingPathComponent("Resources")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
try! FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    writePNG(master, size: base, to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    writePNG(master, size: base * 2, to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
writePNG(master, size: 1024, to: resources.appendingPathComponent("AppIcon.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try! iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
