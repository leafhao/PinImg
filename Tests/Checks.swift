import AppKit

func check(_ value: @autoclosure () -> Bool, _ name: String) {
  if !value() {
    fputs("FAIL: " + name + "\n", stderr)
    exit(2)
  }
  print("PASS: " + name)
}
func page(_ offset: Int, height: Int = 480, periodic: Bool = false) -> CGImage {
  bitmap(420, height) { c in
    c.setFillColor(CGColor(gray: 1, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: 420, height: height))
    for row in 0..<height {
      let y = row + offset
      let n = periodic ? 1 : y / 26
      if y % 26 < 17 {
        c.setFillColor(
          CGColor(red: 0.2, green: CGFloat((n * 29) % 101) / 150, blue: 0.63, alpha: 1))
        c.fill(CGRect(x: 12, y: height - row - 1, width: 92 + (n * 79) % 298, height: 1))
      }
    }
  }!
}
func pixelBytes(_ image: CGImage) -> [UInt8] {
  let w = image.width
  let h = image.height
  var bytes = [UInt8](repeating: 0, count: w * h * 4)
  bytes.withUnsafeMutableBytes { raw in
    let c = CGContext(
      data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
  }
  return bytes
}
func footprint(_ label: String) {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
  let n = Int(count)
  let status = withUnsafeMutablePointer(to: &info) { p in
    p.withMemoryRebound(to: integer_t.self, capacity: n) {
      task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
    }
  }
  if status == KERN_SUCCESS {
    print(
      label,
      String(
        format: "%.1f MiB · peak %.1f", Double(info.phys_footprint) / 1_048_576,
        Double(info.ledger_phys_footprint_peak) / 1_048_576))
  }
}
@MainActor func runTests() {
  if CommandLine.arguments.contains("--read-annotation-preferences") {
    checkSavedPreferences()
    return
  }
  let app = NSApplication.shared
  checkStyles()
  app.setActivationPolicy(.accessory)
  autoreleasepool { checkSettings() }
  if CommandLine.arguments.contains("--settings-only") { return }
  let previousTool = UserDefaults.standard.object(forKey: "annotation.tool")
  defer { UserDefaults.standard.set(previousTool, forKey: "annotation.tool") }
  UserDefaults.standard.removeObject(forKey: "annotation.tool")
  autoreleasepool { checkAnnotationPreferences() }
  let text = "PinImg 2026\n截图与贴图测试"
  let input = textImage(text)!
  try! png(input)!.write(to: URL(fileURLWithPath: ".build/OCR-input.png"))
  check(fits(3000, 8000) && !fits(3000, 8001), "image cap")
  check(
    captureRect(
      CGRect(x: -500, y: 50, width: 300, height: 80),
      screen: CGRect(x: -1200, y: -150, width: 1200, height: 900))
      == CGRect(x: 700, y: 620, width: 300, height: 80), "secondary screen mapping")
  var stitch = Stitch()
  let first = page(0)
  check(stitch.append(first) == .appended(480), "first frame")
  check(stitch.append(first) == .unchanged, "stationary")
  var top = 0
  for d in [17, 68, 124, 201, 93, 300, 1, 233, 27] {
    top += d
    let result = stitch.append(page(top))
    check(result == .appended(d), "scroll \(d), observed \(result)")
  }
  check(stitch.append(page(top - 135)) == .uncertain, "reverse rejected")
  check(stitch.append(page(top + 420)) == .uncertain, "small overlap rejected")
  check(
    pixelBytes(stitch.merge()!) == pixelBytes(page(0, height: top + 480)),
    "pixel-perfect merged result")
  var repeated = Stitch()
  _ = repeated.append(page(0, periodic: true))
  check(repeated.append(page(33, periodic: true)) == .uncertain, "ambiguous pattern rejected")
  var doc = Sheet(first)!
  check(doc.output() == doc.data, "unmarked PNG is reused")
  for (i, tool) in Tool.allCases.enumerated() {
    let p = CGPoint(x: 30 + (i % 3) * 128, y: 48 + (i / 3) * 136)
    let q = CGPoint(x: p.x + 85, y: p.y + 55)
    doc.marks.append(
      Mark(
        tool: tool, points: [p, q], color: .systemRed, width: 4, text: tool == .text ? "测试" : "1"))
  }
  let exported = doc.output()!
  try! exported.write(to: URL(fileURLWithPath: ".build/marks.png"))
  check(
    decode(exported)!.width == first.width && pixelBytes(decode(exported)!) != pixelBytes(first),
    "render annotations at full resolution")
  let hub = Hub.shared
  let rect = CGRect(x: 140, y: 270, width: 210, height: 240)
  weak var released: Pin?
  autoreleasepool {
    let p = hub.add(doc, at: rect, temporary: false)
    released = p
    check(p.panel.isVisible, "floating panel visible")
    p.reveal()
    let screen = CGRect(x: -1440, y: -180, width: 1440, height: 860)
    for size in [CGSize(width: 384, height: 46), CGSize(width: 480, height: 84)] {
      for x in [-1440, -1100, -90] {
        let pin = CGRect(x: x, y: 140, width: 74, height: 64)
        let frame = PaletteLayout.frame(for: pin, size: size, screen: screen)
        check(frame.maxY == pin.minY - 8 && screen.contains(frame), "below pin and inside screen")
      }
      let low = CGRect(x: -800, y: -169, width: 180, height: 80)
      check(
        PaletteLayout.frame(for: low, size: size, screen: screen).minY > low.maxY,
        "dock fallback above pin")
      let tall = PaletteLayout.frame(for: screen, size: size, screen: screen)
      check(screen.contains(tall) && tall.minY < screen.minY + 16, "full-height pin bottom inset")
    }
    @MainActor func captureBar(_ name: String) {
      guard let bar = p.panel.childWindows?.first, let view = bar.contentView,
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      else { fatalError("palette missing") }
      check(view.subviews.allSatisfy { view.bounds.contains($0.frame) }, "toolbar controls visible")
      view.cacheDisplay(in: view.bounds, to: rep)
      try! rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: ".build/" + name + ".png"))
    }
    captureBar("compact")
    p.edit()
    check(p.panel.childWindows?.count == 1, "single annotation toolbar")
    captureBar("toolbar")
    p.activateText(hint: false)
    captureBar("text-toolbar")
    let target = CGPoint(x: 210, y: 407)
    p.beginLabel(at: target)
    guard let field = p.subviews.compactMap({ $0 as? LabelEditor }).first else {
      fatalError("inline editor missing")
    }
    check(p.panel.firstResponder === field, "editor accepts input")
    field.insertText("请看这里\nPinImg", replacementRange: NSRange(location: NSNotFound, length: 0))
    p.finishLabel()
    check(p.snapshot.sheet.marks.last?.text == "请看这里\nPinImg", "multiline Chinese input")
    let result = p.snapshot.sheet.output()!
    try! result.write(to: URL(fileURLWithPath: ".build/text-output.png"))
    check(result != exported, "text included in PNG")
    p.beginLabel(at: target)
    let revised = p.subviews.compactMap({ $0 as? LabelEditor }).first!
    check(revised.string == "请看这里\nPinImg", "existing label hit test")
    let defaults = UserDefaults.standard
    let previousFont = defaults.object(forKey: "annotation.font")
    let previousStyle = defaults.object(forKey: "annotation.sketch")
    defer {
      defaults.set(previousFont, forKey: "annotation.font")
      defaults.set(previousStyle, forKey: "annotation.sketch")
    }
    let originalMark = revised.draft
    let item = NSMenuItem()
    item.tag = CaptionFont.available.firstIndex { $0.name != originalMark.captionFont.name } ?? 0
    let chosen = CaptionFont.available[item.tag]
    p.selectFont(item)
    check(revised.font?.fontName == chosen.font(size: 20).fontName
      && AnnotationPreferences.font.name == chosen.name, "switch font during input")
    item.tag = originalMark.sketch ? 1 : 0
    p.selectStyle(item)
    check(revised.draft.sketch != originalMark.sketch && p.panel.firstResponder === revised,
      "switch style without interrupting input")
    p.finishLabel()
    check(p.snapshot.sheet.marks.last?.captionFont.name == chosen.name
      && p.snapshot.sheet.output() != result, "style-only change exported")
    p.undoMark()
    check(p.snapshot.sheet.output() == result, "undo restores styled PNG")
    p.beginLabel(at: target)
    let next = p.subviews.compactMap({ $0 as? LabelEditor }).first!
    next.string = "第二版"
    p.finishLabel()
    check(
      p.snapshot.sheet.marks.count == doc.marks.count + 1
        && p.snapshot.sheet.marks.last?.text == "第二版", "revise same label")
    p.beginLabel(at: target)
    p.finishLabel(false)
    check(p.snapshot.sheet.marks.last?.text == "第二版", "cancel preserves label")
    p.choose(.arrow)
    p.endMode()
    p.toggleMini()
    check(p.panel.frame.width < rect.width, "collapse")
    p.toggleMini()
    check(p.panel.frame.size == rect.size, "restore size")
    p.togglePass()
    check(p.passthrough, "click-through")
    p.togglePass()
    hub.togglePins()
    check(!p.panel.isVisible, "hide all")
    hub.togglePins()
    check(p.panel.isVisible, "show all")
    hub.close(p, remember: false)
  }
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.35))
  check(released == nil && hub.pins.isEmpty, "no retained pin after close")
  footprint("baseline")
  for batch in 1...10 {
    autoreleasepool {
      for i in 0..<5 {
        autoreleasepool {
          let full = bitmap(3024, 1964) { c in
            c.draw(page(i * 10 + batch), in: CGRect(x: 0, y: 0, width: 3024, height: 1964))
          }!
          let p = hub.add(
            Sheet(full)!, at: CGRect(x: 100 + i * 26, y: 150 + i * 26, width: 480, height: 312),
            temporary: false)
          p.panel.displayIfNeeded()
        }
      }
      RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
      footprint("5 panels \(batch)")
      for p in hub.pins { hub.close(p, remember: false) }
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
    footprint("after close \(batch)")
    print("windows", NSApp.windows.count)
    fflush(stdout)
  }
  let shortcuts = Shortcuts()
  print("Shortcut conflicts:", shortcuts.conflicts.map { $0.name })
  shortcuts.clear()
  print("All checks passed")
}
