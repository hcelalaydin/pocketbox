// Renders the Pocketbox app icon (1024x1024 PNG). Run: swift scripts/make-icon.swift <out.png>
import AppKit
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let rect = NSRect(x: 0, y: 0, width: size, height: size)
NSGradient(colors: [NSColor(srgbRed: 0.07, green: 0.09, blue: 0.13, alpha: 1), NSColor(srgbRed: 0.03, green: 0.20, blue: 0.20, alpha: 1)])!.draw(in: rect, angle: -60)
// The "box": a rounded square outline with a lid line.
let box = NSBezierPath(roundedRect: NSRect(x: 212, y: 230, width: 600, height: 520), xRadius: 70, yRadius: 70)
box.lineWidth = 34
NSColor(srgbRed: 0.20, green: 0.83, blue: 0.46, alpha: 1).setStroke()
box.stroke()
let lid = NSBezierPath()
lid.move(to: NSPoint(x: 212, y: 640)); lid.line(to: NSPoint(x: 812, y: 640))
lid.lineWidth = 34
lid.stroke()
// Prompt glyph inside the box.
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 250, weight: .heavy),
    .foregroundColor: NSColor.white,
]
NSAttributedString(string: ">_", attributes: attrs).draw(at: NSPoint(x: 300, y: 285))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
