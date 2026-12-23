import AppKit
import Carbon

@MainActor func checkSettings() {
  let suite = "PinImgTests.shortcuts." + UUID().uuidString
  let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let old = Binding(code: 18, modifiers: UInt32(controlKey), key: "1")
  defaults.set(try! JSONEncoder().encode(old), forKey: Command.capture.pref)
  defaults.set(Data(), forKey: Command.full.pref)
  let keys = Shortcuts(defaults: defaults)
  defer { keys.clear() }
  let window = SettingsWindow(shortcuts: keys)
  window.makeKeyAndOrderFront(nil)
  check(
    keys.binding(for: .capture) == old && keys.binding(for: .full) == nil,
    "legacy shortcut preferences")
  @MainActor func preview(_ name: String, _ style: NSAppearance.Name) {
    window.appearance = NSAppearance(named: style)
    let view = window.contentView!
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try! bitmap.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: ".build/" + name + ".png"))
  }
  @MainActor func key(_ code: UInt16, _ text: String, flags: NSEvent.ModifierFlags = []) {
    let event = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text,
      charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
    window.sendEvent(event)
  }
  preview("settings", .aqua)
  window.toggleBatch()
  check(window.recording == .capture, "start continuous recording")
  preview("settings-dark", .darkAqua)
  key(0, "a")
  check(
    window.recording == .capture && keys.binding(for: .capture) == old, "ignore unmodified letters")
  key(20, "3", flags: [.control, .option])
  check(
    window.recording == .capture && keys.binding(for: .capture) == old,
    "reject duplicate without losing old binding")
  key(0, "a", flags: [.control, .option, .shift])
  check(
    window.recording == .scroll && keys.binding(for: .capture)?.code == 0,
    "save and advance to next shortcut")
  key(48, "\t")
  check(window.recording == .ocr, "skip a row")
  key(48, "\t", flags: [.shift])
  check(window.recording == .scroll, "previous row")
  key(51, "\u{7f}")
  check(keys.binding(for: .scroll) == nil && window.recording == .ocr, "clear and advance")
  key(53, "\u{1b}")
  check(
    !window.continuous && window.recording == nil
      && keys.binding(for: .ocr) == Command.ocr.defaultBinding,
    "escape preserves untouched bindings")
  window.select(.paste)
  window.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
  check(window.recording == nil, "leaving settings cancels recording")
  let rows = window.contentView!.subviews.flatMap { $0.subviews }.compactMap { $0 as? ActionButton }
  let controls = rows.filter { $0.toolTip?.hasPrefix("录入「") == true }
  check(controls.count == Command.allCases.count, "all actions have a clickable recorder")
  controls.first { $0.toolTip == "录入「截取当前屏幕」快捷键" }!.run()
  check(window.recording == .full, "click row to record")
  key(11, "b", flags: [.control, .option, .shift])
  check(
    window.recording == nil && keys.binding(for: .full)?.code == 11, "single shortcut auto-save")
  rows.first { $0.toolTip == "清除「截取当前屏幕」" }!.run()
  check(keys.binding(for: .full) == nil, "clear custom binding")
  let saved = keys.binding(for: .capture)
  let singleError = keys.assign(Command.capture.defaultBinding, to: .capture)
  check(
    keys.binding(for: .capture) == (singleError == nil ? Command.capture.defaultBinding : saved),
    "single reset respects occupied keys")
  let before = Command.allCases.map { keys.binding(for: $0) }
  let resetError = keys.restoreDefaults()
  let expected = resetError == nil ? Command.allCases.map(\.defaultBinding) : before
  check(
    Command.allCases.map { keys.binding(for: $0) } == expected, "restore all defaults atomically")
  print("Reset result:", resetError ?? "success")
  window.select(.recover)
  window.close()
  check(window.recording == nil, "closing settings ends recording")
}
