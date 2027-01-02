// Text: runs of characters that resolve with the environment.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit
#endif

@frozen public struct Text: Equatable {                                          // LAYOUT: probed
  @usableFromInline @frozen enum Storage { case verbatim(String), other(_ApxTextStorage) }
  @usableFromInline enum Modifier: Equatable { case font(Font?), weight(Font.Weight?), style(AnyShapeStyle), bold(Bool), italic(Bool), underline(LineStyle?), strikethrough(LineStyle?), kerning(CGFloat), baseline(CGFloat), monospacedDigits
    case design(Font.Design?), width(Font.Width?), monospaced(Bool), scale(CGFloat), attribute(_ApxTextAttribute)
    @usableFromInline static func == (a: Modifier, b: Modifier) -> Bool {
      switch (a, b) {
      case (.font(let x), .font(let y)): return x == y
      case (.weight(let x), .weight(let y)): return x == y
      case (.style(let x), .style(let y)): return AnyShapeStyle.same(x, y)
      case (.bold(let x), .bold(let y)), (.italic(let x), .italic(let y)), (.monospaced(let x), .monospaced(let y)): return x == y
      case (.underline(let x), .underline(let y)), (.strikethrough(let x), .strikethrough(let y)): return x == y
      case (.design(let x), .design(let y)): return x == y
      case (.width(let x), .width(let y)): return x == y
      case (.kerning(let x), .kerning(let y)), (.baseline(let x), .baseline(let y)), (.scale(let x), .scale(let y)): return x == y
      case (.monospacedDigits, .monospacedDigits): return true
      case (.attribute(let x), .attribute(let y)): return x == y
      default: return false
      }
    }
  }
  var storage: Storage
  var changes: [Modifier] = []

  @inlinable public init(verbatim content: String) { self.init(_apx: content) }
  @usableFromInline init(_apx s: String) { storage = .verbatim(s) }
  @_disfavoredOverload public init<S: StringProtocol>(_ content: S) { storage = .verbatim(String(content)) }
  public init(_ key: LocalizedStringKey, tableName: String? = nil, bundle: Bundle? = nil, comment: StaticString? = nil) { storage = .other(_ApxKeyStorage(key, tableName, bundle)) }
  public static func + (lhs: Text, rhs: Text) -> Text { var t = Text(_apx: ""); t.storage = .other(_ApxPairStorage(lhs, rhs)); return t }
  public static func == (a: Text, b: Text) -> Bool {
    if a.changes != b.changes { return false }
    switch (a.storage, b.storage) {
    case (.verbatim(let x), .verbatim(let y)): return x == y
    case (.other(let x), .other(let y)): return x === y || x.isSame(y)
    default: return false
    }
  }
  private func with(_ c: Modifier) -> Text { var t = self; t.changes.append(c); return t }
  public func font(_ font: Font?) -> Text { with(.font(font)) }
  public func fontWeight(_ weight: Font.Weight?) -> Text { with(.weight(weight)) }
  public func foregroundColor(_ color: Color?) -> Text { with(.style(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(ForegroundStyle()))) }
  public func foregroundStyle<S: ShapeStyle>(_ style: S) -> Text { with(.style(AnyShapeStyle(style))) }
  public func bold() -> Text { with(.bold(true)) }
  public func bold(_ isActive: Bool) -> Text { with(.bold(isActive)) }
  public func italic() -> Text { with(.italic(true)) }
  public func italic(_ isActive: Bool) -> Text { with(.italic(isActive)) }
  @_disfavoredOverload public func underline(_ isActive: Bool = true, color: Color? = nil) -> Text { with(.underline(isActive ? LineStyle(color: color) : nil)) }
  @_disfavoredOverload public func strikethrough(_ isActive: Bool = true, color: Color? = nil) -> Text { with(.strikethrough(isActive ? LineStyle(color: color) : nil)) }
  public func underline(_ isActive: Bool = true, pattern: LineStyle.Pattern = .solid, color: Color? = nil) -> Text { with(.underline(isActive ? LineStyle(pattern: pattern, color: color) : nil)) }
  public func strikethrough(_ isActive: Bool = true, pattern: LineStyle.Pattern = .solid, color: Color? = nil) -> Text { with(.strikethrough(isActive ? LineStyle(pattern: pattern, color: color) : nil)) }
  public func fontDesign(_ design: Font.Design?) -> Text { with(.design(design)) }
  public func fontWidth(_ width: Font.Width?) -> Text { with(.width(width)) }
  public func monospaced(_ isActive: Bool = true) -> Text { with(.monospaced(isActive)) }
  public func kerning(_ kerning: CGFloat) -> Text { with(.kerning(kerning)) }
  public func tracking(_ tracking: CGFloat) -> Text { with(.kerning(tracking)) }
  public func baselineOffset(_ baselineOffset: CGFloat) -> Text { with(.baseline(baselineOffset)) }
  public func monospacedDigit() -> Text { with(.monospacedDigits) }
  public struct Scale: Hashable, Sendable {
    let factor: CGFloat
    public static let `default` = Scale(factor: 1)
    /// UNDOCUMENTED: how much smaller.
    public static let secondary = Scale(factor: 0.8)
  }
  public func textScale(_ scale: Scale, isEnabled: Bool = true) -> Text { isEnabled ? with(.scale(scale.factor)) : self }

