// Draws the 1024x1024 app icon: a steward's brass key on deep green. Usage: swift scripts/make-icon.swift <out.png>
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
    // macOS icon grid: an 824-point rounded square on a 1024 canvas
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24
    shadow.shadowOffset = NSSize(width: 0, height: -10)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [
        NSColor(red: 0.16, green: 0.42, blue: 0.36, alpha: 1),
        NSColor(red: 0.07, green: 0.24, blue: 0.22, alpha: 1),
    ])!.draw(in: shape, angle: -90)

    // The key lies diagonally, bow at the upper left, bit at the lower right.
    NSGraphicsContext.saveGraphicsState()
    let transform = NSAffineTransform()
    transform.translateX(by: 512, yBy: 512)
    transform.rotate(byDegrees: -45)
    transform.concat()

    let key = NSBezierPath()
    // Bow: a ring
    key.appendOval(in: NSRect(x: -330, y: -130, width: 260, height: 260))
    key.append(NSBezierPath(ovalIn: NSRect(x: -265, y: -65, width: 130, height: 130)).reversed)
    // Shaft
    key.appendRect(NSRect(x: -90, y: -32, width: 420, height: 64))
    // Collar where the shaft meets the bow
    key.appendRoundedRect(NSRect(x: -95, y: -52, width: 40, height: 104), xRadius: 12, yRadius: 12)
    // Bit: two teeth below the shaft
    key.appendRect(NSRect(x: 220, y: -150, width: 50, height: 130))
    key.appendRect(NSRect(x: 290, y: -120, width: 40, height: 100))
    // Parts overlap, so fill by nonzero winding; the reversed inner circle cuts the hole.
    key.windingRule = .nonZero

    let keyShadow = NSShadow()
    keyShadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
    keyShadow.shadowBlurRadius = 18
    keyShadow.shadowOffset = NSSize(width: 8, height: -8)
    keyShadow.set()
    NSGradient(colors: [
        NSColor(red: 1.0, green: 0.88, blue: 0.55, alpha: 1),
        NSColor(red: 0.85, green: 0.62, blue: 0.25, alpha: 1),
    ])!.draw(in: key, angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    return true
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
