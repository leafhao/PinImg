import AppKit
import ImageIO
import UniformTypeIdentifiers

let maxPixels = 24_000_000
func fits(_ w: Int, _ h: Int) -> Bool {
  w > 0 && h > 0 && w <= 60000 && h <= 60000 && w <= maxPixels / h
}
func clamp<T: Comparable>(_ x: T, _ a: T, _ b: T) -> T { min(max(x, a), max(a, b)) }
func box(_ a: CGPoint, _ b: CGPoint) -> CGRect {
  CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
}
func fitOrigin(_ rect: CGRect, in area: CGRect) -> CGRect {
  var r = rect
  r.origin.x = clamp(r.minX, area.minX, area.maxX - r.width)
  r.origin.y = clamp(r.minY, area.minY, area.maxY - r.height)
  return r
}
func png(_ image: CGImage) -> Data? {
  let data = NSMutableData()
  guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
  else { return nil }
  CGImageDestinationAddImage(dest, image, nil)
  return CGImageDestinationFinalize(dest) ? data as Data : nil
}
func decode(_ data: Data, maxSide: Int? = nil) -> CGImage? {
  guard
    let src = CGImageSourceCreateWithData(
      data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
  else { return nil }
  // Decode lazily, then draw directly at the actual backing size. Repeated
  // ImageIO thumbnail generation retained large transient buffers in testing.
  guard let attrs = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
    let w = attrs[kCGImagePropertyPixelWidth] as? Int,
    let h = attrs[kCGImagePropertyPixelHeight] as? Int, fits(w, h)
  else { return nil }
  if let orientation = attrs[kCGImagePropertyOrientation] as? Int, orientation != 1 {
    let opt: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxSide ?? max(w, h),
    ]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opt as CFDictionary)
  }
  guard
    let source = CGImageSourceCreateImageAtIndex(
      src, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
  else { return nil }
  guard let maxSide else { return source }
  let scale = min(1, CGFloat(maxSide) / CGFloat(max(w, h)))
  let tw = max(1, Int((CGFloat(w) * scale).rounded()))
  let th = max(1, Int((CGFloat(h) * scale).rounded()))
  return bitmap(tw, th) { c in
    c.interpolationQuality = .high
    c.draw(source, in: CGRect(x: 0, y: 0, width: tw, height: th))
  }
}
func bitmap(_ w: Int, _ h: Int, draw: (CGContext) -> Void) -> CGImage? {
  guard fits(w, h),
    let ctx = CGContext(
      data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  else { return nil }
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
  draw(ctx)
  NSGraphicsContext.restoreGraphicsState()
  return ctx.makeImage()
}
func textImage(_ text: String) -> CGImage? {
  let style = NSMutableParagraphStyle()
  style.lineBreakMode = .byCharWrapping
  style.lineSpacing = 7
  let s = NSAttributedString(
    string: text,
    attributes: [
      .font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor(white: 0.13, alpha: 1),
      .paragraphStyle: style,
    ])
  let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
  let rect = s.boundingRect(
    with: CGSize(width: 1100, height: CGFloat.greatestFiniteMagnitude), options: options)
  let w = max(160, Int(ceil(rect.width)) + 82)
  let h = max(108, Int(ceil(rect.height)) + 70)
  return bitmap(w, h) { ctx in
    ctx.setFillColor(NSColor(srgbRed: 1, green: 0.99, blue: 0.92, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    s.draw(with: CGRect(x: 40, y: 30, width: w - 80, height: h - 60), options: options)
  }
}

enum Tool: String, CaseIterable {
  case pen = "画笔"
  case rect = "矩形"
  case oval = "椭圆"
  case arrow = "箭头"
  case text = "文字"
  case number = "序号"
  case mosaic = "马赛克"
  case cover = "实色遮盖"
  var symbol: String {
    switch self {
    case .pen: return "pencil.and.scribble"
    case .rect: return "rectangle"
    case .oval: return "oval"
    case .arrow: return "arrow.up.right"
    case .text: return "textformat"
    case .number: return "1.circle"
    case .mosaic: return "squareshape.split.3x3"
    case .cover: return "rectangle.fill"
    }
  }
}
struct Mark {
  var tool: Tool
  var points: [CGPoint]
  var color: NSColor
  var width: CGFloat
  var text = ""
  var captionFont: CaptionFont = AnnotationPreferences.font
  var sketch: Bool = AnnotationPreferences.sketch
  var typeScale: CGFloat = 6
  var rect: CGRect { box(points[0], points.last!) }
  func draw(on background: CGImage, size: CGSize) {
    let a = points[0]
    let b = points.last!
    let r = rect
    if sketch && [.arrow, .rect, .oval].contains(tool) {
      sketchShape()
      return
    }
    let path = NSBezierPath()
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.lineWidth = width
    color.setFill()
    color.setStroke()
    switch tool {
    case .rect:
      let radius = min(width * 1.65, min(r.width, r.height) / 4)
      path.appendRoundedRect(r, xRadius: radius, yRadius: radius)
    case .oval: path.appendOval(in: r)
    case .pen:
      if points.count == 1 {
        NSBezierPath(
          ovalIn: CGRect(x: a.x - width / 2, y: a.y - width / 2, width: width, height: width)
        ).fill()
        return
      }
      path.move(to: a)
      // Smooth samples through their midpoints while retaining the two end points.
      var start = a
      for (p, q) in zip(points.dropFirst(), points.dropFirst(2)) {
        let end = CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2)
        path.curve(
          to: end, controlPoint1: CGPoint(x: (start.x + 2 * p.x) / 3, y: (start.y + 2 * p.y) / 3),
          controlPoint2: CGPoint(x: (end.x + 2 * p.x) / 3, y: (end.y + 2 * p.y) / 3))
        start = end
      }
      path.line(to: b)
    case .arrow:
      let distance = hypot(b.x - a.x, b.y - a.y)
      guard distance > 0.5 else { return }
      let dx = (b.x - a.x) / distance
      let dy = (b.y - a.y) / distance
      let head = min(distance * 0.53, width * 5.6)
      let neck = distance - head * 0.76
      let stroke = min(width, head * 0.4)
      func local(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
        CGPoint(x: a.x + dx * u - dy * v, y: a.y + dy * u + dx * v)
      }
      // A single silhouette avoids a visible joint between shaft and tip.
      path.move(to: local(0, stroke * 0.34))
      path.line(to: local(neck, stroke * 0.72))
      path.line(to: local(distance - head, head * 0.40))
      path.line(to: b)
      path.line(to: local(distance - head, -head * 0.40))
      path.line(to: local(neck, -stroke * 0.72))
      path.line(to: local(0, -stroke * 0.34))
      path.curve(
        to: local(0, stroke * 0.34), controlPoint1: local(-stroke * 0.45, -stroke * 0.34),
        controlPoint2: local(-stroke * 0.45, stroke * 0.34))
      path.close()
      outlineAndFill(path)
      return
    case .cover:
      NSColor.black.setFill()
      r.fill()
      return
    case .mosaic:
      guard r.width >= 1, r.height >= 1, let cg = NSGraphicsContext.current?.cgContext else {
        return
      }
      let sx = CGFloat(background.width) / size.width
      let sy = CGFloat(background.height) / size.height
      let crop = CGRect(
        x: r.minX * sx, y: (size.height - r.maxY) * sy, width: r.width * sx, height: r.height * sy)
      guard let tile = background.cropping(to: crop),
        let low = bitmap(
          max(1, Int(r.width / (width * 4))), max(1, Int(r.height / (width * 4))),
          draw: { c in
            c.interpolationQuality = .high
            c.draw(tile, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
          })
      else { return }
      cg.saveGState()
      cg.interpolationQuality = .none
      cg.draw(low, in: r)
      cg.restoreGState()
      return
    case .text:
      let layout = LabelLayout(mark: self, size: size)
      if !sketch {
        outlineAndFill(
          NSBezierPath(roundedRect: layout.frame, xRadius: width * 1.9, yRadius: width * 1.9))
      } else {
        // A narrow contrasting edge keeps ink legible over busy screenshots.
        let edge = NSMutableAttributedString(attributedString: layout.attributed)
        edge.addAttributes(
          [.strokeColor: color.lettering.withAlphaComponent(0.92), .strokeWidth: 5.0],
          range: NSRange(location: 0, length: edge.length))
        edge.draw(with: layout.textFrame, options: LabelLayout.options)
      }
      layout.attributed.draw(with: layout.textFrame, options: LabelLayout.options)
      return
    case .number:
      let font =
        sketch
        ? captionFont.font(size: width * 6) : NSFont.systemFont(ofSize: width * 4.8, weight: .bold)
      let str = NSAttributedString(
        string: text, attributes: [.font: font, .foregroundColor: color.lettering])
      let diameter = max(width * 8.2, str.size().width + width * 2)
      let frame = CGRect(
        x: a.x - diameter / 2, y: a.y - diameter / 2, width: diameter, height: diameter)
      let badge = fitOrigin(
        frame, in: CGRect(origin: .zero, size: size).insetBy(dx: width * 0.42, dy: width * 0.42))
      outlineAndFill(NSBezierPath(ovalIn: badge))
      str.draw(
        at: CGPoint(x: badge.midX - str.size().width / 2, y: badge.midY - str.size().height / 2))
      return
    }
    path.stroke()
  }
  private func outlineAndFill(_ path: NSBezierPath) {
    path.lineJoinStyle = .round
    path.lineWidth = width * 0.65
    let outline = color.lettering == NSColor.white ? NSColor.white : NSColor(ink: 0x172337)
    outline.withAlphaComponent(0.78).setStroke()
    path.stroke()
    color.setFill()
    path.fill()
  }
}

struct Sheet {
  let data: Data
  let size: CGSize
  var marks: [Mark] = []
  init?(_ image: CGImage) {
    guard fits(image.width, image.height), let raw = png(image) else { return nil }
    size = CGSize(width: image.width, height: image.height)
    data = raw
  }
  func draw(_ image: CGImage, in ctx: CGContext, excluding editing: Int? = nil) {
    ctx.draw(image, in: CGRect(origin: .zero, size: size))
    for (i, m) in marks.enumerated() where i != editing { m.draw(on: image, size: size) }
  }
  func output() -> Data? {
    if marks.isEmpty { return data }
    guard let full = decode(data) else { return nil }
    return bitmap(Int(size.width), Int(size.height)) { draw(full, in: $0) }.flatMap(png)
  }
}

func symbol(_ name: String, _ label: String) -> NSImage? {
  NSImage(systemSymbolName: name, accessibilityDescription: label)
    ?? NSImage(systemSymbolName: "circle", accessibilityDescription: label)
}
class ActionButton: NSButton {
  var actionBlock: (() -> Void)?
  init(_ icon: String, _ hint: String, _ block: @escaping () -> Void) {
    super.init(frame: NSRect(x: 0, y: 0, width: 29, height: 29))
    title = ""
    image = symbol(icon, hint)
    imagePosition = .imageOnly
    isBordered = false
    bezelStyle = .regularSquare
    wantsLayer = true
    layer?.cornerRadius = 6
    contentTintColor = .white
    toolTip = hint
    setAccessibilityLabel(hint)
    target = self
    action = #selector(run)
    actionBlock = block
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc func run() { actionBlock?() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach { removeTrackingArea($0) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self,
        userInfo: nil))
  }
  var selected = false { didSet { updateColor() } }
  var hover = false { didSet { updateColor() } }
  func updateColor() {
    layer?.backgroundColor =
      (selected ? NSColor.systemBlue : NSColor.white.withAlphaComponent(hover ? 0.2 : 0)).cgColor
  }
  override func mouseEntered(with event: NSEvent) { hover = true }
  override func mouseExited(with event: NSEvent) { hover = false }
}
class Floating: NSPanel {
  var allowKey = false
  override var canBecomeKey: Bool { allowKey }
  override var canBecomeMain: Bool { false }
  init(_ rect: NSRect, key: Bool = false) {
    super.init(
      contentRect: rect, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered,
      defer: false)
    allowKey = key
    level = .floating
    isFloatingPanel = true
    isReleasedWhenClosed = false
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    animationBehavior = .none
    hasShadow = true
  }
}
func darkView(_ size: CGSize) -> NSView {
  let v = NSView(frame: CGRect(origin: .zero, size: size))
  v.appearance = NSAppearance(named: .darkAqua)
  v.wantsLayer = true
  v.layer?.cornerRadius = 11
  v.layer?.backgroundColor = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 0.97).cgColor
  v.layer?.borderColor = NSColor.white.withAlphaComponent(0.19).cgColor
  v.layer?.borderWidth = 0.7
  return v
}
func label(_ text: String, _ size: CGFloat = 13) -> NSTextField {
  let v = NSTextField(labelWithString: text)
  v.textColor = .white
  v.font = .systemFont(ofSize: size, weight: .medium)
  v.sizeToFit()
  return v
}