  func runs(_ e: EnvironmentValues, _ outer: _ApxTextLook) -> [_ApxTextRun] {
    var l = outer
    // The change nearest to the text counts: `Text(..).font(a).font(b)` is in a. What says more about the font holds for whichever that is.
    for c in changes.reversed() {
      switch c {
      case .font(let f): if let f { l.font = f.look }
      case .weight(let w): if let w { l.more.weight = w }
      case .style(let s): l.fill = s.box.fill(e, 0)
      case .bold(let b): l.more.weight = b ? .bold : .regular
      case .italic(let i): l.more.italic = i
      case .underline(let u): l.underline = u
      case .strikethrough(let s): l.strikethrough = s
      case .kerning(let k): l.kerning = k
      case .baseline(let b): l.baseline = b
      case .monospacedDigits: l.more.monospacedDigits = true
      case .design(let d): if let d { l.more.design = d }
      case .width(let w): if let w { l.more.width = w }
      case .monospaced(let m): l.more.monospaced = m
      case .scale(let s): l.more.scale = s
      case .attribute(let a): l.attributes[a.type] = a.value
      }
    }
    switch storage {
    case .verbatim(let s): return [_ApxTextRun(string: s, look: l)]
    case .other(let o): return o.runs(e, l)
    }
  }
  /// The characters alone, for a title of a bar, an alert, a menu.
  func string(_ e: EnvironmentValues) -> String { shown(e).map(\.string).joined() }
  public func _apxString(in e: EnvironmentValues) -> String { string(e) }
}
/// What is said about a font from outside of it.
struct _ApxFontChanges: Equatable {
  var weight: Font.Weight?, italic: Bool?, design: Font.Design?, width: Font.Width?, monospaced: Bool?, monospacedDigits = false, scale: CGFloat = 1
}
struct _ApxTextLook {
  var font: Font.Look, more: _ApxFontChanges, fill: _ApxFill, background: _ApxFill? = nil, underline: Text.LineStyle?, strikethrough: Text.LineStyle?
  var kerning: CGFloat, baseline: CGFloat, link: URL? = nil, attributes: [ObjectIdentifier: AnyHashable] = [:]
  init(_ e: EnvironmentValues) {
    let t = e.textLook
    font = (e.font ?? .body).look; more = t.font; fill = ForegroundStyle._apxFill(ForegroundStyle(), e, level: 0)
    underline = t.underline ?? nil; strikethrough = t.strikethrough ?? nil; kerning = t.kerning; baseline = t.baseline
#if canImport(UIKit)
    size = e.dynamicTypeSize
#endif
  }
  /// The font with all that was said about it.
  var whole: Font.Look {
    var f = font
    if let w = more.weight { f.weight = w }
    if let i = more.italic { f.italic = i }
    if let d = more.design { f.design = d }
    if let w = more.width { f.width = w }
    if let m = more.monospaced { f.monospaced = m }
    if more.monospacedDigits { f.monospacedDigits = true }
    return f
  }
#if canImport(UIKit)
  var size: DynamicTypeSize, lineHeight: AttributedString.LineHeight?, alignment: AttributedString.TextAlignment?
  var uiFont: UIFont { let f = whole.uiFont(size); return more.scale == 1 ? f : f.withSize(f.pointSize * more.scale) }
#endif
}
struct _ApxTextRun { var string: String, look: _ApxTextLook, image: Image? = nil, spoken: String? = nil }

