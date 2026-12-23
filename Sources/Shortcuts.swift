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
  var icon: String {
    switch self {
    case .capture: return "viewfinder"
    case .instant: return "pin"
    case .paste: return "clipboard"
    case .toggle: return "eye"
    case .scroll: return "arrow.down.to.line"
    case .ocr: return "text.viewfinder"
    case .restore: return "arrow.uturn.backward"
    case .recover: return "cursorarrow"
    case .full: return "display"
    }
  }
  var defaultBinding: Binding? {
    guard rawValue <= 6 else { return nil }
    return Binding(
      code: UInt32([18, 19, 20, 21, 23, 22][rawValue - 1]),
      modifiers: UInt32(controlKey | optionKey), key: String(rawValue))
  }
}
struct Binding: Codable, Equatable {
  let code: UInt32
  let modifiers: UInt32
  let key: String
  static func recorded(_ event: NSEvent) -> Binding? {
    let flags = event.modifierFlags
    var mods: UInt32 = 0
    if flags.contains(.command) { mods |= UInt32(cmdKey) }
    if flags.contains(.control) { mods |= UInt32(controlKey) }
    if flags.contains(.option) { mods |= UInt32(optionKey) }
    guard mods != 0, let key = event.characters(byApplyingModifiers: [])?.uppercased(),
      key.count == 1, key.range(of: "^[A-Z0-9]$", options: .regularExpression) != nil
    else { return nil }
    if flags.contains(.shift) { mods |= UInt32(shiftKey) }
    return Binding(code: UInt32(event.keyCode), modifiers: mods, key: key)
  }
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
  private(set) var conflicts = Set<Command>()
  private let defaults: UserDefaults
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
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
  deinit {
    if let handler { RemoveEventHandler(handler) }
    for ref in tokens { UnregisterEventHotKey(ref) }
  }
  func binding(for cmd: Command) -> Binding? {
    guard let data = defaults.data(forKey: cmd.pref) else { return cmd.defaultBinding }
    return try? JSONDecoder().decode(Binding.self, from: data)
  }

  // Release our global hotkeys while the settings window records local key events.
  func clear() {
    for ref in tokens { UnregisterEventHotKey(ref) }
    tokens.removeAll()
  }
  func register() {
    clear()
    installRemaining()
  }
  private func installRemaining(except assigned: Command? = nil) {
    conflicts.removeAll()
    for cmd in Command.allCases where cmd != assigned {
      guard let b = binding(for: cmd) else { continue }
      if !install(b, for: cmd) { conflicts.insert(cmd) }
    }
  }
  private func install(_ b: Binding, for cmd: Command) -> Bool {
    var ref: EventHotKeyRef?
    let code = RegisterEventHotKey(
      b.code, b.modifiers, EventHotKeyID(signature: 0x5049_4D47, id: UInt32(cmd.rawValue)),
      GetApplicationEventTarget(), 0, &ref)
    guard code == noErr, let ref else { return false }
    tokens.append(ref)
    return true
  }

  // Keep the new registration only after checking for duplicates and OS conflicts.
  func assign(_ binding: Binding?, to cmd: Command) -> String? {
    if let b = binding,
      let owner = Command.allCases.first(where: {
        guard $0 != cmd, let other = self.binding(for: $0) else { return false }
        return b.code == other.code && b.modifiers == other.modifiers
      })
    {
      return "\(b.display) 已用于「\(owner.name)」，请换一个组合。"
    }
    clear()
    if let b = binding, !install(b, for: cmd) {
      register()
      return "\(b.display) 无法注册，已保留原设置。"
    }
    if binding == cmd.defaultBinding {
      defaults.removeObject(forKey: cmd.pref)
    } else if let binding {
      defaults.set(try? JSONEncoder().encode(binding), forKey: cmd.pref)
    } else {
      defaults.set(Data(), forKey: cmd.pref)
    }
    installRemaining(except: cmd)
    return nil
  }

  func restoreDefaults() -> String? {
    clear()
    for cmd in Command.allCases {
      if let b = cmd.defaultBinding, !install(b, for: cmd) {
        register()
        return "\(b.display) 无法注册，已保留所有原设置。"
      }
    }
    for cmd in Command.allCases { defaults.removeObject(forKey: cmd.pref) }
    conflicts.removeAll()
    return nil
  }
}
