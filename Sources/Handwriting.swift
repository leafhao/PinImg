import AppKit

struct CaptionFont {
  let title: String
  let name: String
  static let system = CaptionFont(title: "系统字体", name: "system")
  static let available: [CaptionFont] = {
    let candidates = [
      ("手札体", "HannotateSC-W7"), ("翩翩体", "HanziPenSC-W5"),
      ("青梅硬笔", "ZiYuQingMeiYingBi"), ("方正静蕾", "FZJLJW--GB1-0"),
      ("霞鹜文楷", "LXGWWenKai-Regular"), ("凌慧体", "MLingWaiMedium-SC"),
      ("楷体", "STKaitiSC-Regular"), ("苹方", "PingFangSC-Medium"),
    ]
    return candidates.compactMap { title, name in
      guard NSFont(name: name, size: 16) != nil else { return nil }
      return CaptionFont(title: title, name: name)
    } + [system]
  }()
  static func resolve(_ name: String?) -> CaptionFont {
    available.first { $0.name == name } ?? available.first ?? system
  }
  static var preference: CaptionFont {
    get { resolve(UserDefaults.standard.string(forKey: "annotation.font")) }
    set { UserDefaults.standard.set(newValue.name, forKey: "annotation.font") }
  }
  static var sketch: Bool {
    get { UserDefaults.standard.object(forKey: "annotation.sketch") as? Bool ?? true }
    set { UserDefaults.standard.set(newValue, forKey: "annotation.sketch") }
  }
  func font(size: CGFloat) -> NSFont {
    if name != "system", let font = NSFont(name: name, size: size) { return font }
    return NSFont.systemFont(ofSize: size, weight: .semibold)
  }
}

extension Mark {
  // All control points are functions of the mark geometry. Repainting, zooming
  // and exporting the same vector must never produce a different stroke.
  func sketchShape() {
    let a = points[0]
    let b = points.last!
    let r = rect
    let stroke = NSBezierPath()
    stroke.lineCapStyle = .round
    stroke.lineJoinStyle = .round
    stroke.lineWidth = width
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y)
    }
    switch tool {
    case .rect:
      let d = min(width * 1.25, min(r.width, r.height) * 0.055)
      let l = r.minX
      let t = r.maxY
      let h = r.minY
      let rr = r.maxX
      stroke.move(to: CGPoint(x: l - d, y: t - d * 0.32))
      stroke.curve(
        to: CGPoint(x: rr + d * 0.22, y: t), controlPoint1: point(0.24, 1).offset(0, d),
        controlPoint2: point(0.76, 1).offset(0, d * 0.5))
      stroke.curve(
        to: CGPoint(x: rr - d * 0.2, y: h - d * 0.5), controlPoint1: point(1, 0.76).offset(-d, 0),
        controlPoint2: point(1, 0.36).offset(d, 0))
      stroke.move(to: CGPoint(x: rr + d * 0.7, y: h + d * 0.3))
      stroke.curve(
        to: CGPoint(x: l, y: h - d * 0.25), controlPoint1: point(0.7, 0).offset(0, -d),
        controlPoint2: point(0.32, 0).offset(0, d * 0.8))
      stroke.curve(
        to: CGPoint(x: l + d * 0.18, y: t + d * 0.7),
        controlPoint1: point(0, 0.28).offset(d * 0.65, 0),
        controlPoint2: point(0, 0.8).offset(-d, 0))
    case .oval:
      stroke.move(to: point(0.70, 0.98))
      stroke.curve(
        to: point(0, 0.45), controlPoint1: point(0.44, 1.07), controlPoint2: point(0.01, 0.90))
      stroke.curve(
        to: point(0.55, 0.01), controlPoint1: point(-0.01, 0.13), controlPoint2: point(0.25, -0.05))
      stroke.curve(
        to: point(1, 0.55), controlPoint1: point(0.84, 0.05), controlPoint2: point(1.01, 0.24))
      stroke.curve(
        to: point(0.55, 0.95), controlPoint1: point(0.99, 0.84), controlPoint2: point(0.77, 1.01))
    case .arrow:
      let length = hypot(b.x - a.x, b.y - a.y)
      guard length > 1 else { return }
      let dx = (b.x - a.x) / length
      let dy = (b.y - a.y) / length
      let bend = min(length * 0.075, width * 4.2)
      let tip = min(length * 0.42, width * 5.4)
      func local(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
        CGPoint(x: a.x + dx * u - dy * v, y: a.y + dy * u + dx * v)
      }
      stroke.move(to: a)
      stroke.curve(
        to: b, controlPoint1: local(length * 0.34, bend * 1.2),
        controlPoint2: local(length * 0.75, bend * 0.53))
      stroke.move(to: local(length - tip, tip * 0.54))
      stroke.curve(
        to: b, controlPoint1: local(length - tip * 0.68, tip * 0.41),
        controlPoint2: local(length - tip * 0.24, tip * 0.07))
      stroke.curve(
        to: local(length - tip * 0.80, -tip * 0.42),
        controlPoint1: local(length - tip * 0.16, -tip * 0.13),
        controlPoint2: local(length - tip * 0.60, -tip * 0.22))
    default: return
    }
    color.setStroke()
    stroke.stroke()
  }
}
extension CGPoint {
  fileprivate func offset(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: x + dx, y: y + dy) }
}
