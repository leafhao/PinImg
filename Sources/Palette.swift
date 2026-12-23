import AppKit

// Use screen coordinates (origin at the bottom left) for both the compact
// controls and the annotation palette. Keep the entire palette above the Dock.
enum PaletteLayout {
  static func frame(for pin: CGRect, size: CGSize, screen: CGRect) -> CGRect {
    let safe = screen.insetBy(dx: 5, dy: 5)
    let below = pin.minY - 8 - size.height
    let above = pin.maxY + 8
    let y: CGFloat
    if below >= safe.minY {
      y = below
    } else if above + size.height <= safe.maxY {
      y = above
    } else {
      // With a full-height pin, float just inside the lower visible edge.
      y = max(pin.minY, screen.minY) + 9
    }
    let suggested = CGRect(
      x: (pin.midX - size.width / 2).rounded(), y: y.rounded(), width: size.width,
      height: size.height)
    return fitOrigin(suggested, in: safe)
  }
}

extension NSColor {
  convenience init(ink rgb: Int) {
    self.init(
      srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
  var lettering: NSColor {
    guard let c = usingColorSpace(.sRGB) else { return .white }
    return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.63
      ? NSColor(ink: 0x161b23) : .white
  }
}

struct Ink {
  let name: String
  let color: NSColor
  static let palette: [Ink] = [
    ("珊瑚红", 0xF33B4F), ("橙色", 0xFF882E), ("明黄", 0xFFD23B), ("青绿", 0x19CD99),
    ("蓝色", 0x3387FF), ("紫色", 0x9462F9), ("白色", 0xFFFFFF), ("黑色", 0x101217),
  ].map { Ink(name: $0.0, color: NSColor(ink: $0.1)) }
  static let typeScales: [CGFloat] = [7.5, 6, 5]
  static let strokes: [CGFloat] = [1.8, 3.3, 6]
}

// Existing marks retain their own style, including while a label is open for editing.
enum AnnotationPreferences {
  private static let defaults = UserDefaults.standard

  private static func index(_ key: String, in indices: Range<Int>, fallback: Int) -> Int {
    guard let value = defaults.object(forKey: key) as? Int, indices.contains(value)
    else { return fallback }
    return value
  }

  static var tool: Tool {
    get { defaults.string(forKey: "annotation.tool").flatMap(Tool.init(rawValue:)) ?? .pen }
    set {
      if newValue != tool { defaults.set(newValue.rawValue, forKey: "annotation.tool") }
    }
  }
  static var color: Int {
    get { index("annotation.color", in: Ink.palette.indices, fallback: 0) }
    set { defaults.set(newValue, forKey: "annotation.color") }
  }
  static var stroke: Int {
    get { index("annotation.stroke", in: Ink.strokes.indices, fallback: 1) }
    set { defaults.set(newValue, forKey: "annotation.stroke") }
  }
  static var textSize: Int {
    get { index("annotation.textSize", in: Ink.typeScales.indices, fallback: 1) }
    set { defaults.set(newValue, forKey: "annotation.textSize") }
  }
  static var font: CaptionFont {
    get { CaptionFont.resolve(defaults.string(forKey: "annotation.font")) }
    set { defaults.set(newValue.name, forKey: "annotation.font") }
  }
  static var sketch: Bool {
    get { defaults.object(forKey: "annotation.sketch") as? Bool ?? true }
    set { defaults.set(newValue, forKey: "annotation.sketch") }
  }
}

// Keep this view opaque so the controls remain legible over arbitrary images.
// A single floating window owns both rows; it doesn't need a blur surface.
final class PaletteView: NSView {
  private var separators: [CGFloat] = []
  private let editing: Bool
  var styleDividers: [CGFloat] = []
  init(width: CGFloat, editing: Bool) {
    self.editing = editing
    super.init(frame: CGRect(x: 0, y: 0, width: width, height: editing ? 84 : 46))
    appearance = NSAppearance(named: .darkAqua)
  }
  required init?(coder: NSCoder) { fatalError() }
  func divide(at x: CGFloat) { separators.append(x) }
  override func draw(_ dirtyRect: NSRect) {
    let outer = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 15, yRadius: 15)
    NSGradient(starting: NSColor(ink: 0x36383F), ending: NSColor(ink: 0x24252B))?.draw(
      in: outer, angle: -90)
    NSColor(white: 0.05, alpha: 0.55).setStroke()
    outer.lineWidth = 1
    outer.stroke()
    let inner = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 1.25, dy: 1.25), xRadius: 14.25, yRadius: 14.25)
    NSColor(white: 1, alpha: 0.17).setStroke()
    inner.lineWidth = 0.5
    inner.stroke()
    NSColor(white: 1, alpha: 0.16).setFill()
    for x in separators { CGRect(x: x, y: bounds.height - 33, width: 0.5, height: 20).fill() }
    if editing {
      CGRect(x: 12, y: 39, width: bounds.width - 24, height: 0.5).fill()
      for x in styleDividers { CGRect(x: x, y: 10, width: 0.5, height: 20).fill() }
    }
  }
}

