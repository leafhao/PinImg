import AppKit

func checkStyles() {
  let font = CaptionFont.available.first!
  print("Available:", CaptionFont.available.map(\.title))
  let paper = bitmap(1040, 360) { c in
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: 1040, height: 360))
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 36, weight: .regular),
      .foregroundColor: NSColor(ink: 0x202938),
    ]
    ("已知二次函数   y = x² − 2x  − 3   ，求对称轴和顶点坐标。" as NSString).draw(
      at: CGPoint(x: 54, y: 234), withAttributes: attrs)
    ("配方得   y = (x − 1)² − 4" as NSString).draw(at: CGPoint(x: 54, y: 118), withAttributes: attrs)
  }!
  let red = Ink.palette[0].color
  let blue = Ink.palette[4].color
  var sheet = Sheet(paper)!
  func add(_ tool: Tool, _ a: CGPoint, _ b: CGPoint, _ color: NSColor, _ text: String = "") {
    sheet.marks.append(
      Mark(
        tool: tool, points: [a, b], color: color, width: 6.6, text: text, captionFont: font,
        sketch: true))
  }
  add(.oval, CGPoint(x: 449, y: 222), CGPoint(x: 521, y: 285), red)
  add(.arrow, CGPoint(x: 610, y: 309), CGPoint(x: 529, y: 275), red)
  add(.text, CGPoint(x: 633, y: 313), .zero, red, "注意负号")
  add(.rect, CGPoint(x: 166, y: 107), CGPoint(x: 416, y: 172), blue)
  add(.arrow, CGPoint(x: 497, y: 65), CGPoint(x: 403, y: 99), blue)
  add(.text, CGPoint(x: 525, y: 66), .zero, blue, "顶点是 (1, −4)")
  let hand = sheet.output()!
  try! hand.write(to: URL(fileURLWithPath: ".build/sketch.png"))
  check(
    pixelBytes(decode(hand)!) == pixelBytes(decode(sheet.output()!)!),
    "redraw preserves sketch geometry")
  for i in sheet.marks.indices { sheet.marks[i].sketch = false }
  let classic = sheet.output()!
  check(pixelBytes(decode(hand)!) != pixelBytes(decode(classic)!), "switch to geometric marks")
  try! classic.write(to: URL(fileURLWithPath: ".build/classic.png"))
  let m = sheet.marks.last!
  for choice in CaptionFont.available {
    var mark = m
    mark.captionFont = choice
    let layout = LabelLayout(mark: mark, size: sheet.size)
    check(layout.frame.width > 25 && layout.frame.height > 18, "font layout " + choice.title)
  }
}
