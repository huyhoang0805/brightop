// Draws the app icon and writes Resources/AppIcon.icns. Run from the repository root:
//   swift scripts/make-icon.swift
import AppKit

/// A sun whose rays are level meters: brightness and monitoring in one mark.
func drawIcon(size: CGFloat) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: size / 1024, y: size / 1024)

    // Apple's icon grid: an 824 pt tile on a 1024 pt canvas.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(srgbRed: 0.09, green: 0.12, blue: 0.22, alpha: 1),
               ending: NSColor(srgbRed: 0.18, green: 0.27, blue: 0.47, alpha: 1))!.draw(in: tile, angle: 90)

    let sun = NSColor(srgbRed: 1.0, green: 0.76, blue: 0.24, alpha: 1)
    let levels: [CGFloat] = [1.0, 0.45, 0.75, 0.3, 0.9, 0.55, 1.0, 0.4, 0.7, 0.35, 0.85, 0.5]
    context.translateBy(x: 512, y: 512)
    for (index, level) in levels.enumerated() {
        context.saveGState()
        context.rotate(by: -CGFloat(index) / CGFloat(levels.count) * 2 * .pi)
        let track = NSRect(x: -23, y: 188, width: 46, height: 140)
        sun.withAlphaComponent(0.2).setFill()
        NSBezierPath(roundedRect: track, xRadius: 23, yRadius: 23).fill()
        sun.setFill()
        let filled = NSRect(x: track.minX, y: track.minY, width: 46, height: max(46, track.height * level))
        NSBezierPath(roundedRect: filled, xRadius: 23, yRadius: 23).fill()
        context.restoreGState()
    }
    sun.setFill()
    NSBezierPath(ovalIn: NSRect(x: -128, y: -128, width: 256, height: 256)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try drawIcon(size: CGFloat(points)).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try drawIcon(size: CGFloat(points * 2)).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
try drawIcon(size: 256).write(to: URL(fileURLWithPath: "docs/icon.png"))
print(iconutil.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
