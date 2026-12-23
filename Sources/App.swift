import AppKit
import Darwin
import ServiceManagement

@MainActor final class Hub: NSObject, NSApplicationDelegate, NSMenuDelegate {
  static let shared = Hub()
  private var status: NSStatusItem!
  private var launcher: NSPanel?
  private var keys: Shortcuts!
  private var settings: SettingsWindow?
  private var toastPanel: Floating?
  private var toastWork: DispatchWorkItem?
  private var recent: Snapshot?
  private var expiry: DispatchWorkItem?
  private var pressure: DispatchSourceMemoryPressure?
  private(set) var pins: [Pin] = []
  private var hidden = false
  let reader = Reader()
  var selector: RegionSelector?
  var scroll: ScrollSession?
  var capturing = false
  private let defaults = UserDefaults.standard

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    status.button?.image = symbol("pin.square", "PinImg")
    status.button?.toolTip = "PinImg · 截图与贴图"
    let menu = NSMenu()
    menu.delegate = self
    status.menu = menu
    keys = Shortcuts()
    // Standard text editing shortcuts for the annotation entry field.
    let edit = NSMenu(title: "编辑")
    for (title, action, key) in [
      ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
      ("撤销", "undo:", "z"),
    ] {
      edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
    }
    let main = NSMenu()
    let application = NSMenuItem()
    main.addItem(application)
    application.submenu = NSMenu()
    application.submenu?.addItem(
      withTitle: "PinImg 设置…", action: #selector(showSettings), keyEquivalent: ","
    ).target = self
    let item = NSMenuItem()
    main.addItem(item)
    item.submenu = edit
    NSApp.mainMenu = main
    let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    p.setEventHandler { [weak self] in self?.clearRecent() }
    p.resume()
    pressure = p
    if !keys.conflicts.isEmpty { toast("部分快捷键已占用 · 从 PinImg 菜单调整") }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    // A menu-bar app may be hidden behind the notch. Never enter a modal
    // menu tracking loop while Launch Services is reopening the app.
    if let settings, settings.isVisible { settings.present() } else { showLauncher() }
    return true
  }

  private func showLauncher() {
    let window =
      launcher
      ?? NSPanel(
        contentRect: CGRect(x: 0, y: 0, width: 326, height: 314),
        styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
    if launcher == nil {
      window.title = "PinImg"
      window.isReleasedWhenClosed = false
      window.isFloatingPanel = true
      window.hidesOnDeactivate = false
      window.center()
      launcher = window
    }
    let v = NSView(frame: CGRect(x: 0, y: 0, width: 326, height: 314))
    let icon = NSImageView(frame: CGRect(x: 16, y: 249, width: 48, height: 48))
    icon.image = NSApp.applicationIconImage
    v.addSubview(icon)
    let title = NSTextField(labelWithString: "截图与贴图")
    title.font = .systemFont(ofSize: 17, weight: .semibold)
    title.frame = CGRect(x: 73, y: 274, width: 225, height: 22)
    v.addSubview(title)
    let hint = NSTextField(labelWithString: "也可以从菜单栏的图钉图标打开")
    hint.font = .systemFont(ofSize: 12)
    hint.textColor = .secondaryLabelColor
    hint.frame = CGRect(x: 73, y: 253, width: 245, height: 18)
    v.addSubview(hint)
    let gear = NSButton(
      image: symbol("gearshape", "设置与快捷键")!, target: self, action: #selector(showSettings))
    gear.isBordered = false
    gear.toolTip = "设置与快捷键  ⌘,"
    gear.frame = CGRect(x: 278, y: 263, width: 30, height: 30)
    v.addSubview(gear)
    for c in Command.allCases.prefix(6) {
      let y = 244 - 33 * c.rawValue
      let button = NSButton(title: c.name, target: self, action: #selector(quickAction(_:)))
      button.tag = c.rawValue
      button.bezelStyle = .rounded
      button.frame = CGRect(x: 16, y: y, width: 171, height: 30)
      v.addSubview(button)
      let key = NSTextField(
        labelWithString: keys.conflicts.contains(c)
          ? "已占用" : (keys.binding(for: c)?.display ?? "未设置"))
      key.font = .systemFont(ofSize: 14, weight: .medium)
      key.alignment = .right
      key.frame = CGRect(x: 189, y: y + 5, width: 109, height: 20)
      v.addSubview(key)
    }
    let demo = NSButton(title: "体验示例贴图", target: self, action: #selector(quickAction(_:)))
    demo.frame = CGRect(x: 16, y: 10, width: 171, height: 30)
    demo.tag = 0
    v.addSubview(demo)
    let more = NSButton(title: "全部操作…", target: self, action: #selector(quickAction(_:)))
    more.frame = CGRect(x: 190, y: 10, width: 120, height: 30)
    more.tag = -1
    v.addSubview(more)
    window.contentView = v
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  @objc private func quickAction(_ sender: NSButton) {
    let tag = sender.tag
    if tag == -1 {
      let menu = NSMenu()
      menuNeedsUpdate(menu)
      menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
      return
    }
    launcher?.orderOut(nil)
    if tag == 0 { demo() } else if let c = Command(rawValue: tag) { perform(c) }
  }
  func applicationWillTerminate(_ notification: Notification) {
    reader.cancel()
    scroll?.cancel()
    keys.clear()
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) {
    selector?.cancel()
    scroll?.cancel()
    if !hidden { for p in pins { p.show() } }
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func addItem(_ title: String, _ action: Selector?, _ icon: String? = nil, tag: Int = 0)
      -> NSMenuItem
    {
      let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      item.target = self
      item.tag = tag
      if let icon { item.image = symbol(icon, title) }
      return item
    }
    let header = addItem("PinImg    ·    \(pins.count) 张贴图", nil)
    header.isEnabled = false
    if scroll != nil {
      _ = addItem("完成长截图", #selector(finishScroll), "checkmark.circle")
      _ = addItem("取消长截图", #selector(cancelScroll), "xmark.circle")
      menu.addItem(.separator())
    }
    for c in [Command.capture, .instant, .paste, .scroll, .ocr, .full, .toggle, .restore, .recover]
    {
      if c == .toggle { menu.addItem(.separator()) }
      let binding = keys.conflicts.contains(c) ? "已占用" : keys.binding(for: c)?.display ?? ""
      let name = c == .toggle ? (hidden ? "显示全部贴图" : "隐藏全部贴图") : c.name
      let item = addItem(
        name + (binding.isEmpty ? "" : "     " + binding), #selector(menuAction(_:)),
        c.icon, tag: c.rawValue)
      switch c {
      case .recover: item.isEnabled = pins.contains { $0.passthrough }
      case .toggle: item.isEnabled = !pins.isEmpty
      case .restore: item.isEnabled = recent != nil
      case .paste: break
      default: item.isEnabled = !capturing && scroll == nil
      }
    }
    menu.autoenablesItems = false
    menu.addItem(.separator())
    _ = addItem("体验示例贴图", #selector(demo), "photo")
    let settingsItem = addItem("设置与快捷键…", #selector(showSettings), "gearshape")
    settingsItem.keyEquivalent = ","
    _ = addItem("使用说明", #selector(helpPanel), "questionmark.circle")
    menu.addItem(.separator())
    _ = addItem("退出 PinImg", #selector(quit), "power")
  }
  @objc private func finishScroll() { scroll?.finish() }
  @objc private func cancelScroll() { scroll?.cancel() }
  @objc private func quit() { NSApp.terminate(nil) }
  @objc private func toggleLogin() {
    do {
      let service = SMAppService.mainApp
      if service.status == .enabled {
        try service.unregister()
      } else if service.status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
      } else {
        try service.register()
      }
    } catch { toast("设置失败 · \(error.localizedDescription)") }
  }
  @objc private func toggleRemember() {
    defaults.set(!defaults.bool(forKey: "noRestore"), forKey: "noRestore")
    if defaults.bool(forKey: "noRestore") { clearRecent() }
  }
  @objc private func helpPanel() {
    let a = NSAlert()
    a.messageText = "PinImg  ·  0.1.5"
    a.informativeText = """
      框选即贴  ·  松手置顶，双击缩小或恢复。
      普通截图  ·  单击窗口或拖选，回车复制，⌘T 固定。
      贴图操作  ·  滚轮缩放，⌥ 滚轮调透明度，右键更多。
      批注  ·  E 开关工具，⌥ 拖动贴图，⌘Z 撤销。
      文字  ·  按 T 后点图输入，回车确认，⇧ 回车换行，双击改字。
      识字  ·  O 识别，拖选文字行复制，⌘C 复制全部。
      保存  ·  ⌘S 保存 PNG，⌘W 关闭，Esc 退出当前模式。
      长截图  ·  避开固定栏，缓慢下滚，点 ✓ 完成。
      穿透后可从菜单栏取消。所有图片和识别均在本机处理。
      """
    NSApp.activate(ignoringOtherApps: true)
    a.runModal()
  }
  @objc private func showSettings() {
    launcher?.orderOut(nil)
    if settings == nil {
      let window = SettingsWindow(shortcuts: keys)
      window.onRemember = { [weak self] in self?.toggleRemember() }
      window.onLogin = { [weak self] in self?.toggleLogin() }
      window.onClose = { [weak self] in self?.settings = nil }
      settings = window
    }
    settings?.present()
  }
  @objc private func menuAction(_ sender: NSMenuItem) {
    if let c = Command(rawValue: sender.tag) { perform(c) }
  }
  func perform(_ command: Command) {
    guard NSApp.modalWindow == nil else { return }
    switch command {
    case .capture: capture(.normal)
    case .instant: capture(.instant)
    case .full: capture(.full)
    case .paste: paste()
    case .toggle: togglePins()
    case .scroll: if let scroll { scroll.finish() } else { capture(.scroll) }
    case .ocr: capture(.ocr)
    case .restore:
      if let snapshot = recent {
        clearRecent()
        place(snapshot)
      } else {
        toast("没有可恢复的贴图")
      }
    case .recover:
      if hidden { togglePins() }
      for p in pins where p.passthrough { p.togglePass() }
    }
  }
  @objc func demo() {
    guard let screen = NSScreen.underMouse,
      let img = textImage("PinImg   ·   贴图试用\n\n拖动移动，滚轮缩放，双击收起。\n按 E 批注，按 O 提取中英文。\n用 ⌥ + 滚轮调节透明度。")
    else { return }
    let size = CGSize(width: img.width / 2, height: img.height / 2)
    let r = CGRect(
      x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2,
      width: size.width, height: size.height)
    received(img, at: r, kind: .instant)
    pins.last?.reveal()
  }
  private func paste() {
    guard let screen = NSScreen.underMouse else { return }
    let pb = NSPasteboard.general
    var img: CGImage?
    if let type = pb.availableType(from: [.png, .tiff, NSPasteboard.PasteboardType("public.jpeg")]),
      let data = pb.data(forType: type)
    {
      img = decode(data)
    } else if let text = pb.string(forType: .string), !text.isEmpty {
      guard text.count <= 10000 else {
        toast("请复制更短的文字")
        return
      }
      img = textImage(text)
    }
    guard let image = img else {
      toast("请先复制图片或文字，图片限 2400 万像素")
      return
    }
    let p = NSEvent.mouseLocation
    let w = CGFloat(image.width) / screen.backingScaleFactor
    let h = CGFloat(image.height) / screen.backingScaleFactor
    received(image, at: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), kind: .instant)
  }
  @discardableResult func add(_ doc: Sheet, at rect: CGRect, temporary: Bool) -> Pin {
    let screen = NSScreen.screens.max { a, b in
      let r = a.frame.intersection(rect)
      let s = b.frame.intersection(rect)
      return r.width * r.height < s.width * s.height
    }
    let area = screen?.visibleFrame ?? rect
    let factor = min(1, area.width / rect.width, area.height / rect.height)
    var frame = rect
    frame.size = CGSize(width: rect.width * factor, height: rect.height * factor)
    frame.origin.y = rect.maxY - frame.height
    return place(
      Snapshot(
        sheet: doc, frame: fitOrigin(frame, in: area), natural: rect.size, alpha: 1, expanded: nil),
      temporary: temporary)
  }
  @discardableResult private func place(_ snapshot: Snapshot, temporary: Bool = false) -> Pin {
    if hidden { togglePins() }
    let p = Pin(snapshot, temporary: temporary)
    pins.append(p)
    p.show()
    return p
  }
  func togglePins() {
    guard !pins.isEmpty else {
      toast("暂无贴图")
      return
    }
    hidden.toggle()
    for p in pins { if hidden { p.hide() } else { p.show() } }
  }
  private func clearRecent() {
    expiry?.cancel()
    expiry = nil
    recent = nil
  }
  func close(_ p: Pin, remember: Bool) {
    if remember { clearRecent() }
    if remember && !defaults.bool(forKey: "noRestore")
      && p.snapshot.sheet.data.count < 16 * 1024 * 1024
    {
      recent = p.snapshot
      let work = DispatchWorkItem { [weak self] in self?.recent = nil }
      expiry = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }
    pins.removeAll { $0 === p }
    p.dispose()
    if pins.isEmpty { hidden = false }
  }
  func toast(_ message: String) {
    guard let a = NSScreen.underMouse?.visibleFrame else { return }
    toastWork?.cancel()
    toastPanel?.close()
    let text = label(message)
    let width = min(a.width, text.frame.width + 34)
    let panel = Floating(CGRect(x: a.midX - width / 2, y: a.minY + 58, width: width, height: 40))
    let view = darkView(panel.frame.size)
    text.frame = CGRect(x: 12, y: 11, width: width - 24, height: 19)
    text.alignment = .center
    view.addSubview(text)
    panel.contentView = view
    panel.level = .screenSaver
    panel.ignoresMouseEvents = true
    toastPanel = panel
    panel.orderFrontRegardless()
    let work = DispatchWorkItem { [weak self] in
      self?.toastPanel?.close()
      self?.toastPanel = nil
    }
    toastWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
  }
}

@main struct PinImg {
  @MainActor static func main() {
    if CommandLine.arguments.contains("--ocr-worker") {
      do { try runOCRWorker() } catch { exit(1) }
      return
    }
    #if TESTING
      if CommandLine.arguments.contains("--self-test") {
        runTests()
        return
      }
    #endif
    signal(SIGPIPE, SIG_IGN)
    let app = NSApplication.shared
    let delegate = Hub.shared
    app.delegate = delegate
    app.run()
  }
}
