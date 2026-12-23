import AppKit
import ServiceManagement

private final class SettingsCanvas: NSView {
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    NSColor(ink: dark ? 0x1D1D20 : 0xF4F5F8).setFill()
    bounds.fill()
  }
}

private final class SettingsCard: NSView {
  override var isFlipped: Bool { true }
  var rowCount = 1
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 13, yRadius: 13)
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    (dark ? NSColor(ink: 0x2B2B2F) : NSColor.white).setFill()
    path.fill()
    NSColor.labelColor.withAlphaComponent(0.10).setStroke()
    path.lineWidth = 0.65
    path.stroke()
    NSColor.labelColor.withAlphaComponent(0.12).setFill()
    for i in 1..<rowCount {
      let y = bounds.height * CGFloat(i) / CGFloat(rowCount)
      CGRect(x: 47, y: y, width: bounds.width - 62, height: 0.5).fill()
    }
  }
}

// A single focusable control spans the row so the user can click either
// the action name or the keys. The clear/reset buttons are separate targets.
private final class KeyRow: ActionButton {
  let command: Command
  let tint: NSColor
  var binding: Binding?
  var conflict = false
  let clearKey: ActionButton
  let resetKey: ActionButton

  init(_ cmd: Command, color: NSColor, owner: SettingsWindow) {
    command = cmd
    tint = color
    clearKey = ActionButton("xmark.circle", "清除「\(cmd.name)」") { [weak owner] in
      owner?.change(nil, for: cmd)
    }
    resetKey = ActionButton("arrow.counterclockwise", "恢复「\(cmd.name)」的默认快捷键") { [weak owner] in
      owner?.change(cmd.defaultBinding, for: cmd)
    }
    super.init(cmd.icon, "录入「\(cmd.name)」快捷键") { [weak owner] in owner?.select(cmd) }
    image = nil
    for button in [clearKey, resetKey] {
      button.contentTintColor = .secondaryLabelColor
      button.setAccessibilityLabel(button.toolTip)
    }
  }
  required init?(coder: NSCoder) { fatalError() }
  override func updateColor() { needsDisplay = true }
  override func draw(_ dirtyRect: NSRect) {
    let y = bounds.midY
    let active = selected
    if active || hover {
      (active
        ? NSColor.controlAccentColor.withAlphaComponent(0.12)
        : NSColor.labelColor.withAlphaComponent(0.045)).setFill()
      NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 3), xRadius: 8, yRadius: 8).fill()
    }
    func text(
      _ value: String, _ font: NSFont, _ color: NSColor, at x: CGFloat, centered: Bool = false
    ) {
      let str = NSAttributedString(
        string: value, attributes: [.font: font, .foregroundColor: color])
      let size = str.size()
      str.draw(
        at: CGPoint(x: x - (centered ? size.width / 2 : 0), y: (y - size.height / 2).rounded()))
    }
    if let glyph = symbol(command.icon, command.name)?.withSymbolConfiguration(
      .init(pointSize: 14, weight: .medium).applying(.init(hierarchicalColor: tint)))
    {
      let size = glyph.size
      glyph.draw(
        in: CGRect(
          x: 22 - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height),
        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    text(command.name, .systemFont(ofSize: 13, weight: .medium), .labelColor, at: 43)
    let right = bounds.maxX - 9
    if active || binding == nil {
      let width: CGFloat = active ? 118 : 78
      let rect = CGRect(x: right - width, y: y - 12, width: width, height: 24)
      let shape = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
      (active ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.055)).setFill()
      shape.fill()
      text(
        active ? "按下组合键…" : "点击设置", .systemFont(ofSize: 12, weight: .medium),
        active ? .white : .secondaryLabelColor, at: rect.midX, centered: true)
    } else if let binding {
      var x = right
      for key in binding.display.reversed() {
        let rect = CGRect(x: x - 26, y: y - 11.5, width: 26, height: 23)
        let shape = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        NSColor.labelColor.withAlphaComponent(0.055).setFill()
        shape.fill()
        NSColor.labelColor.withAlphaComponent(0.13).setStroke()
        shape.lineWidth = 0.7
        shape.stroke()
        text(
          String(key), .systemFont(ofSize: 13, weight: .medium), .labelColor, at: rect.midX,
          centered: true)
        x -= 30
      }
      if conflict {
        text("已占用", .systemFont(ofSize: 11, weight: .medium), .systemRed, at: x - 48)
      }
    }
  }
}

