import AppKit

// Keep row samples at native vertical resolution. Discard the horizontal edges
// to avoid scrollbar and border movement. All offsets are top-to-bottom pixels.
struct Rows {
  static let columns = 64
  let height: Int
  let values: [UInt8]
  init?(_ image: CGImage) {
    let count = Self.columns
    let h = image.height
    var buffer = [UInt8](repeating: 0, count: count * h)
    let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
      guard
        let c = CGContext(
          data: raw.baseAddress, width: count, height: h, bitsPerComponent: 8, bytesPerRow: count,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { return false }
      c.interpolationQuality = .low
      c.draw(image, in: CGRect(x: -2, y: 0, width: count + 4, height: h))
      return true
    }
    guard ok else { return nil }
    height = h
    values = buffer
  }
  func offset(to next: Rows) -> Int? {
    guard height == next.height, height >= 100 else { return nil }
    if values == next.values { return 0 }
    var best = Double.infinity
    var second = Double.infinity
    var shift = 0
    let n = Self.columns
    for dy in 0...height * 3 / 4 {
      let overlap = height - dy
      let step = max(1, overlap / 80)
      var err = 0
      var count = 0
      for row in stride(from: 0, to: overlap, by: step) {
        let i = (row + dy) * n
        let j = row * n
        for x in stride(from: 0, to: n, by: 2) {
          err += abs(Int(values[i + x]) - Int(next.values[j + x]))
          count += 1
        }
        if err > 4 * 32 * (overlap / step + 1) { break }
      }
      let score = Double(err) / Double(count)
      if score < best {
        second = best
        best = score
        shift = dy
      } else if score < second {
        second = score
      }
    }
    guard best < 2.7, second > best * 1.35 + 0.12 else { return nil }
    // Validate the full overlap, including rows missed by the sampling pass.
    var total = 0
    var ink = 0
    let rows = height - shift
    for i in 0..<(n * rows) {
      let a = Int(values[i + shift * n])
      let b = Int(next.values[i])
      total += abs(a - b)
      if i >= n && abs(b - Int(next.values[i - n])) > 8 { ink += 1 }
    }
    guard total < 3 * n * rows, ink > n else { return nil }
    return shift
  }
}

struct Stitch {
  enum Outcome: Equatable {
    case appended(Int)
    case unchanged, uncertain, limit
  }
  var width = 0, height = 0
  private var previous: Rows?
  private var tiles = [(Int, Data)]()
  private var bytes = 0
  mutating func append(_ image: CGImage) -> Outcome {
    guard fits(image.width, image.height), let rows = Rows(image) else { return .limit }
    var delta = image.height
    if let previous {
      guard width == image.width, let dy = previous.offset(to: rows) else { return .uncertain }
      if dy == 0 { return .unchanged }
      delta = dy
    }
    guard fits(image.width, height + delta),
      let part = image.cropping(
        to: CGRect(x: 0, y: image.height - delta, width: image.width, height: delta)),
      let data = png(part), bytes + data.count <= 48 * 1024 * 1024
    else { return .limit }
    previous = rows
    width = image.width
    height += delta
    bytes += data.count
    tiles.append((delta, data))
    return .appended(delta)
  }
  func merge() -> CGImage? {
    var success = true
    let result = bitmap(width, height) { ctx in
      var y = height
      for (h, tile) in tiles {
        y -= h
        autoreleasepool {
          guard let image = decode(tile) else {
            success = false
            return
          }
          ctx.draw(image, in: CGRect(x: 0, y: y, width: width, height: h))
        }
      }
    }
    return success ? result : nil
  }
}

