import AppKit

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
  NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1)
}
func drawIcon(_ size: Int) -> Data {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
  let square = NSBezierPath(
    roundedRect: NSRect(x: 87, y: 87, width: 850, height: 850), xRadius: 196, yRadius: 196)
  NSGradient(colors: [rgb(69, 197, 255), rgb(22, 112, 243), rgb(46, 68, 208)])!.draw(
    in: square, angle: -70)
  NSColor.white.withAlphaComponent(0.45).setStroke()
  square.lineWidth = 6
  square.stroke()
  let ctx = NSGraphicsContext.current!.cgContext
  ctx.saveGState()
  ctx.translateBy(x: 500, y: 488)
  ctx.rotate(by: 0.14)
  ctx.setShadow(
    offset: CGSize(width: 0, height: -12), blur: 29,
    color: rgb(10, 45, 142).withAlphaComponent(0.48).cgColor)
  let paper = NSBezierPath(
    roundedRect: NSRect(x: -282, y: -218, width: 564, height: 436), xRadius: 64, yRadius: 64)
  NSColor.white.setFill()
  paper.fill()
  ctx.setShadow(offset: .zero, blur: 0, color: nil)
  let pic = NSBezierPath(
    roundedRect: NSRect(x: -242, y: -178, width: 484, height: 356), xRadius: 34, yRadius: 34)
  NSGradient(starting: rgb(104, 209, 255), ending: rgb(210, 245, 255))!.draw(in: pic, angle: 90)
  pic.addClip()
  NSColor.white.setFill()
  NSBezierPath(ovalIn: NSRect(x: -165, y: 24, width: 84, height: 84)).fill()
  func hill(_ x: CGFloat, _ y: CGFloat, _ color: NSColor) {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: x - 300, y: y - 270))
    p.line(to: NSPoint(x: x - 20, y: y - 12))
    p.curve(
      to: NSPoint(x: x + 20, y: y - 12), controlPoint1: NSPoint(x: x - 8, y: y),
      controlPoint2: NSPoint(x: x + 8, y: y))
    p.line(to: NSPoint(x: x + 300, y: y - 270))
    p.close()
    color.setFill()
    p.fill()
  }
  hill(100, 82, rgb(26, 123, 241))
  hill(-114, 0, rgb(36, 75, 202))
  ctx.restoreGState()
  ctx.translateBy(x: 690, y: 695)
  ctx.rotate(by: -0.65)
  ctx.setShadow(
    offset: CGSize(width: 0, height: -10), blur: 20,
    color: rgb(24, 42, 104).withAlphaComponent(0.42).cgColor)
  let needle = NSBezierPath()
  needle.move(to: NSPoint(x: 0, y: -185))
  needle.line(to: NSPoint(x: -20, y: -30))
  needle.line(to: NSPoint(x: 20, y: -30))
  needle.close()
  rgb(35, 48, 101).setFill()
  needle.fill()
  let pin = NSBezierPath(
    roundedRect: NSRect(x: -74, y: -62, width: 148, height: 172), xRadius: 34, yRadius: 34)
  pin.appendRoundedRect(NSRect(x: -110, y: 64, width: 220, height: 66), xRadius: 32, yRadius: 32)
  pin.appendRoundedRect(NSRect(x: -128, y: -72, width: 256, height: 70), xRadius: 35, yRadius: 35)
  NSGradient(starting: rgb(255, 121, 69), ending: rgb(255, 215, 108))!.draw(in: pin, angle: 90)
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
  for scale in 1...2 {
    let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try drawIcon(size * scale).write(
      to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
  }
}
