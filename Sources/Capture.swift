import AppKit
import ScreenCaptureKit

enum CaptureKind { case normal, instant, full, scroll, ocr }
extension NSScreen {
  var displayID: CGDirectDisplayID? {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
  }
  static var underMouse: NSScreen? {
    screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? main
  }
}
func captureRect(_ area: CGRect, screen: CGRect) -> CGRect {
  CGRect(
    x: area.minX - screen.minX, y: screen.maxY - area.maxY, width: area.width, height: area.height)
}
struct Source {
  let filter: SCContentFilter
  let screen: CGRect
  let scale: CGFloat
  func frame(_ area: CGRect) async throws -> CGImage {
    let config = SCStreamConfiguration()
    config.showsCursor = false
    config.sourceRect = captureRect(area, screen: screen)
    config.width = Int((area.width * scale).rounded())
    config.height = Int((area.height * scale).rounded())
    guard fits(config.width, config.height) else { throw CaptureError.large }
    return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
  }
}
enum CaptureError: LocalizedError {
  case large, missing
  var errorDescription: String? { self == .large ? "选区过大，请缩小范围" : "无法找到显示器，请重试" }
}

final class RegionSelector: NSView {
  private var frozen: CGImage?
  private let panel: Floating
  private let source: Source
  private let kind: CaptureKind
  private let windows: [SCWindow]
  private var anchor: CGPoint?
  private var hover: SCWindow?
  private var rect: CGRect = .zero
  private let top: CGFloat
  init(_ source: Source, kind: CaptureKind, windows: [SCWindow], image: CGImage) {
    self.source = source
    self.kind = kind
    self.windows = windows
    frozen = image
    top = NSScreen.screens.first?.frame.maxY ?? 0
    panel = Floating(source.screen, key: true)
    super.init(frame: CGRect(origin: .zero, size: source.screen.size))
    panel.contentView = self
    panel.level = .screenSaver
    panel.hasShadow = false
    panel.acceptsMouseMovedEvents = true
    panel.makeKeyAndOrderFront(nil)
    panel.makeFirstResponder(self)
    updateHover()
  }
  required init?(coder: NSCoder) { fatalError() }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  private func updateHover() {
    guard kind != .scroll else { return }
    let p = NSEvent.mouseLocation
    hover = windows.first { $0.frame.contains(CGPoint(x: p.x, y: top - p.y)) }
    if let r = hover?.frame {
      rect = CGRect(
        x: r.minX - source.screen.minX, y: top - r.maxY - source.screen.minY, width: r.width,
        height: r.height
      ).intersection(bounds)
    } else {
      rect = .zero
    }
    needsDisplay = true
  }
  override func mouseMoved(with event: NSEvent) { if anchor == nil { updateHover() } }
  override func mouseDown(with event: NSEvent) {
    updateHover()
    anchor = convert(event.locationInWindow, from: nil)
  }
  override func mouseDragged(with event: NSEvent) {
    guard let a = anchor else { return }
    let q = convert(event.locationInWindow, from: nil)
    if hypot(a.x - q.x, a.y - q.y) < 3 && hover != nil { return }
    hover = nil
    rect = box(a, q).integral.intersection(bounds)
    needsDisplay = true
  }
  override func mouseUp(with event: NSEvent) {
    guard anchor != nil else { return }
    anchor = nil
    if let hover {
      cancel()
      Hub.shared.window(
        hover, origin: CGPoint(x: hover.frame.minX, y: top - hover.frame.maxY), scale: source.scale,
        kind: kind)
      return
    }
    guard rect.width >= 5, rect.height >= 5 else { return }
    let location = rect.offsetBy(dx: source.screen.minX, dy: source.screen.minY)
    if kind == .scroll {
      guard rect.height * source.scale >= 100, rect.width * source.scale >= 60 else {
        Hub.shared.toast("请框选更大的滚动区域")
        return
      }
      cancel()
      Hub.shared.beginScroll(source, area: location)
      return
    }
    let px = captureRect(location, screen: source.screen).applying(
      .init(scaleX: source.scale, y: source.scale))
    guard let image = frozen?.cropping(to: px) else {
      cancel()
      return
    }
    cancel()
    Hub.shared.received(image, at: location, kind: kind, region: source)
  }
  override func rightMouseDown(with event: NSEvent) { cancel() }
  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      cancel()
    } else if event.keyCode == 36, let image = frozen, kind != .scroll {
      cancel()
      Hub.shared.received(image, at: source.screen, kind: kind)
    }
  }
  func cancel() {
    frozen = nil
    panel.orderOut(nil)
    panel.contentView = nil
    panel.close()
    Hub.shared.selector = nil
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext, let image = frozen else { return }
    ctx.draw(image, in: bounds)
    NSColor.black.withAlphaComponent(0.38).setFill()
    bounds.fill()
    if !rect.isEmpty {
      ctx.saveGState()
      ctx.clip(to: rect)
      ctx.draw(image, in: bounds)
      ctx.restoreGState()
      NSColor.systemBlue.setStroke()
      let border = NSBezierPath(rect: rect)
      border.lineWidth = 2
      border.stroke()
      for p in [
        CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY),
        CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY),
      ] {
        NSColor.white.setFill()
        NSBezierPath(ovalIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)).fill()
      }
    }
    let action: String
    switch kind {
    case .scroll: action = "框选滚动内容，请避开固定标题栏"
    case .instant: action = "框选即贴"
    case .ocr: action = "框选识别文字"
    default: action = "拖动框选 · 单击截窗口 · 回车全屏"
    }
    let dim =
      rect.isEmpty ? "" : "   \(Int(rect.width*source.scale)) × \(Int(rect.height*source.scale))"
    let text = NSAttributedString(
      string: action + dim + "   ·   Esc 取消",
      attributes: [
        .font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white,
      ])
    let size = text.size()
    let pill = CGRect(
      x: (bounds.width - size.width) / 2 - 15, y: bounds.maxY - 86, width: size.width + 30,
      height: 36)
    NSColor(white: 0.1, alpha: 0.9).setFill()
    NSBezierPath(roundedRect: pill, xRadius: 12, yRadius: 12).fill()
    text.draw(at: CGPoint(x: pill.minX + 15, y: pill.midY - size.height / 2))
  }
}