@MainActor final class ScrollSession {
  let source: Source
  let area: CGRect
  private let panel = Floating(CGRect(x: 0, y: 0, width: 318, height: 100))
  private let status = label("正在准备…", 13)
  private let detail = label("请缓慢向下滚动，保留部分重叠", 11)
  private let thumb = NSImageView(frame: CGRect(x: 9, y: 8, width: 60, height: 84))
  private var stream = Stitch()
  private var running = true
  private var paused = false
  private var limit = false
  private var revision = 0
  private var task: Task<Void, Never>?
  private var miniature: NSImage?
  init(_ source: Source, area: CGRect) {
    self.source = source
    self.area = area
    let view = darkView(panel.frame.size)
    status.frame = CGRect(x: 80, y: 69, width: 230, height: 19)
    detail.frame = CGRect(x: 80, y: 48, width: 234, height: 17)
    detail.textColor = NSColor(white: 0.8, alpha: 1)
    thumb.imageScaling = .scaleProportionallyUpOrDown
    view.addSubview(status)
    view.addSubview(detail)
    view.addSubview(thumb)
    let buttons: [(String, String, (ScrollSession) -> Void)] = [
      ("checkmark.circle.fill", "完成", { $0.finish() }), ("pause.circle", "暂停或继续", { $0.toggle() }),
      ("arrow.counterclockwise", "从当前位置重新开始", { $0.restart() }),
      ("xmark.circle", "取消", { $0.cancel() }),
    ]
    for (i, opt) in buttons.enumerated() {
      let b = ActionButton(opt.0, opt.1) { [weak self] in if let self { opt.2(self) } }
      b.frame = CGRect(x: 78 + i * 58, y: 7, width: 55, height: 32)
      if i == 0 { b.selected = true }
      view.addSubview(b)
    }
    panel.contentView = view
    panel.isMovableByWindowBackground = true
    let screen = NSScreen.screens.first { $0.frame == source.screen }?.visibleFrame ?? source.screen
    let x =
      area.maxX + 330 < screen.maxX
      ? area.maxX + 8 : (area.minX - 330 > screen.minX ? area.minX - 326 : screen.maxX - 330)
    panel.setFrameOrigin(
      fitOrigin(CGRect(x: x, y: area.maxY - 108, width: 318, height: 100), in: screen).origin)
  }
  func start() {
    panel.orderFrontRegardless()
    task = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        guard let self, self.running else { return }
        if !self.paused && !self.limit {
          let revision = self.revision
          do {
            let image = try await self.source.frame(self.area)
            if self.running && !self.paused && revision == self.revision { self.consume(image) }
          } catch {
            if self.running {
              self.paused = true
              self.status.stringValue = "采集失败，请点继续重试"
            }
          }
        }
        try? await Task.sleep(nanoseconds: 145_000_000)
      }
    }
  }
  private func consume(_ image: CGImage) {
    switch stream.append(image) {
    case .appended(let h):
      status.stringValue = "长截图    \(stream.width) × \(stream.height)"
      detail.stringValue = "缓慢下滚  ·  点 ✓ 完成贴图"
      updateThumb(image, h: h)
    case .uncertain: detail.stringValue = "未匹配，请回滚少许或重新开始"
    case .limit:
      limit = true
      status.stringValue = "已达上限，请结束截图"
    case .unchanged: break
    }
  }
  private func updateThumb(_ image: CGImage, h: Int) {
    let scale = min(120 / CGFloat(stream.width), 168 / CGFloat(stream.height))
    let w = max(1, Int(CGFloat(stream.width) * scale))
    let height = max(1, Int(CGFloat(stream.height) * scale))
    let delta = max(1, Int(CGFloat(h) * scale))
    guard
      let part = image.cropping(
        to: CGRect(x: 0, y: image.height - h, width: image.width, height: h)),
      let result = bitmap(
        w, height,
        draw: { ctx in
          miniature?.draw(in: CGRect(x: 0, y: delta, width: w, height: max(0, height - delta)))
          ctx.draw(part, in: CGRect(x: 0, y: 0, width: w, height: delta))
        })
    else { return }
    miniature = NSImage(cgImage: result, size: .zero)
    thumb.image = miniature
  }
  private func toggle() {
    guard !limit else { return }
    paused.toggle()
    revision += 1
    status.stringValue = paused ? "已暂停" : "长截图    \(stream.width) × \(stream.height)"
  }
  private func restart() {
    revision += 1
    stream = Stitch()
    miniature = nil
    thumb.image = nil
    paused = false
    limit = false
    status.stringValue = "重新采集…"
  }
  func cancel() {
    running = false
    task?.cancel()
    task = nil
    panel.close()
    Hub.shared.scroll = nil
  }
  func finish() {
    guard stream.height > 0 else {
      Hub.shared.toast("尚未获取画面")
      return
    }
    cancel()
    guard let image = stream.merge() else {
      Hub.shared.toast("无法合成长图")
      return
    }
    let height = CGFloat(image.height) / source.scale
    let rect = CGRect(x: area.minX, y: area.maxY - height, width: area.width, height: height)
    Hub.shared.received(image, at: rect, kind: .scroll)
  }
}
extension Hub {
  func beginScroll(_ source: Source, area: CGRect) {
    let session = ScrollSession(source, area: area)
    scroll = session
    session.start()
  }
}
