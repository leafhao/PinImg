import AppKit

struct Snapshot {
  var sheet: Sheet
  var frame: CGRect
  var natural: CGSize
  var alpha: CGFloat
  var expanded: CGRect?
}

final class Pin: NSView {
  let panel: Floating
  private let bar = Floating(.zero)
  private var sheet: Sheet
  private let natural: CGSize
  private var preview: CGImage?
  private var cachedWidth = 0
  private var showTools = false
  private var mode: Tool? { didSet { window?.invalidateCursorRects(for: self) } }
  private var editor: LabelEditor?
  // Interleave text revisions with normal append-only drawing operations.
  private var edits: [(depth: Int, index: Int, old: Mark)] = []
  private var drawing = false
  private var dragStart: CGPoint?
  private var dragFrame: CGRect = .zero
  private var expanded: CGRect?
  private var resizeWork: DispatchWorkItem?
  private var hideWork: DispatchWorkItem?
  private var lines = [Line]()
  private var selection: CGRect?
  private var startSelection: CGPoint?
  private var busy = false
  private var status = label("")
  private var hub: Hub { Hub.shared }
  var scrollRegion: (Source, CGRect)?
  var temporary: Bool
  var passthrough: Bool { panel.ignoresMouseEvents }
  var snapshot: Snapshot {
    Snapshot(
      sheet: sheet, frame: panel.frame, natural: natural, alpha: panel.alphaValue,
      expanded: expanded)
  }
  init(_ snapshot: Snapshot, temporary: Bool = false) {
    sheet = snapshot.sheet
    natural = snapshot.natural
    expanded = snapshot.expanded
    panel = Floating(snapshot.frame, key: true)
    self.temporary = temporary
    super.init(frame: CGRect(origin: .zero, size: snapshot.frame.size))
    panel.contentView = self
    panel.alphaValue = snapshot.alpha
    panel.title = "PinImg 贴图"
    panel.isMovable = false
    panel.level = .init(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 2)
    bar.level = panel.level
    bar.title = "PinImg 工具"
    autoresizingMask = [.width, .height]
    wantsLayer = true
    layer?.borderWidth = 1
    layer?.borderColor = NSColor.black.withAlphaComponent(0.22).cgColor
  }
  required init?(coder: NSCoder) { fatalError() }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  var area: CGRect { (panel.screen ?? NSScreen.main)?.visibleFrame ?? panel.frame }
  func show() {
    if !NSScreen.screens.contains(where: { $0.frame.intersects(panel.frame) }) {
      panel.setFrame(fitOrigin(panel.frame, in: area), display: false)
    }
    refresh()
    panel.orderFrontRegardless()
    if temporary {
      panel.makeKey()
      panel.makeFirstResponder(self)
      reveal()
    } else if !lines.isEmpty || showTools || busy {
      reveal()
    }
  }
  func hide() {
    finishLabel()
    dismissBar()
    panel.orderOut(nil)
    preview = nil
    cachedWidth = 0
    resizeWork?.cancel()
    resizeWork = nil
  }
  func dispose() {
    if hub.reader.owner === self { hub.reader.cancel() }
    hide()
    panel.contentView = nil
    panel.close()
    bar.contentView = nil
    bar.close()
  }
  func refresh() {
    let side = min(
      max(sheet.size.width, sheet.size.height),
      max(bounds.width, bounds.height) * panel.backingScaleFactor)
    let target = max(1, Int(side.rounded(.up)))
    if preview == nil || target != cachedWidth {
      preview = decode(sheet.data, maxSide: target)
      cachedWidth = target
    }
    needsDisplay = true
  }
  func afterResize() {
    resizeWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.panel.isVisible else { return }
      self.refresh()
    }
    resizeWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    if bar.isVisible {
      positionBar()
      updateStatus()
    }
  }
  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    afterResize()
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let cg = NSGraphicsContext.current?.cgContext, let image = preview else { return }
    cg.saveGState()
    cg.scaleBy(x: bounds.width / sheet.size.width, y: bounds.height / sheet.size.height)
    sheet.draw(image, in: cg, excluding: editor?.index)
    cg.restoreGState()
    if !lines.isEmpty {
      for l in lines {
        let r = l.rect(in: bounds.size)
        let chosen = selection?.intersects(r) ?? false
        NSColor.systemBlue.withAlphaComponent(chosen ? 0.32 : 0.09).setFill()
        r.fill()
        NSColor.systemBlue.withAlphaComponent(0.72).setFill()
        CGRect(x: r.minX, y: r.minY, width: r.width, height: 1).fill()
      }
      if let selection {
        NSColor.systemBlue.setStroke()
        NSBezierPath(rect: selection).stroke()
      }
    }
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach { removeTrackingArea($0) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self,
        userInfo: nil))
  }
  override func mouseEntered(with event: NSEvent) { reveal() }
  override func mouseExited(with event: NSEvent) { deferHide() }
  private func deferHide() {
    hideWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.bar.isVisible, !self.temporary, self.mode == nil, !self.showTools,
        self.lines.isEmpty, !self.busy
      else { return }
      let p = NSEvent.mouseLocation
      if self.bar.frame.insetBy(dx: -5, dy: -6).contains(p) {
        self.deferHide()
      } else if !self.panel.frame.contains(p) {
        self.dismissBar()
      }
    }
    hideWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: work)
  }
  private func dismissBar() {
    hideWork?.cancel()
    if bar.parent != nil { panel.removeChildWindow(bar) }
    bar.orderOut(nil)
  }
  func reveal() {
    guard panel.isVisible, !passthrough else { return }
    hideWork?.cancel()
    if !bar.isVisible { rebuild() }
    if bar.parent == nil { panel.addChildWindow(bar, ordered: .above) }
    bar.orderFrontRegardless()
  }
  private func positionBar() {
    bar.setFrameOrigin(
      PaletteLayout.frame(for: panel.frame, size: bar.frame.size, screen: area).origin)
  }
  private func updateStatus() {
    let scale = Int((panel.frame.width / natural.width * 100).rounded())
    status.stringValue = busy ? "识别中…" : !lines.isEmpty ? "选文字" : "\(scale)%"
  }
  private var currentColor: NSColor {
    editor?.draft.color ?? Ink.palette[AnnotationPreferences.color].color
  }
  private var currentTextSize: Int {
    if let draft = editor?.draft, let size = Ink.typeScales.firstIndex(of: draft.typeScale) {
      return size
    }
    return AnnotationPreferences.textSize
  }
  private var currentFont: CaptionFont { editor?.draft.captionFont ?? AnnotationPreferences.font }
  private var currentSketch: Bool { editor?.draft.sketch ?? AnnotationPreferences.sketch }
  private func fontMenu() {
    let menu = NSMenu()
    for (index, font) in CaptionFont.available.enumerated() {
      let item = NSMenuItem(title: font.title, action: #selector(selectFont(_:)), keyEquivalent: "")
      item.target = self
      item.tag = index
      item.attributedTitle = NSAttributedString(
        string: font.title + "    你好 123", attributes: [.font: font.font(size: 17)])
      item.state = currentFont.name == font.name ? .on : .off
      menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }
  @objc func selectFont(_ item: NSMenuItem) {
    let choice = CaptionFont.available[item.tag]
    AnnotationPreferences.font = choice
    editor?.draft.captionFont = choice
    applyStyle()
  }
  private func styleMenu() {
    let menu = NSMenu()
    for (i, name) in ["手绘", "规整"].enumerated() {
      let item = menu.addItem(
        withTitle: name, action: #selector(selectStyle(_:)), keyEquivalent: "")
      item.tag = i
      item.target = self
      item.state = currentSketch == (i == 0) ? .on : .off
    }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }
  @objc func selectStyle(_ item: NSMenuItem) {
    AnnotationPreferences.sketch = item.tag == 0
    editor?.draft.sketch = AnnotationPreferences.sketch
    applyStyle()
  }
  private func applyStyle() {
    layoutEditor()
    if let editor {
      panel.makeKey()
      panel.makeFirstResponder(editor)
    }
    // Keep the swatches on other open pins in sync with their next stroke.
    for pin in hub.pins where pin.showTools && pin.bar.isVisible {
      pin.rebuild()
    }
  }

  private func rebuild() {
    let editing = showTools
    let width: CGFloat = editing ? 480 : (scrollRegion == nil ? 384 : 416)
    let v = PaletteView(width: width, editing: editing)
    bar.setContentSize(v.frame.size)
    bar.contentView = v
    var x: CGFloat = 8
    var y: CGFloat = v.frame.height - 39
    func separator() {
      v.divide(at: x + 5)
      x += 10
    }
    @discardableResult
    func button(
      _ icon: String, _ title: String, face: PaletteButton.Face? = nil, slot: CGFloat = 32,
      _ block: @escaping (Pin) -> Void
    ) -> PaletteButton {
      let b = PaletteButton(
        face ?? .glyph(icon), title: title, frame: CGRect(x: x, y: y, width: slot, height: 32)
      ) { [weak self] in
        if let self { block(self) }
      }
      v.addSubview(b)
      x += slot
      return b
    }
    func pinAction() {
      let icon =
        temporary
        ? "pin"
        : (expanded == nil
          ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
      button(icon, temporary ? "固定贴图  ⌘T" : "收起或展开  双击") {
        $0.temporary ? $0.keep() : $0.toggleMini()
      }
    }
    func undo() {
      button("arrow.uturn.backward", "撤销  ⌘Z") { $0.undoMark() }.isEnabled = !sheet.marks.isEmpty
    }
    func export() {
      button("doc.on.doc", "复制  ⌘C") { $0.copyContent() }
      button("square.and.arrow.down", "保存 PNG  ⌘S") { $0.save() }
    }
    if editing {
      for tool in [Tool.pen, .arrow, .rect, .oval, .text, .number, .mosaic, .cover] {
        button(tool.symbol, tool == .text ? "文字  T" : tool.rawValue) { $0.choose(tool) }.selected =
          mode == tool
      }
      separator()
      undo()
      pinAction()
      export()
      x = width - 70
      button("checkmark", "完成批注  E", face: .done, slot: 62) { $0.endMode() }
      y = 4
      let textMode = mode == .text
      x = textMode ? 8 : 14
      v.styleDividers = textMode ? [215, 315] : [256, 382]
      let selectedColor = currentColor
      let selectedSize = textMode ? currentTextSize : AnnotationPreferences.stroke
      for (i, ink) in Ink.palette.enumerated() {
        let b = button("", ink.name, face: .swatch(ink.color), slot: textMode ? 25 : 29) { p in
          AnnotationPreferences.color = i
          p.editor?.draft.color = ink.color
          p.applyStyle()
        }
        b.selected = selectedColor == ink.color
        b.isEnabled = mode != .cover && mode != .mosaic
        b.alphaValue = b.isEnabled ? 1 : 0.38
      }
      x = textMode ? 222 : 266
      for (i, weight) in Ink.strokes.enumerated() {
        let b = button(
          "", textMode ? ["小号", "中号", "大号"][i] : ["细", "中", "粗"][i],
          face: textMode ? .size(i) : .weight(weight), slot: textMode ? 29 : 36
        ) { p in
          if textMode {
            AnnotationPreferences.textSize = i
            p.editor?.draft.width = weight * p.sheet.size.width / p.bounds.width
            p.editor?.draft.typeScale = Ink.typeScales[i]
          } else {
            AnnotationPreferences.stroke = i
          }
          p.applyStyle()
        }
        b.selected = selectedSize == i
        b.isEnabled = mode != .cover
      }
      if textMode {
        x = 320
        button("", "选择字体", face: .font(currentFont), slot: 90) { $0.fontMenu() }
      }
      x = textMode ? 410 : 390
      button("", "手绘或规整", face: .style(currentSketch), slot: textMode ? 64 : 80) { $0.styleMenu() }
    } else {
      status = label("", 11)
      status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
      status.textColor = NSColor(ink: 0xC8CBD4)
      status.frame = CGRect(x: 6, y: 15, width: 51, height: 16)
      status.alignment = .center
      v.addSubview(status)
      updateStatus()
      x = 57
      separator()
      pinAction()
      button("pencil.and.outline", "批注  E") { $0.edit() }
      button("textformat", "添加文字  T") { $0.activateText() }
      undo()
      button(busy ? "stop.circle" : "text.viewfinder", busy ? "取消识别" : "提取文字  O") { $0.ocr() }
        .selected = busy || !lines.isEmpty
      if let (source, rect) = scrollRegion {
        let long = button("arrow.down.to.line", "从原选区开始滚动截图") { pin in
          guard pin.hub.scroll == nil else {
            pin.hub.toast("请先完成当前长截图")
            return
          }
          guard pin.sheet.marks.isEmpty else {
            pin.hub.toast("请先保存批注，再重新框选长截图")
            return
          }
          pin.closePin()
          pin.hub.beginScroll(source, area: rect)
        }
        long.isEnabled = sheet.marks.isEmpty
      }
      separator()
      export()
      button("ellipsis", "更多操作") { $0.menuAtCursor() }
      separator()
      button("xmark", "关闭  ⌘W") { $0.closePin() }
    }
    positionBar()
    bar.invalidateShadow()
  }

  private func keep() {
    temporary = false
    scrollRegion = nil
    endMode()
    dismissBar()
    panel.resignKey()
  }
  func closePin() {
    finishLabel()
    hub.close(self, remember: !temporary)
  }
  func togglePass() {
    if passthrough {
      panel.ignoresMouseEvents = false
      reveal()
      deferHide()
    } else {
      keep()
      panel.ignoresMouseEvents = true
      hub.toast("已穿透 · 从菜单栏恢复操作")
    }
  }
  func endMode() {
    finishLabel()
    if busy { hub.reader.cancel() }
    mode = nil
    showTools = false
    drawing = false
    lines = []
    selection = nil
    startSelection = nil
    needsDisplay = true
    if bar.isVisible {
      rebuild()
      deferHide()
    }
  }
  func edit() {
    if showTools {
      endMode()
      return
    }
    endMode()
    showTools = true
    mode = AnnotationPreferences.tool
    panel.makeKey()
    panel.makeFirstResponder(self)
    reveal()
    rebuild()
  }
  func choose(_ tool: Tool) {
    if tool == .text && mode != .text {
      activateText()
      return
    }
    finishLabel()
    mode = mode == tool ? nil : tool
    if let mode { AnnotationPreferences.tool = mode }
    rebuild()
  }
  func activateText(hint: Bool = true) {
    if hint && mode != .text { hub.toast("点图片输入文字 · 回车确认 · ⇧ 回车换行") }
    if !showTools { edit() }
    mode = .text
    AnnotationPreferences.tool = .text
    panel.makeKey()
    panel.makeFirstResponder(editor ?? self)
    reveal()
    rebuild()
    window?.invalidateCursorRects(for: self)
  }
  override func resetCursorRects() {
    if mode == .text {
      addCursorRect(bounds, cursor: .iBeam)
    } else if mode != nil {
      addCursorRect(bounds, cursor: .crosshair)
    }
  }
  private func labelIndex(at pixel: CGPoint) -> Int? {
    sheet.marks.indices.reversed().first {
      let m = sheet.marks[$0]
      return m.tool == .text && LabelLayout(mark: m, size: sheet.size).frame.contains(pixel)
    }
  }
  func beginLabel(at pixel: CGPoint) {
    finishLabel()
    let index = labelIndex(at: pixel)
    let mark: Mark
    if let index {
      mark = sheet.marks[index]
    } else {
      let size = AnnotationPreferences.textSize
      mark = Mark(
        tool: .text, points: [pixel], color: currentColor,
        width: Ink.strokes[size] * sheet.size.width / bounds.width,
        typeScale: Ink.typeScales[size])
    }
    let field = LabelEditor(mark, index: index)
    editor = field
    field.changed = { [weak self] in self?.layoutEditor() }
    field.finish = { [weak self] commit in self?.finishLabel(commit) }
    field.saveImage = { [weak self] in self?.save() }
    addSubview(field)
    layoutEditor()
    panel.makeKey()
    panel.makeFirstResponder(field)
    field.setSelectedRange(NSRange(location: (mark.text as NSString).length, length: 0))
    needsDisplay = true
    rebuild()
  }
  private func layoutEditor() {
    editor?.fit(in: sheet.size, scale: bounds.width / sheet.size.width)
  }
  func finishLabel(_ commit: Bool = true) {
    guard let field = editor else { return }
    if field.hasMarkedText() { field.unmarkText() }
    var mark = field.draft
    mark.text = field.string
    editor = nil
    panel.makeFirstResponder(self)
    field.removeFromSuperview()
    field.textContainer = nil
    if commit && !mark.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      if let index = field.index {
        let old = sheet.marks[index]
        if old.text != mark.text || old.width != mark.width || old.color != mark.color
          || old.captionFont.name != mark.captionFont.name || old.sketch != mark.sketch
          || old.typeScale != mark.typeScale
        {
          edits.append((sheet.marks.count, index, old))
          sheet.marks[index] = mark
        }
      } else {
        sheet.marks.append(mark)
      }
    }
    needsDisplay = true
    if bar.isVisible { rebuild() }
  }
  func undoMark() {
    if editor != nil {
      finishLabel(false)
      return
    }
    if let e = edits.last, e.depth == sheet.marks.count {
      sheet.marks[e.index] = e.old
      edits.removeLast()
      needsDisplay = true
      rebuild()
      return
    }
    if !sheet.marks.isEmpty {
      sheet.marks.removeLast()
      needsDisplay = true
      lines = []
      rebuild()
    }
  }
  func setReading(_ flag: Bool) {
    busy = flag
    if bar.isVisible { rebuild() }
  }
  func ocr() {
    if busy || !lines.isEmpty {
      endMode()
      return
    }
    endMode()
    reveal()
    guard let data = sheet.output() else {
      hub.toast("无法生成图片")
      return
    }
    hub.reader.start(self, data: data)
  }
  func showLines(_ result: [Line]) {
    lines = result
    selection = nil
    needsDisplay = true
    if panel.isVisible && !passthrough {
      reveal()
      rebuild()
      hub.toast("拖选文字行即可复制 · ⌘C 复制全部")
    }
  }
  func copyContent() {
    finishLabel()
    if !lines.isEmpty {
      copyText()
      return
    }
    guard let data = sheet.output() else {
      hub.toast("无法生成图片")
      return
    }
    let pb = NSPasteboard.general
    pb.clearContents()
    guard pb.setData(data, forType: .png) else {
      hub.toast("复制失败")
      return
    }
    if temporary { closePin() }
    hub.toast("图片已复制")
  }
  private func copyText() {
    let str = lines.filter { selection?.intersects($0.rect(in: bounds.size)) ?? true }.map(\.text)
      .joined(separator: "\n")
    guard !str.isEmpty else {
      selection = nil
      needsDisplay = true
      return
    }
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(str, forType: .string)
    hub.toast("已复制 \(str.count) 个字符")
  }
  func save() {
    finishLabel()
    let dialog = NSSavePanel()
    dialog.allowedContentTypes = [.png]
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy-MM-dd HH.mm.ss"
    dialog.nameFieldStringValue = "PinImg \(fmt.string(from:Date())).png"
    NSApp.activate(ignoringOtherApps: true)
    guard dialog.runModal() == .OK, let url = dialog.url else { return }
    guard let data = sheet.output() else {
      hub.toast("无法生成图片")
      return
    }
    do {
      try data.write(to: url, options: .atomic)
      if temporary { closePin() }
      hub.toast("已保存图片")
    } catch { hub.toast("保存失败 · \(error.localizedDescription)") }
  }
  private func point(_ event: NSEvent) -> CGPoint {
    let p = convert(event.locationInWindow, from: nil)
    return CGPoint(x: clamp(p.x, 0, bounds.width), y: clamp(p.y, 0, bounds.height))
  }
  private func original(_ event: NSEvent) -> CGPoint {
    let p = point(event)
    return CGPoint(
      x: p.x * sheet.size.width / bounds.width, y: p.y * sheet.size.height / bounds.height)
  }
  override func mouseDown(with event: NSEvent) {
    if editor != nil {
      finishLabel()
      return
    }
    panel.orderFrontRegardless()
    panel.makeKey()
    panel.makeFirstResponder(self)
    reveal()
    if !lines.isEmpty && !event.modifierFlags.contains(.option) {
      startSelection = point(event)
      selection = CGRect(origin: startSelection!, size: CGSize(width: 1, height: 1))
      needsDisplay = true
      return
    }
    if !event.modifierFlags.contains(.option) {
      let p = original(event)
      if mode == .text || (mode == nil && event.clickCount == 2 && labelIndex(at: p) != nil) {
        activateText(hint: false)
        beginLabel(at: p)
        return
      }
    }
    if let mode, !event.modifierFlags.contains(.option) {
      // Another open pin may have selected a different tool since our last stroke.
      AnnotationPreferences.tool = mode
      let p = original(event)
      var m = Mark(
        tool: mode, points: [p], color: currentColor,
        width: Ink.strokes[AnnotationPreferences.stroke] * sheet.size.width / bounds.width)
      switch mode {
      case .text: return
      case .number: m.text = String(sheet.marks.filter { $0.tool == .number }.count + 1)
      default: drawing = true
      }
      sheet.marks.append(m)
      needsDisplay = true
      rebuild()
      return
    }
    if event.clickCount == 2 {
      if temporary { keep() } else { toggleMini() }
      return
    }
    dragStart = NSEvent.mouseLocation
    dragFrame = panel.frame
  }
  override func mouseDragged(with event: NSEvent) {
    if let a = startSelection {
      selection = box(a, point(event)).insetBy(dx: -0.5, dy: -0.5)
      needsDisplay = true
      return
    }
    if drawing, !sheet.marks.isEmpty {
      let i = sheet.marks.count - 1
      if sheet.marks[i].tool != .pen { sheet.marks[i].points = [sheet.marks[i].points[0]] }
      sheet.marks[i].points.append(original(event))
      needsDisplay = true
      return
    }
    if let a = dragStart {
      let b = NSEvent.mouseLocation
      if a != b && scrollRegion != nil {
        scrollRegion = nil
        rebuild()
      }
      panel.setFrameOrigin(CGPoint(x: dragFrame.minX + b.x - a.x, y: dragFrame.minY + b.y - a.y))
      positionBar()
    }
  }
  override func mouseUp(with event: NSEvent) {
    if startSelection != nil {
      startSelection = nil
      copyText()
    }
    if drawing, let last = sheet.marks.last, last.tool != .pen, last.points.count == 1 {
      undoMark()
    }
    if dragStart != nil {
      if let old = expanded {
        expanded = old.offsetBy(
          dx: panel.frame.minX - dragFrame.minX, dy: panel.frame.minY - dragFrame.minY)
      }
      if let screen = panel.screen {
        panel.setFrame(keepReachable(panel.frame, in: screen.frame), display: true)
        positionBar()
      }
    }
    drawing = false
    dragStart = nil
    deferHide()
  }
  private func keepReachable(_ frame: CGRect, in area: CGRect) -> CGRect {
    var r = fitOrigin(frame, in: area)
    if frame.width > area.width {
      r.origin.x = clamp(frame.minX, area.maxX - frame.width, area.minX)
    }
    if frame.height > area.height {
      r.origin.y = clamp(frame.minY, area.maxY - frame.height, area.minY)
    }
    return r
  }
  func resize(_ factor: CGFloat, anchor: CGPoint) {
    finishLabel()
    let f = panel.frame
    // Allow panning a long image, while bounding the visible layer allocation.
    let sideLimit: CGFloat = 8000 / panel.backingScaleFactor
    let ratio = min(
      sideLimit / max(natural.width, natural.height),
      sqrt(10_000_000 / (natural.width * natural.height)) / panel.backingScaleFactor)
    let scale = clamp(factor, min(0.1, 54 / max(natural.width, natural.height)), min(8, ratio))
    let w = natural.width * scale
    let h = natural.height * scale
    let rect = CGRect(
      x: anchor.x - (anchor.x - f.minX) * w / f.width,
      y: anchor.y - (anchor.y - f.minY) * h / f.height, width: w, height: h)
    panel.setFrame(keepReachable(rect, in: area), display: true)
    afterResize()
  }
  func toggleMini() {
    endMode()
    if let old = expanded {
      expanded = nil
      panel.setFrame(fitOrigin(old, in: area), display: true)
      afterResize()
    } else {
      let f = panel.frame
      expanded = f
      resize(
        min(126 / max(natural.width, natural.height), f.width / natural.width * 0.48),
        anchor: CGPoint(x: f.midX, y: f.midY))
    }
  }
  override func scrollWheel(with event: NSEvent) {
    if event.momentumPhase != [] || drawing { return }
    let delta = clamp(
      event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.1), -0.35, 0.35)
    if event.modifierFlags.contains(.option) {
      panel.alphaValue = clamp(panel.alphaValue + delta, 0.15, 1)
      hub.toast("不透明度 \(Int(panel.alphaValue*100))%")
    } else {
      expanded = nil
      selection = nil
      resize(panel.frame.width / natural.width * exp(delta), anchor: NSEvent.mouseLocation)
    }
  }
  override func magnify(with event: NSEvent) {
    expanded = nil
    resize(
      panel.frame.width / natural.width * (1 + event.magnification), anchor: NSEvent.mouseLocation)
  }
  override func rightMouseDown(with event: NSEvent) { menuAtCursor() }
  private func menuAtCursor() {
    let menu = NSMenu()
    let options = ["复制图片", "保存 PNG…", "原始大小", "恢复不透明", "鼠标穿透", "隐藏所有贴图", "关闭"]
    for (i, title) in options.enumerated() {
      let item = menu.addItem(
        withTitle: title, action: #selector(contextAction(_:)), keyEquivalent: "")
      item.tag = i
      item.target = self
    }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }
  @objc private func contextAction(_ item: NSMenuItem) {
    switch item.tag {
    case 0:
      endMode()
      copyContent()
    case 1: save()
    case 2:
      expanded = nil
      resize(1, anchor: CGPoint(x: panel.frame.midX, y: panel.frame.midY))
    case 3: panel.alphaValue = 1
    case 4: togglePass()
    case 5: hub.togglePins()
    default: closePin()
    }
  }
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      if showTools || busy || !lines.isEmpty {
        endMode()
      } else if temporary {
        closePin()
      } else {
        dismissBar()
        panel.resignKey()
      }
      return
    }
    let key = event.charactersIgnoringModifiers?.lowercased()
    if event.modifierFlags.contains(.command) {
      switch key {
      case "c": copyContent()
      case "s": save()
      case "z": undoMark()
      case "t": keep()
      case "w": closePin()
      default: super.keyDown(with: event)
      }
    } else if key == "t" {
      activateText()
    } else if key == "e" {
      edit()
    } else if key == "o" {
      ocr()
    } else if event.keyCode == 36 {
      copyContent()
    } else {
      super.keyDown(with: event)
    }
  }
}
