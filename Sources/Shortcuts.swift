import AppKit
import Carbon

enum Command: Int, CaseIterable {
  case capture = 1
  case instant, paste, toggle, scroll, ocr, restore, recover, full
  var name: String {
    switch self {
    case .capture: return "截图与批注"
    case .instant: return "框选即贴"
    case .paste: return "剪贴板贴图"
    case .toggle: return "隐藏或显示全部"
    case .scroll: return "滚动长截图"
    case .ocr: return "截图识字"
    case .restore: return "恢复上张贴图"
    case .recover: return "取消全部鼠标穿透"
    case .full: return "截取当前屏幕"
    }
  }
  var pref: String { "shortcut.\(rawValue)" }
  var binding: Binding? {
    if let data = UserDefaults.standard.data(forKey: pref) {
      return try? JSONDecoder().decode(Binding.self, from: data)
    }
    guard rawValue <= 6 else { return nil }
    return Binding(
      code: UInt32([18, 19, 20, 21, 23, 22][rawValue - 1]),
      modifiers: UInt32(controlKey | optionKey), key: String(rawValue))
  }
}
struct Binding: Codable {
  let code: UInt32
  let modifiers: UInt32
  let key: String
  var display: String {
    var s = ""
    for (flag, label) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
    where modifiers & UInt32(flag) != 0 { s += label }
    return s + key
  }
}
@MainActor final class Shortcuts {
  private var handler: EventHandlerRef?
  private var tokens = [EventHotKeyRef]()
  var conflicts = Set<Command>()
  init() {
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ in
        var key = EventHotKeyID()
        guard let event,
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
            MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr, key.signature == 0x5049_4D47,
          let cmd = Command(rawValue: Int(key.id))
        else { return OSStatus(eventNotHandledErr) }
        DispatchQueue.main.async { Hub.shared.perform(cmd) }
        return noErr
      }, 1, &type, nil, &handler)
    register()
  }
  func clear() {
    for ref in tokens { UnregisterEventHotKey(ref) }
    tokens.removeAll()
    conflicts.removeAll()
  }
  func register() {
    clear()
    for cmd in Command.allCases {
      guard let b = cmd.binding else { continue }
      var ref: EventHotKeyRef?
      let code = RegisterEventHotKey(
        b.code, b.modifiers, EventHotKeyID(signature: 0x5049_4D47, id: UInt32(cmd.rawValue)),
        GetApplicationEventTarget(), 0, &ref)
      if code == noErr, let ref { tokens.append(ref) } else { conflicts.insert(cmd) }
    }
  }
  func record(_ cmd: Command) {
    clear()
    let a = NSAlert()
    a.messageText = cmd.name
    a.informativeText = "按下新的组合键，包含 ⌃、⌥ 或 ⌘，再加一个字母或数字。"
    let field = NSTextField(labelWithString: cmd.binding?.display ?? "未设置")
    field.frame = CGRect(x: 0, y: 0, width: 250, height: 32)
    field.font = .systemFont(ofSize: 21, weight: .medium)
    a.accessoryView = field
    a.addButton(withTitle: "保存").isEnabled = false
    a.addButton(withTitle: "取消")
    a.addButton(withTitle: "清除")
    var choice: Binding?
    let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
      if e.keyCode == 53 || e.keyCode == 36 { return e }
      let flags = e.modifierFlags
      var mods: UInt32 = 0
      if flags.contains(.command) { mods |= UInt32(cmdKey) }
      if flags.contains(.control) { mods |= UInt32(controlKey) }
      if flags.contains(.option) { mods |= UInt32(optionKey) }
      guard mods != 0, let k = e.characters(byApplyingModifiers: [])?.uppercased(), k.count == 1,
        k.range(of: "^[A-Z0-9]$", options: .regularExpression) != nil
      else {
        NSSound.beep()
        return nil
      }
      if flags.contains(.shift) { mods |= UInt32(shiftKey) }
      let binding = Binding(code: UInt32(e.keyCode), modifiers: mods, key: k)
      choice = binding
      field.stringValue = binding.display
      a.buttons.first?.isEnabled = true
      return nil
    }
    NSApp.activate(ignoringOtherApps: true)
    let result = a.runModal()
    if let monitor { NSEvent.removeMonitor(monitor) }
    let defaults = UserDefaults.standard
    let old = defaults.data(forKey: cmd.pref)
    if result == .alertFirstButtonReturn, let choice {
      defaults.set(try? JSONEncoder().encode(choice), forKey: cmd.pref)
    }
    if result == .alertThirdButtonReturn { defaults.set(Data(), forKey: cmd.pref) }
    register()
    if result == .alertFirstButtonReturn && !conflicts.isEmpty {
      let duplicate = Command.allCases.contains {
        $0 != cmd && $0.binding?.display == choice?.display
      }
      if conflicts.contains(cmd) || duplicate {
        defaults.set(old, forKey: cmd.pref)
        register()
        Hub.shared.toast("快捷键已被占用，已恢复原设置")
      }
    }
  }
}
