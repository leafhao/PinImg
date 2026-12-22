import AppKit

// Layout in original image pixels for hit testing, screen display and PNG export.
struct LabelLayout {
  let attributed: NSAttributedString
  let frame: CGRect
  let textFrame: CGRect
  let font: NSFont
  let padding: CGSize
  static let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

  init(mark: Mark, size: CGSize, editing: Bool = false) {
    let anchor = mark.points[0]
    let w = mark.width
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byCharWrapping
    let fontSize = w * mark.typeScale
    font = mark.captionFont.font(size: fontSize)
    attributed = NSAttributedString(
      string: mark.text,
      attributes: [
        .font: font, .foregroundColor: mark.sketch ? mark.color : mark.color.lettering,
        .paragraphStyle: style,
      ])
    let inset = min(w * 0.45, min(size.width, size.height) / 12)
    let safe = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
    padding = CGSize(width: min(w * 2.3, safe.width / 8), height: min(w * 1.1, safe.height / 8))
    let horizontal = padding.width * 2
    let vertical = padding.height * 2
    let limit = max(1, safe.width - horizontal)
    let measured = attributed.boundingRect(
      with: CGSize(width: limit, height: .greatestFiniteMagnitude), options: Self.options
    ).size
    let width = min(
      safe.width, max(ceil(measured.width) + horizontal + 1, editing ? w * 26 : w * 5))
    let height = min(
      safe.height,
      max(ceil(measured.height), ceil(font.ascender - font.descender + font.leading)) + vertical)
    frame = fitOrigin(
      CGRect(x: anchor.x - padding.width, y: anchor.y - height / 2, width: width, height: height),
      in: safe)
    textFrame = frame.insetBy(dx: padding.width, dy: padding.height)
  }
}

// NSTextView keeps native input method composition, selection, paste and text undo.
final class LabelEditor: NSTextView {
  var changed: (() -> Void)?
  var finish: ((Bool) -> Void)?
  var saveImage: (() -> Void)?
  var index: Int?
  var draft: Mark
  private let storage = NSTextStorage()

  init(_ mark: Mark, index: Int?) {
    draft = mark
    self.index = index
    let layout = NSLayoutManager()
    let container = NSTextContainer(size: CGSize(width: 120, height: 60000))
    storage.addLayoutManager(layout)
    layout.addTextContainer(container)
    super.init(frame: CGRect(x: 0, y: 0, width: 120, height: 32), textContainer: container)
    isRichText = false
    importsGraphics = false
    allowsUndo = true
    isAutomaticQuoteSubstitutionEnabled = false
    isAutomaticDashSubstitutionEnabled = false
    isAutomaticTextReplacementEnabled = false
    isContinuousSpellCheckingEnabled = false
    drawsBackground = true
    wantsLayer = true
    layer?.masksToBounds = true
    layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
    layer?.borderWidth = 1
    isHorizontallyResizable = false
    isVerticallyResizable = false
    minSize = .zero
    maxSize = CGSize(width: 60000, height: 60000)
    textContainer?.lineFragmentPadding = 0
    textContainer?.widthTracksTextView = true
    textContainer?.heightTracksTextView = false
    textContainer?.containerSize = CGSize(width: 120, height: CGFloat.greatestFiniteMagnitude)
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byCharWrapping
    defaultParagraphStyle = style
    string = mark.text
    setAccessibilityLabel("批注文字")
    toolTip = "回车确认 · ⇧回车换行 · Esc 取消"
  }
  required init?(coder: NSCoder) { fatalError() }
  func fit(in size: CGSize, scale: CGFloat) {
    draft.text = string
    let layout = LabelLayout(mark: draft, size: size, editing: true)
    let fontSize = layout.font.pointSize * scale
    if font?.pointSize != fontSize || font?.fontName != layout.font.fontName {
      font = draft.captionFont.font(size: fontSize)
    }
    let ink = draft.sketch ? draft.color : draft.color.lettering
    if textColor != ink { textColor = ink }
    insertionPointColor = ink
    backgroundColor = draft.sketch ? draft.color.lettering : draft.color
    layer?.borderColor =
      (draft.sketch ? draft.color : NSColor.white).withAlphaComponent(0.7).cgColor
    layer?.cornerRadius = draft.width * scale * 1.9
    frame = layout.frame.applying(.init(scaleX: scale, y: scale))
    textContainerInset = CGSize(
      width: layout.padding.width * scale, height: layout.padding.height * scale)
  }
  override func didChangeText() {
    super.didChangeText()
    changed?()
  }
  override func keyDown(with event: NSEvent) {
    if hasMarkedText() {
      super.keyDown(with: event)
      return
    }
    if event.keyCode == 53 {
      finish?(false)
      return
    }
    if event.keyCode == 36 || event.keyCode == 76 {
      if event.modifierFlags.contains(.shift) { insertNewline(nil) } else { finish?(true) }
      return
    }
    super.keyDown(with: event)
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.contains(.command),
      event.charactersIgnoringModifiers?.lowercased() == "s"
    {
      saveImage?()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}