extension Hub {
  func capture(_ kind: CaptureKind) {
    if selector != nil {
      selector?.cancel()
      return
    }
    guard !capturing, scroll == nil, let screen = NSScreen.underMouse else { return }
    guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
      explainPermission()
      return
    }
    capturing = true
    Task { @MainActor in
      defer { capturing = false }
      do {
        try await Task.sleep(nanoseconds: 140_000_000)
        let content = try await SCShareableContent.excludingDesktopWindows(
          false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == screen.displayID })
        else { throw CaptureError.missing }
        let mine = content.applications.filter { $0.processID == getpid() }
        let filter = SCContentFilter(
          display: display, excludingApplications: mine, exceptingWindows: [])
        let source = Source(filter: filter, screen: screen.frame, scale: screen.backingScaleFactor)
        let image = try await source.frame(screen.frame)
        if kind == .full {
          received(image, at: screen.frame, kind: kind)
          return
        }
        let list = content.windows.filter {
          $0.isOnScreen && $0.windowLayer == 0 && $0.owningApplication?.processID != getpid()
            && $0.frame.width > 25 && $0.frame.height > 25
        }
        let order =
          (CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]])?
          .compactMap { $0[kCGWindowNumber as String] as? UInt32 } ?? []
        let map = Dictionary(uniqueKeysWithValues: list.map { ($0.windowID, $0) })
        let windows = order.isEmpty ? list : order.compactMap { map[$0] }
        selector = RegionSelector(source, kind: kind, windows: windows, image: image)
      } catch { toast("截图失败 · \(error.localizedDescription)") }
    }
  }
  func window(_ window: SCWindow, origin: CGPoint, scale: CGFloat, kind: CaptureKind) {
    capturing = true
    Task { @MainActor in
      defer { capturing = false }
      do {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        guard fits(config.width, config.height) else { throw CaptureError.large }
        let image = try await SCScreenshotManager.captureImage(
          contentFilter: filter, configuration: config)
        received(image, at: CGRect(origin: origin, size: window.frame.size), kind: kind)
      } catch { toast(error.localizedDescription) }
    }
  }
  func received(_ image: CGImage, at area: CGRect, kind: CaptureKind, region: Source? = nil) {
    guard let doc = Sheet(image) else {
      toast("图片过大或编码失败")
      return
    }
    let p = add(doc, at: area, temporary: kind != .instant && kind != .scroll)
    if let region, kind == .normal, image.height >= 100, image.width >= 60 {
      p.scrollRegion = (region, area)
      p.endMode()
    }
    if kind == .ocr { p.ocr() }
  }
  func explainPermission() {
    let a = NSAlert()
    a.messageText = "允许 PinImg 截取屏幕"
    a.informativeText = "请在系统设置的「隐私与安全性 → 屏幕与系统录音」中允许 PinImg，再按系统提示重新打开。剪贴板贴图不需要此权限。"
    a.addButton(withTitle: "打开系统设置")
    a.addButton(withTitle: "稍后")
    NSApp.activate(ignoringOtherApps: true)
    if a.runModal() == .alertFirstButtonReturn {
      NSWorkspace.shared.open(
        URL(
          string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
  }
}