/// Everything but a plain string.
@usableFromInline class _ApxTextStorage {
  func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] { [] }
  func isSame(_ o: _ApxTextStorage) -> Bool { false }
  /// The same in less room, the widest first.
  var narrower: [_ApxTextStorage] { [] }
  /// When it reads differently though nothing changed but the time.
  var next: Date? { nil }
}
final class _ApxPairStorage: _ApxTextStorage {
  let a: Text, b: Text
  init(_ a: Text, _ b: Text) { self.a = a; self.b = b }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] { a.runs(e, l) + b.runs(e, l) }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxPairStorage).map { $0.a == a && $0.b == b } ?? false }
  override var next: Date? { [a.next, b.next].compactMap { $0 }.min() }
}
final class _ApxKeyStorage: _ApxTextStorage {
  let key: LocalizedStringKey, table: String?, bundle: Bundle?
  init(_ k: LocalizedStringKey, _ t: String?, _ b: Bundle?) { key = k; table = t; bundle = b }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] { key.runs(table, bundle, e, l) }
  override var next: Date? { key.arguments.compactMap { if case .text(let t) = $0 { return t.next }; return nil }.min() }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxKeyStorage).map { $0.key == key && $0.table == table && $0.bundle == bundle } ?? false }
}

extension Text: View {
  public typealias Body = Never
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxTextNode ?? _ApxTextNode(cx)
    if n === old, n.context.same(cx), n.text == v { return n }
    n.context = cx; n.text = v; n.show()
    return n
  }
}
final class _ApxTextNode: _ApxNode, _ApxTellsTime {
  var text: Text?
  let label: _ApxLabel
  private var timer: Timer?
  override init(_ cx: _ApxContext) { label = _ApxLabel(cx); super.init(cx); children = [label] }
  func show() {
    guard let text else { return }
    label.context = context
    label.setUp(context.environment)
    label.show(text.shown(context.environment))
    timer?.invalidate(); timer = nil
    if case .other = text.storage { _ApxClock.watch(self) }   // one whose time is over may have it again
    guard let d = text.next else { return }
    timer = Timer.scheduledTimer(withTimeInterval: max(0.01, d.timeIntervalSinceNow), repeats: false) { [weak self] _ in if let self, self.isAlive { self.show() } }
  }
  func clockWasSet() { show() }
  override func end() { _ApxClock.forget(self); timer?.invalidate(); timer = nil; super.end() }
#if canImport(UIKit)
  override func preference<K: PreferenceKey>(_ k: K.Type) -> K.Value? {
    guard k == Text.LayoutKey.self else { return super.preference(k) }
    guard let r = label.frameInWindow, let l = (label.ui as! _ApxTextLabel).layout() else { return orLater(nil) }
    return ([Text.LayoutKey.AnchoredLayout(origin: Anchor<CGPoint>.Source.topLeading._apx.anchor(r), layout: l)] as! K.Value)
  }
#endif
}
extension Text { var next: Date? { if case .other(let s) = storage { return s.next }; return nil } }

