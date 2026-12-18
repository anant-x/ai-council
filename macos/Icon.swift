import AppKit

let image = NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { rect in
    NSColor.clear.setFill()
    NSBezierPath(rect: rect).fill()
    let tile = NSBezierPath(roundedRect: NSRect(x: 82, y: 82, width: 860, height: 860), xRadius: 187, yRadius: 187)
    NSGradient(starting: NSColor(red: 0.18, green: 0.24, blue: 0.21, alpha: 1), ending: NSColor(red: 0.10, green: 0.13, blue: 0.12, alpha: 1))!.draw(in: tile, angle: 90)
    let gold = NSColor(red: 0.88, green: 0.76, blue: 0.56, alpha: 1)
    gold.setStroke()
    let points = [NSPoint(x: 512, y: 690), NSPoint(x: 354, y: 417), NSPoint(x: 670, y: 417)]
    let links = NSBezierPath()
    links.move(to: points[0]); links.line(to: points[1]); links.line(to: points[2]); links.close()
    links.lineWidth = 22; links.lineJoinStyle = .round; links.stroke()
    for point in points {
        let circle = NSBezierPath(ovalIn: NSRect(x: point.x - 83, y: point.y - 83, width: 166, height: 166))
        NSColor(red: 0.15, green: 0.20, blue: 0.17, alpha: 1).setFill(); circle.fill()
        gold.setStroke(); circle.lineWidth = 24; circle.stroke()
        let inner = NSBezierPath(ovalIn: NSRect(x: point.x - 20, y: point.y - 20, width: 40, height: 40))
        gold.setFill(); inner.fill()
    }
    return true
}
guard CommandLine.arguments.count == 2,
      let data = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: data),
      let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
