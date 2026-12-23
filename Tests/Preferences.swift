import AppKit

// PinImgTests has its own defaults domain, separate from the installed app.
func checkSavedPreferences() {
  check(
    AnnotationPreferences.stroke == 0 && AnnotationPreferences.textSize == 2
      && AnnotationPreferences.color == 4 && !AnnotationPreferences.sketch
      && AnnotationPreferences.font.name == CaptionFont.system.name
      && AnnotationPreferences.tool == .mosaic,
    "last tool and style preferences survive a fresh process")
}

@MainActor func checkAnnotationPreferences() {
  let defaults = UserDefaults.standard
  let keys = ["tool", "color", "stroke", "textSize", "font", "sketch"].map { "annotation." + $0 }
  let old = keys.map { defaults.object(forKey: $0) }
  defer {
    for (key, value) in zip(keys, old) { defaults.set(value, forKey: key) }
  }
  for key in keys { defaults.removeObject(forKey: key) }
  check(
    AnnotationPreferences.stroke == 1 && AnnotationPreferences.textSize == 1
      && AnnotationPreferences.color == 0, "first launch palette defaults")
  check(AnnotationPreferences.tool == .pen, "first use starts with pen")
  defaults.set("unknown", forKey: "annotation.tool")
  check(AnnotationPreferences.tool == .pen, "unknown tool falls back to pen")
  defaults.set(-1, forKey: "annotation.stroke")
  defaults.set(99, forKey: "annotation.color")
  defaults.set(99, forKey: "annotation.textSize")
  check(
    AnnotationPreferences.stroke == 1 && AnnotationPreferences.textSize == 1
      && AnnotationPreferences.color == 0, "ignore out-of-range palette values")

  let hub = Hub.shared
  let sheet = Sheet(page(0))!
  let frame = CGRect(x: 80, y: 210, width: 210, height: 240)
  let first = hub.add(sheet, at: frame, temporary: false)
  let second = hub.add(sheet, at: frame.offsetBy(dx: 510, dy: 0), temporary: true)
  @MainActor func button(_ p: Pin, _ name: String) -> PaletteButton {
    let buttons = p.panel.childWindows!.first!.contentView!.subviews.compactMap {
      $0 as? PaletteButton
    }
    return buttons.first { $0.toolTip == name }!
  }

  first.edit()
  for tool in Tool.allCases {
    let title = tool == .text ? "文字  T" : tool.rawValue
    if !button(first, title).selected {
      if tool == .text { first.activateText(hint: false) } else { button(first, title).run() }
    }
    button(first, "完成批注  E").run()
    button(first, "批注  E").run()
    check(button(first, title).selected, "reopen with " + tool.rawValue)
  }
  first.choose(.cover)
  first.endMode()
  first.edit()
  check(button(first, "实色遮盖").selected, "deselect and exit retain last tool")
  first.endMode()

  let point = CGPoint(x: 100, y: 200)
  first.activateText(hint: false)
  first.beginLabel(at: point)
  first.subviews.compactMap { $0 as? LabelEditor }.first!.string = "旧文字"
  first.finishLabel()
  first.choose(.arrow)
  second.edit()
  check(button(second, "箭头").selected, "another pin restores arrow")
  button(second, "粗").run()
  check(button(first, "粗").selected, "thick stroke propagates to existing pin")
  button(second, "蓝色").run()
  button(second, "细").run()
  check(
    button(first, "细").selected && button(first, "蓝色").selected,
    "palette stays in sync across open windows")
  second.activateText(hint: false)
  check(button(first, "箭头").selected, "existing pin keeps active tool")
  button(second, "大号").run()
  let item = NSMenuItem()
  item.tag = CaptionFont.available.count - 1
  second.selectFont(item)
  item.tag = 1
  second.selectStyle(item)
  first.activateText(hint: false)
  first.beginLabel(at: point)
  check(
    button(first, "中号").selected && button(first, "珊瑚红").selected,
    "old label displays its own settings")
  first.finishLabel(false)
  check(
    button(first, "大号").selected && button(first, "蓝色").selected,
    "inspecting old label preserves defaults")

  hub.close(first, remember: false)
  hub.close(second, remember: false)
  let next = hub.add(sheet, at: frame, temporary: true)
  defer { hub.close(next, remember: false) }
  next.edit()
  check(button(next, "文字  T").selected, "new capture restores text without opening editor")
  button(next, "画笔").run()
  check(
    button(next, "细").selected && button(next, "蓝色").selected,
    "new capture inherits thin blue stroke")
  let event = NSEvent.mouseEvent(
    with: .leftMouseDown, location: CGPoint(x: 10, y: 25),
    modifierFlags: [], timestamp: 0, windowNumber: next.panel.windowNumber,
    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
  next.mouseDown(with: event)
  next.mouseUp(with: event)
  let stroke = next.snapshot.sheet.marks.last!
  check(
    stroke.width == Ink.strokes[0] * 2 && stroke.color == Ink.palette[4].color
      && !stroke.sketch, "new stroke uses saved style at image scale")
  next.activateText(hint: false)
  next.beginLabel(at: point)
  let label = next.subviews.compactMap { $0 as? LabelEditor }.first!.draft
  check(
    label.width == Ink.strokes[2] * 2 && label.typeScale == Ink.typeScales[2]
      && label.color == stroke.color && !label.sketch && label.captionFont.name == "system",
    "new text uses saved font and independent size")
  next.finishLabel(false)

  button(next, "马赛克").run()
  next.endMode()
  defaults.synchronize()
  let child = Process()
  child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
  child.arguments = ["--self-test", "--read-annotation-preferences"]
  try! child.run()
  child.waitUntilExit()
  check(child.terminationStatus == 0, "relaunch preference check")
}