final class PaletteButton: ActionButton {
  enum Face {
    case glyph(String)
    case swatch(NSColor)
    case weight(CGFloat)
    case done
    case style(Bool)
    case font(CaptionFont)
    case size(Int)
  }
  let face: Face
  private let glyph: NSImage?
  init(_ face: Face, title: String, frame: CGRect, action: @escaping () -> Void) {
    self.face = face
    let name: String
    if case .glyph(let s) = face { name = s } else { name = "checkmark" }
    let size: CGFloat = name == "checkmark" ? 12 : 15
    glyph = symbol(name, title)?.withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    super.init(name, title, action)
    self.frame = frame
    image = nil
    focusRingType = .none
    setAccessibilityHelp(title)
  }
  required init?(coder: NSCoder) { fatalError() }
  override func updateColor() { needsDisplay = true }
  override var isHighlighted: Bool { didSet { needsDisplay = true } }
  override func draw(_ dirtyRect: NSRect) {
    let mid = CGPoint(x: bounds.midX, y: bounds.midY)
    let active = selected && isEnabled
    let over = hover && isEnabled
    let highlight = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
    let fg = NSColor(ink: 0xF3F4F9).withAlphaComponent(isEnabled ? 1 : 0.28)
    func paintGlyph(_ center: CGPoint, _ color: NSColor) {
      guard let glyph else { return }
      let size = glyph.size
      let rect = CGRect(
        x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width,
        height: size.height)
      guard let cg = NSGraphicsContext.current?.cgContext else { return }
      cg.saveGState()
      cg.beginTransparencyLayer(auxiliaryInfo: nil)
      glyph.draw(
        in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
      )
      color.setFill()
      bounds.fill(using: .sourceIn)
      cg.endTransparencyLayer()
      cg.restoreGState()
    }
    switch face {
    case .glyph:
      if active {
        NSColor(ink: 0x4B87FE).setFill()
        highlight.fill()
        NSColor(white: 1, alpha: 0.27).setStroke()
        highlight.lineWidth = 0.6
        highlight.stroke()
      } else if over || isHighlighted {
        NSColor(white: 1, alpha: isHighlighted ? 0.22 : 0.12).setFill()
        highlight.fill()
      }
      paintGlyph(mid, fg)
    case .style, .font:
      let text: String
      let font: NSFont
      switch face {
      case .font(let choice):
        text = choice.title
        font = choice.font(size: 14)
      case .style(let hand):
        text = hand ? "手绘" : "规整"
        font = NSFont.systemFont(ofSize: 12, weight: .medium)
      default: return
      }
      let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 3), xRadius: 7, yRadius: 7)
      NSColor(white: 1, alpha: over ? 0.19 : 0.095).setFill()
      pill.fill()
      let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: fg])
      label.draw(
        at: CGPoint(x: mid.x - label.size().width / 2 - 6, y: mid.y - label.size().height / 2))
      let arrow = NSBezierPath()
      arrow.move(to: CGPoint(x: bounds.maxX - 18, y: mid.y - 1.5))
      arrow.line(to: CGPoint(x: bounds.maxX - 15, y: mid.y + 1.5))
      arrow.line(to: CGPoint(x: bounds.maxX - 12, y: mid.y - 1.5))
      arrow.lineWidth = 1.4
      arrow.lineJoinStyle = .round
      arrow.lineCapStyle = .round
      fg.setStroke()
      arrow.stroke()
    case .size(let index):
      if active || over {
        NSColor(white: 1, alpha: active ? 0.19 : 0.1).setFill()
        highlight.fill()
      }
      let title = NSAttributedString(
        string: "A",
        attributes: [
          .font: NSFont.systemFont(ofSize: [11, 15, 19][index], weight: .semibold),
          .foregroundColor: fg,
        ])
      title.draw(at: CGPoint(x: mid.x - title.size().width / 2, y: mid.y - title.size().height / 2))
    case .done:
      NSGradient(
        starting: NSColor(ink: over ? 0x66ABFF : 0x509AFF), ending: NSColor(ink: 0x2A71EE))?.draw(
          in: highlight, angle: -90)
      NSColor(white: 1, alpha: 0.27).setStroke()
      highlight.lineWidth = 0.6
      highlight.stroke()
      paintGlyph(CGPoint(x: 15, y: mid.y), .white)
      let title = NSAttributedString(
        string: "完成",
        attributes: [
          .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        ])
      title.draw(at: CGPoint(x: 25, y: mid.y - title.size().height / 2))
    case .swatch(let color):
      let r: CGFloat = over ? 10 : 9
      let dot = NSBezierPath(
        ovalIn: CGRect(x: mid.x - r, y: mid.y - r, width: r * 2, height: r * 2))
      color.setFill()
      dot.fill()
      NSColor(white: 1, alpha: 0.3).setStroke()
      dot.lineWidth = 0.6
      dot.stroke()
      if active {
        let ring = NSBezierPath(ovalIn: dot.bounds.insetBy(dx: -2.6, dy: -2.6))
        ring.lineWidth = 1.5
        NSColor.white.setStroke()
        ring.stroke()
        paintGlyph(mid, color.lettering)
      }
    case .weight(let weight):
      if active || over {
        NSColor(white: 1, alpha: active ? 0.19 : 0.1).setFill()
        highlight.fill()
      }
      let line = NSBezierPath()
      line.move(to: CGPoint(x: mid.x - 8, y: mid.y))
      line.line(to: CGPoint(x: mid.x + 8, y: mid.y))
      line.lineWidth = weight
      line.lineCapStyle = .round
      fg.setStroke()
      line.stroke()
    }
  }
}
