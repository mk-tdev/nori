import AppKit
// Draw in points on the master canvas so every icon size shares the same silhouette.
let size = 1024
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                        xRadius: 188, yRadius: 188)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = color(0x00132D, 0.36)
shadow.shadowOffset = NSSize(width: 0, height: -13)
shadow.shadowBlurRadius = 22
shadow.set()
color(0x082340).setFill()
tile.fill()
NSGraphicsContext.restoreGraphicsState()

NSGradient(colors: [color(0x398BBC), color(0x104372), color(0x071B38), color(0x133756)])!
    .draw(in: tile, angle: -62)
NSGraphicsContext.saveGraphicsState()
tile.addClip()
NSGradient(starting: color(0x40E9EE, 0.46), ending: color(0x40E9EE, 0))!
    .draw(fromCenter: NSPoint(x: 855, y: 215), radius: 0,
          toCenter: NSPoint(x: 855, y: 215), radius: 515, options: [])
tile.lineWidth = 15
color(0xBBF0FF, 0.36).setStroke()
tile.stroke()
tile.lineWidth = 5
color(0xFFFFFF, 0.62).setStroke()
tile.stroke()
NSGraphicsContext.restoreGraphicsState()

// The two swells form a single recognizable mark even at 16 points.
func wave(y: CGFloat, colors: [NSColor]) {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 258, y: y))
    path.curve(to: NSPoint(x: 512, y: y), controlPoint1: NSPoint(x: 340, y: y + 148), controlPoint2: NSPoint(x: 424, y: y + 148))
    path.curve(to: NSPoint(x: 766, y: y), controlPoint1: NSPoint(x: 600, y: y - 148), controlPoint2: NSPoint(x: 684, y: y - 148))
    let ribbon = NSBezierPath(cgPath: path.cgPath.copy(strokingWithWidth: 88, lineCap: .round, lineJoin: .round, miterLimit: 1))
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    colors[1].setFill()
    ribbon.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: colors)!.draw(in: ribbon, angle: -30)
    NSGraphicsContext.saveGraphicsState()
    ribbon.addClip()
    ribbon.lineWidth = 10
    color(0xFFFFFF, 0.42).setStroke()
    ribbon.stroke()
    NSGraphicsContext.restoreGraphicsState()
}
wave(y: 618, colors: [color(0xFFFFFF), color(0xD4FAFF), color(0x82D5FF)])
wave(y: 406, colors: [color(0x63BDFF), color(0x38DEFF), color(0x95FFE9)])
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
