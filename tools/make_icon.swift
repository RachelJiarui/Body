// Renders the 1024x1024 app icon. Usage: swift tools/make_icon.swift <out.png>
// Then drop the alpha channel (App Store requirement): sips -s format jpeg out.png --out t.jpg && sips -s format png t.jpg --out out.png
import AppKit

let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let rect = NSRect(x: 0, y: 0, width: size, height: size)
// Palette: fern #3E9F6B, pistachio #A3CC6E, mint #E4F2E7.
NSGradient(starting: NSColor(srgbRed: 0.42, green: 0.71, blue: 0.47, alpha: 1),
           ending: NSColor(srgbRed: 0.243, green: 0.624, blue: 0.420, alpha: 1))!.draw(in: rect, angle: -90)
let config = NSImage.SymbolConfiguration(pointSize: 520, weight: .medium)
    .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(srgbRed: 0.894, green: 0.949, blue: 0.906, alpha: 1)]))
if let sym = NSImage(systemSymbolName: "fork.knife", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
    let s = sym.size
    sym.draw(in: NSRect(x: (CGFloat(size) - s.width) / 2, y: (CGFloat(size) - s.height) / 2, width: s.width, height: s.height))
}
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
