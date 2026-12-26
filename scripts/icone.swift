import AppKit
// Gera o AppIcon.iconset na pasta informada.
let out = CommandLine.arguments[1]
for (pt, scale) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
    let px = pt * scale, s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSGradient(starting: NSColor(red: 0.95, green: 0.52, blue: 0.20, alpha: 1), ending: NSColor(red: 0.62, green: 0.18, blue: 0.16, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18), angle: -90)
    let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.4, weight: .semibold).applying(.init(paletteColors: [.white]))
    let sym = NSImage(systemSymbolName: "curlybraces", accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
    sym.draw(in: NSRect(x: (s - sym.size.width) / 2, y: (s - sym.size.height) / 2, width: sym.size.width, height: sym.size.height))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
}