@MainActor final class SettingsWindow: NSWindow, NSWindowDelegate {
  private let shortcuts: Shortcuts
  private let groups: [(String, [Command], NSColor)] = [
    ("截图与识别", [.capture, .scroll, .ocr, .full], .systemBlue),
    ("贴图", [.instant, .paste, .toggle, .restore, .recover], .systemPurple),
  ]
  private var order: [Command] { groups.flatMap { $0.1 } }
  private var rows = [Command: KeyRow]()
  private let hint = NSTextField(labelWithString: "")
  private let batch = NSButton()
  private let reset = NSButton()
  private let remember = NSSwitch()
  private let login = NSSwitch()
  private let loginLabel = NSTextField(labelWithString: "登录时启动")
  private(set) var recording: Command?
  private(set) var continuous = false
  var onRemember: (() -> Void)?
  var onLogin: (() -> Void)?
  var onClose: (() -> Void)?

  init(shortcuts: Shortcuts) {
    self.shortcuts = shortcuts
    let width: CGFloat = 552
    let room = NSScreen.main?.visibleFrame.height ?? 800
    let rowHeight = min(42, max(34, floor((room - 320) / 9)))
    let height = 277 + rowHeight * 9
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    super.init(
      contentRect: rect, styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    title = "PinImg 设置"
    delegate = self
    let view = SettingsCanvas(frame: rect)
    contentView = view
    func label(_ name: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 13, bold: Bool = true) {
      let l = NSTextField(labelWithString: name)
      l.font = .systemFont(ofSize: size, weight: bold ? .semibold : .regular)
      l.frame = CGRect(x: x, y: y, width: 260, height: ceil(size * 1.6))
      view.addSubview(l)
    }
    func button(
      _ b: NSButton, _ title: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ action: Selector
    ) {
      b.title = title
      b.bezelStyle = .rounded
      b.target = self
      b.action = action
      b.frame = CGRect(x: x, y: y, width: w, height: 31)
      view.addSubview(b)
    }
    label("全局快捷键", 24, 12, size: 21)
    button(batch, "连续录入", width - 141, 12, 120, #selector(toggleBatch))
    batch.image = symbol("keyboard", "连续录入")
    batch.imagePosition = .imageLeading
    batch.imageHugsTitle = true
    batch.bezelColor = .controlAccentColor
    hint.frame = CGRect(x: 24, y: 46, width: width - 48, height: 20)
    hint.font = .systemFont(ofSize: 12)
    view.addSubview(hint)
    var y: CGFloat = 76
    for (title, commands, tint) in groups {
      label(title, 25, y)
      y += 22
      let card = SettingsCard(
        frame: CGRect(x: 22, y: y, width: width - 44, height: rowHeight * CGFloat(commands.count)))
      card.rowCount = commands.count
      view.addSubview(card)
      for (index, cmd) in commands.enumerated() {
        let row = KeyRow(cmd, color: tint, owner: self)
        let top = CGFloat(index) * rowHeight
        row.frame = CGRect(x: 4, y: top, width: card.bounds.width - 70, height: rowHeight)
        card.addSubview(row)
        rows[cmd] = row
        for (offset, button) in [row.resetKey, row.clearKey].enumerated() {
          button.frame = CGRect(
            x: card.bounds.width - 63 + CGFloat(offset * 27), y: top + rowHeight / 2 - 13,
            width: 26, height: 26)
          card.addSubview(button)
        }
      }
      y += card.bounds.height + 14
    }
    label("通用", 25, y)
    y += 22
    let general = SettingsCard(frame: CGRect(x: 22, y: y, width: width - 44, height: 46))
    view.addSubview(general)
    loginLabel.frame = CGRect(x: 15, y: 14, width: 156, height: 19)
    general.addSubview(loginLabel)
    let recent = NSTextField(labelWithString: "保留最近关闭的贴图 60 秒")
    recent.frame = CGRect(x: 260, y: 14, width: 184, height: 19)
    general.addSubview(recent)
    for (toggle, x, name) in [(login, 181, "登录时启动"), (remember, 454, recent.stringValue)] {
      toggle.controlSize = .small
      toggle.frame = CGRect(x: x, y: 11, width: 40, height: 24)
      toggle.target = self
      toggle.action = #selector(toggleGeneral(_:))
      toggle.setAccessibilityLabel(name)
      general.addSubview(toggle)
    }
    button(reset, "恢复默认快捷键…", 18, height - 46, 144, #selector(restoreAll))
    let done = NSButton()
    button(done, "完成", width - 108, height - 46, 90, #selector(finish))
    done.keyEquivalent = "\r"
    center()
    refresh()
  }

  func present() {
    stopRecording()
    refresh()
    NSApp.activate(ignoringOtherApps: true)
    makeKeyAndOrderFront(nil)
  }

  private func refresh(_ message: String? = nil, error: Bool = false) {
    for (cmd, row) in rows {
      let binding = shortcuts.binding(for: cmd)
      row.binding = binding
      row.conflict = shortcuts.conflicts.contains(cmd)
      row.selected = cmd == recording
      row.clearKey.isHidden = binding == nil
      row.resetKey.isHidden = binding == cmd.defaultBinding || cmd.defaultBinding == nil
      row.setAccessibilityLabel(
        cmd.name + "，" + (row.selected ? "正在录入" : binding?.display ?? "未设置"))
    }
    batch.title = continuous ? "结束录入" : "连续录入"
    reset.isEnabled = order.contains { shortcuts.binding(for: $0) != $0.defaultBinding }
    remember.state = UserDefaults.standard.bool(forKey: "noRestore") ? .off : .on
    let state = SMAppService.mainApp.status
    login.state = state == .enabled ? .on : .off
    loginLabel.stringValue = state == .requiresApproval ? "前往系统设置允许启动" : "登录时启动"
    let conflict = !shortcuts.conflicts.isEmpty && recording == nil
    hint.textColor = error || (message == nil && conflict) ? .systemRed : .secondaryLabelColor
    if let message {
      hint.stringValue = message
    } else if recording != nil {
      hint.stringValue = "按 ⌃、⌥ 或 ⌘ 加字母或数字。Tab 跳过，Delete 清除，Esc 结束。"
    } else if conflict {
      hint.stringValue = "标红的快捷键被占用，点击对应行重新录入。"
    } else {
      hint.stringValue = "点击任意一行修改，自动保存。⌃ Control    ⌥ Option    ⇧ Shift    ⌘ Command"
    }
  }

  func select(_ cmd: Command) {
    shortcuts.clear()
    recording = cmd
    refresh()
  }
  @objc func toggleBatch() {
    if continuous {
      stopRecording()
    } else {
      continuous = true
      select(recording ?? order[0])
    }
  }
  private func stopRecording() {
    guard recording != nil else { return }
    recording = nil
    continuous = false
    shortcuts.register()
    refresh()
  }
  private func advance(from cmd: Command, reverse: Bool = false) {
    let i = order.firstIndex(of: cmd)! + (reverse ? -1 : 1)
    if order.indices.contains(i) { select(order[i]) } else { stopRecording() }
  }
  func change(_ binding: Binding?, for cmd: Command) {
    if let error = shortcuts.assign(binding, to: cmd) {
      if recording != nil { shortcuts.clear() }
      refresh(error, error: true)
      return
    }
    if continuous && cmd == recording {
      advance(from: cmd)
    } else {
      recording = nil
      continuous = false
      refresh()
    }
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if recording != nil && event.type == .keyDown {
      sendEvent(event)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  override func sendEvent(_ event: NSEvent) {
    guard event.type == .keyDown, let cmd = recording else {
      super.sendEvent(event)
      return
    }
    guard !event.isARepeat else { return }
    switch event.keyCode {
    case 53: stopRecording()
    case 48: advance(from: cmd, reverse: event.modifierFlags.contains(.shift))
    case 51, 117: change(nil, for: cmd)
    default:
      guard let binding = Binding.recorded(event) else {
        refresh("请按住 Control、Option 或 Command，再按一个字母或数字。Esc 结束。", error: true)
        return
      }
      change(binding, for: cmd)
    }
  }
  @objc private func toggleGeneral(_ sender: NSSwitch) {
    stopRecording()
    if sender === login { onLogin?() } else { onRemember?() }
    refresh()
  }
  @objc private func restoreAll() {
    stopRecording()
    let a = NSAlert()
    a.messageText = "恢复默认快捷键？"
    a.informativeText = "将重置全部 9 项快捷键，其他偏好保持不变。"
    a.addButton(withTitle: "恢复默认")
    a.addButton(withTitle: "取消")
    a.beginSheetModal(for: self) { [weak self] result in
      guard let self, result == .alertFirstButtonReturn else { return }
      let error = self.shortcuts.restoreDefaults()
      self.refresh(error, error: error != nil)
    }
  }
  @objc private func finish() { close() }
  func windowDidResignKey(_ notification: Notification) { stopRecording() }
  func windowWillClose(_ notification: Notification) {
    stopRecording()
    onClose?()
  }
  func windowDidBecomeKey(_ notification: Notification) { refresh() }
  override func cancelOperation(_ sender: Any?) { close() }
}