#if canImport(UIKit)
extension _ApxLabel {
  func show(_ runs: [_ApxTextRun]) {
    let label = ui as! _ApxTextLabel
    if runs.map(\.string) != label.shown { if label.shown != nil { content(of: ui) }; label.shown = runs.map(\.string) }
    label.spoken = runs.contains { $0.spoken != nil || $0.look.font.caps != nil } ? runs.map { $0.spoken ?? $0.string }.joined() : nil
    // A gradient for all of it is painted through the letters.
    label.painted = runs.allSatisfy { $0.look.fill.solid == nil } ? runs.first?.look.fill : nil
    label.line = runs.map(\.look.uiFont.lineHeight).max() ?? 0
    let e = context.environment, paragraphs = label.paragraphs(runs, e)
    // UILabel measures and draws a plain string in one font faster than runs.
    if runs.count == 1, paragraphs == nil, let r = runs.first, r.isPlain {
      if label.rich != nil { ui.attributedText = nil; label.rich = nil }
      let color = label.painted == nil ? r.look.fill.uiColor : .black
      ui.font = r.look.uiFont; ui.text = r.string
      if !ui.textColor.isAlike(color) { ui.textColor = color }
      label.follow(nil, isSelectable: context.environment.isTextSelectable)
    } else {
      let all = NSMutableAttributedString()
      for r in runs { all.append(r.attributed(context.environment, painted: label.painted != nil)) }
      paragraphs?(all)
      if label.rich.map({ !$0.isEqual(to: all) }) ?? true { ui.attributedText = all; label.rich = NSAttributedString(attributedString: all) }
      label.follow(runs.contains { $0.look.link != nil } ? { e.openURL($0) } : nil, isSelectable: e.isTextSelectable)
    }
    if e.textDrawing != nil || label.drawing != nil { label.render(with: e.textDrawing, e); label.isSized = false }
    if !label.isSized { label.isSized = true; changed() }
  }
}
extension NSAttributedString.Key { static let apxLink = NSAttributedString.Key("apx.link") }
extension Text.LineStyle {
  var native: NSNumber {
    let p: NSUnderlineStyle = switch pattern { case .dot: .patternDot; case .dash: .patternDash; case .dashDot: .patternDashDot; case .dashDotDot: .patternDashDotDot; case .solid: [] }
    return NSNumber(value: NSUnderlineStyle.single.rawValue | p.rawValue)
  }
}
extension _ApxTextRun {
  var isPlain: Bool { look.underline == nil && look.strikethrough == nil && look.kerning == 0 && look.baseline == 0 && look.background == nil && look.link == nil && look.attributes.isEmpty && image == nil && look.font.caps == nil }
  /// Which letters are small capitals; those of the lower case become ones. UNDOCUMENTED: a font's own small capitals are not used, but its large
  /// ones at four fifths of the size. A letter that is two as a capital stays as it is, so that every place in the text stays the same.
  private func small(_ c: Font.Caps, _ s: NSMutableAttributedString) -> [NSRange] {
    var out: [NSRange] = [], at = 0
    for l in string {
      let n = l.utf16.count, r = NSRange(location: at, length: n), up = l.uppercased()
      at += n
      if l.isLowercase, c != .uppercase, up.utf16.count == n { s.replaceCharacters(in: r, with: up) } else if !(l.isUppercase && c != .lowercase) { continue }
      if let last = out.last, NSMaxRange(last) == r.location { out[out.count - 1].length += n } else { out.append(r) }
    }
    return out
  }
  func attributed(_ e: EnvironmentValues, painted: Bool = false) -> NSAttributedString {
    let font = look.uiFont, color = painted ? UIColor.black : look.fill.uiColor
    let s: NSMutableAttributedString
    if let image {
      var e = e
      if image.isSymbol { e.font = Font(font) }
      let a = _ApxTextPicture()
      a.of = image; a.color = color
      if var i = image.picture(e) {
        if i.flipsForRightToLeftLayoutDirection && e.layoutDirection == .rightToLeft { i = i.withHorizontallyFlippedOrientation() }
        a.image = i.isTinted ? i.withTintColor(color, renderingMode: .alwaysOriginal) : i
        // A symbol stands on the line as its letters do; a picture has its lower edge there.
        a.bounds = CGRect(x: 0, y: -(i.baselineOffsetFromBottom ?? 0), width: i.size.width, height: i.size.height)
      }
      s = NSMutableAttributedString(attributedString: NSAttributedString(attachment: a))
    } else { s = NSMutableAttributedString(string: string) }
    let small = look.font.caps.map { self.small($0, s) } ?? []
    let all = NSRange(location: 0, length: s.length)
    s.addAttribute(.font, value: font, range: all)
    if !small.isEmpty { let f = font.withSize(font.pointSize * 0.8); for r in small { s.addAttribute(.font, value: f, range: r) } }
    s.addAttribute(.foregroundColor, value: color, range: all)
    if let b = look.background { s.addAttribute(.backgroundColor, value: b.uiColor, range: all) }
    if let u = look.underline {
      s.addAttribute(.underlineStyle, value: u.native, range: all)
      if let c = u.color { s.addAttribute(.underlineColor, value: c.box.kind.fill(e).uiColor, range: all) }
    }
    if let l = look.strikethrough {
      s.addAttribute(.strikethroughStyle, value: l.native, range: all)
      if let c = l.color { s.addAttribute(.strikethroughColor, value: c.box.kind.fill(e).uiColor, range: all) }
    }
    if look.kerning != 0 { s.addAttribute(.kern, value: NSNumber(value: Double(look.kerning)), range: all) }
    if look.baseline != 0 { s.addAttribute(.baselineOffset, value: NSNumber(value: Double(look.baseline)), range: all) }
    if !look.attributes.isEmpty { s.addAttribute(.apxAttributes, value: _ApxRunAttributes(look.attributes), range: all) }
    if let l = look.link { s.addAttribute(.apxLink, value: l as NSURL, range: all) }
    return s
  }
}
/// An image among the letters.
final class _ApxImageStorage: _ApxTextStorage {
  let image: Image
  init(_ i: Image) { image = i }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxImageStorage)?.image == image }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] { [_ApxTextRun(string: "", look: l, image: image)] }
}
extension Text { public init(_ image: Image) { self.init(_apx: _ApxImageStorage(image)) } }
extension LocalizedStringKey.StringInterpolation { public mutating func appendInterpolation(_ image: Image) { appendInterpolation(Text(image)) } }
#else
extension _ApxLabel { func show(_ runs: [_ApxTextRun]) { show(runs.map(\.string).joined()) } }
#endif
