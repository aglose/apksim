// What of the environment a text and a symbol look at. Xcode writes most of these modifiers into the app as `environment(\.lineLimit, 1)`, so
// it is the key that counts, not the modifier.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit
#endif

@frozen public enum TextAlignment: Hashable, CaseIterable, Sendable { case leading, center, trailing }
extension Text {
  public enum Case: Hashable { case uppercase, lowercase }
  public enum TruncationMode: Hashable { case head, tail, middle }
  public struct LineStyle: Hashable, Sendable {
    public struct Pattern: Sendable {
      enum Kind { case solid, dot, dash, dashDot, dashDotDot }
      let kind: Kind
      public static let solid = Pattern(kind: .solid)
      public static let dot = Pattern(kind: .dot)
      public static let dash = Pattern(kind: .dash)
      public static let dashDot = Pattern(kind: .dashDot)
      public static let dashDotDot = Pattern(kind: .dashDotDot)
    }
    var pattern: Pattern.Kind, color: Color?
    public init(pattern: Pattern = .solid, color: Color? = nil) { self.pattern = pattern.kind; self.color = color }
    public static let single = LineStyle()
  }
}
extension Image { public enum Scale: Hashable { case small, medium, large } }
public enum ColorScheme: Hashable, CaseIterable, Sendable { case light, dark }

extension EnvironmentValues {
  private enum Limit {}
  private enum Alignment {}
  private enum Truncation {}
  private enum Spacing {}
  private enum Factor {}
  private enum Case {}
  private enum Scale {}
  private enum Locale_ {}
  private enum Accent {}
  private enum Scheme {}
  private enum OwnScheme {}
  private enum Least {}
  private enum More {}
  private enum Tight {}
  private enum Reasons {}
  private enum Private {}
  /// Lines that a text has room for at least.
  var leastLines: Int { get { self[_ApxKey(Least.self, 0)] } set { self[_ApxKey(Least.self, 0)] = newValue } }
  /// `bold()`, `underline()` and the like on a view that is not a Text.
  var textLook: _ApxTextChanges { get { self[_ApxKey(More.self, _ApxTextChanges())] } set { self[_ApxKey(More.self, _ApxTextChanges())] = newValue } }
  public var allowsTightening: Bool { get { self[_ApxKey(Tight.self, false)] } set { self[_ApxKey(Tight.self, false)] = newValue } }
  public var redactionReasons: RedactionReasons { get { self[_ApxKey(Reasons.self, [])] } set { self[_ApxKey(Reasons.self, [])] = newValue } }
  var isPrivate: Bool { get { self[_ApxKey(Private.self, false)] } set { self[_ApxKey(Private.self, false)] = newValue } }
  /// Whether what is shown here is only blocks.
  var isCovered: Bool { redactionReasons.contains(.placeholder) || isPrivate && redactionReasons.contains(.privacy) }
  public var lineLimit: Int? { get { self[_ApxKey(Limit.self, nil)] } set { self[_ApxKey(Limit.self, nil)] = newValue } }
  public var multilineTextAlignment: TextAlignment { get { self[_ApxKey(Alignment.self, .leading)] } set { self[_ApxKey(Alignment.self, .leading)] = newValue } }
  public var truncationMode: Text.TruncationMode { get { self[_ApxKey(Truncation.self, .tail)] } set { self[_ApxKey(Truncation.self, .tail)] = newValue } }
  public var lineSpacing: CGFloat { get { self[_ApxKey(Spacing.self, 0)] } set { self[_ApxKey(Spacing.self, 0)] = newValue } }
  public var minimumScaleFactor: CGFloat { get { self[_ApxKey(Factor.self, 1)] } set { self[_ApxKey(Factor.self, 1)] = newValue } }
  public var textCase: Text.Case? { get { self[_ApxKey(Case.self, nil)] } set { self[_ApxKey(Case.self, nil)] = newValue } }
  public var imageScale: Image.Scale { get { self[_ApxKey(Scale.self, .medium)] } set { self[_ApxKey(Scale.self, .medium)] = newValue } }
  public var locale: Locale { get { ownLocale ?? .current } set { self[_ApxKey(Locale_.self, nil)] = newValue as Locale? } }
  /// nil: the program's.
  var ownLocale: Locale? { self[_ApxKey(Locale_.self, nil)] }

  /// What `Color.accentColor` is below here; nil: the app's.
  public var accentColor: Color? { get { self[_ApxKey(Accent.self, nil)] } set { self[_ApxKey(Accent.self, nil)] = newValue } }
  /// `tint(_:)` with a color, as Xcode writes it. The same place as `tint`: the nearer of the two counts.
  public var tintColor: Color? { get { tint?.box.color } set { tint = newValue.map { AnyShapeStyle($0) } } }
  var tintStyle: AnyShapeStyle { tint ?? AnyShapeStyle(Color.accentColor) }

  /// What the screen has, or what the app set for the views below. UIKit's colors go by the view that they are shown in; for those below a
  /// scheme of the app's `Color` looks at `ownScheme`.
  public var colorScheme: ColorScheme { get { ownScheme ?? screenScheme } set { self[_ApxKey(OwnScheme.self, nil)] = newValue as ColorScheme? } }
  var ownScheme: ColorScheme? { self[_ApxKey(OwnScheme.self, nil)] }
  var screenScheme: ColorScheme { get { self[_ApxKey(Scheme.self, .light)] } set { self[_ApxKey(Scheme.self, .light)] = newValue } }
}

/// A key that an app can write and that nothing here looks at. The app's own `@Environment` reads it; SwiftUI's views go on as if it were not
/// there, and that has to be said.
func _apxUnread<V>(_ name: String, _ new: V, _ standard: V) { if !_apxSame(new, standard) { _apxGap("the environment's \(name): nothing here looks at it") } }

struct _ApxTextChanges: Equatable {
  var font = _ApxFontChanges(), underline: Text.LineStyle??, strikethrough: Text.LineStyle??, kerning: CGFloat = 0, baseline: CGFloat = 0
}
/// Why something is shown as blocks. Text and images look at it. `privacy` hides what is marked with `privacySensitive()`.
public struct RedactionReasons: OptionSet, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static let placeholder = RedactionReasons(rawValue: 1)
  public static let privacy = RedactionReasons(rawValue: 2)
  public static let invalidated = RedactionReasons(rawValue: 4)
}
extension View {
  nonisolated private func text(_ f: @escaping (inout _ApxTextChanges) -> Void) -> some View { transformEnvironment(\.textLook, transform: f) }
  nonisolated public func bold(_ isActive: Bool = true) -> some View { text { $0.font.weight = isActive ? .bold : nil } }
  nonisolated public func italic(_ isActive: Bool = true) -> some View { text { $0.font.italic = isActive } }
  nonisolated public func fontWeight(_ weight: Font.Weight?) -> some View { text { $0.font.weight = weight } }
  nonisolated public func fontWidth(_ width: Font.Width?) -> some View { text { $0.font.width = width } }
  nonisolated public func fontDesign(_ design: Font.Design?) -> some View { text { $0.font.design = design } }
  nonisolated public func monospaced(_ isActive: Bool = true) -> some View { text { $0.font.monospaced = isActive } }
  nonisolated public func monospacedDigit() -> some View { text { $0.font.monospacedDigits = true } }
  nonisolated public func textScale(_ scale: Text.Scale, isEnabled: Bool = true) -> some View { text { if isEnabled { $0.font.scale = scale.factor } } }
  nonisolated public func kerning(_ kerning: CGFloat) -> some View { text { $0.kerning = kerning } }
  nonisolated public func tracking(_ tracking: CGFloat) -> some View { text { $0.kerning = tracking } }
  nonisolated public func baselineOffset(_ baselineOffset: CGFloat) -> some View { text { $0.baseline = baselineOffset } }
  nonisolated public func underline(_ isActive: Bool = true, pattern: Text.LineStyle.Pattern = .solid, color: Color? = nil) -> some View { text { $0.underline = .some(isActive ? Text.LineStyle(pattern: pattern, color: color) : nil) } }
  nonisolated public func strikethrough(_ isActive: Bool = true, pattern: Text.LineStyle.Pattern = .solid, color: Color? = nil) -> some View { text { $0.strikethrough = .some(isActive ? Text.LineStyle(pattern: pattern, color: color) : nil) } }
  nonisolated public func allowsTightening(_ flag: Bool) -> some View { environment(\.allowsTightening, flag) }
  nonisolated private func lines(_ least: Int, _ most: Int?) -> some View { environment(\.lineLimit, most).environment(\.leastLines, least) }
  nonisolated public func lineLimit(_ limit: ClosedRange<Int>) -> some View { lines(limit.lowerBound, limit.upperBound) }
  nonisolated public func lineLimit(_ limit: PartialRangeFrom<Int>) -> some View { lines(limit.lowerBound, nil) }
  nonisolated public func lineLimit(_ limit: PartialRangeThrough<Int>) -> some View { lines(0, limit.upperBound) }
  nonisolated public func lineLimit(_ limit: Int, reservesSpace: Bool) -> some View { lines(reservesSpace ? limit : 0, limit) }
  nonisolated public func redacted(reason: RedactionReasons) -> some View { transformEnvironment(\.redactionReasons) { $0.formUnion(reason) } }
  nonisolated public func unredacted() -> some View { environment(\.redactionReasons, []) }
  nonisolated public func privacySensitive(_ sensitive: Bool = true) -> some View { environment(\.isPrivate, sensitive) }
  @inlinable nonisolated public func lineLimit(_ number: Int?) -> some View { environment(\.lineLimit, number) }
  @inlinable nonisolated public func multilineTextAlignment(_ alignment: TextAlignment) -> some View { environment(\.multilineTextAlignment, alignment) }
  @inlinable nonisolated public func truncationMode(_ mode: Text.TruncationMode) -> some View { environment(\.truncationMode, mode) }
  @inlinable nonisolated public func lineSpacing(_ lineSpacing: CGFloat) -> some View { environment(\.lineSpacing, lineSpacing) }
  @inlinable nonisolated public func minimumScaleFactor(_ factor: CGFloat) -> some View { environment(\.minimumScaleFactor, factor) }
  @inlinable nonisolated public func textCase(_ textCase: Text.Case?) -> some View { environment(\.textCase, textCase) }
  @inlinable nonisolated public func imageScale(_ scale: Image.Scale) -> some View { environment(\.imageScale, scale) }
  @inlinable nonisolated public func accentColor(_ accentColor: Color?) -> some View { environment(\.accentColor, accentColor) }
  @inlinable nonisolated public func colorScheme(_ colorScheme: ColorScheme) -> some View { environment(\.colorScheme, colorScheme) }
  @inlinable nonisolated public func tint(_ tint: Color?) -> some View { environment(\.tintColor, tint) }
  @_disfavoredOverload nonisolated public func tint<S: ShapeStyle>(_ tint: S?) -> some View { environment(\.tint, tint.map { AnyShapeStyle($0) }) }
}

extension Text {
  /// Its runs as they are shown.
  func shown(_ e: EnvironmentValues) -> [_ApxTextRun] {
    var r = runs(e, _ApxTextLook(e))
    guard let c = e.textCase else { return r }
    for i in r.indices { r[i].string = c == .uppercase ? r[i].string.uppercased(with: e.locale) : r[i].string.lowercased(with: e.locale) }
    return r
  }
}
#if canImport(UIKit)
extension _ApxLabel {
  func setUp(_ e: EnvironmentValues) {
    ui.numberOfLines = e.lineLimit.map { max(1, $0) } ?? 0                       // UNDOCUMENTED: a limit below one is one
    ui.lineBreakMode = switch e.truncationMode { case .tail: .byTruncatingTail; case .head: .byTruncatingHead; case .middle: .byTruncatingMiddle }
    let rtl = e.layoutDirection == .rightToLeft
    ui.textAlignment = switch e.multilineTextAlignment { case .center: .center; case .leading: rtl ? .right : .left; case .trailing: rtl ? .left : .right }
    ui.adjustsFontSizeToFitWidth = e.minimumScaleFactor < 1
    ui.minimumScaleFactor = e.minimumScaleFactor
    ui.allowsDefaultTighteningForTruncation = e.allowsTightening
    let l = ui as! _ApxTextLabel
    l.lineSpacing = e.lineSpacing; l.leastLines = e.leastLines; l.isCovered = e.isCovered
  }
}
extension View {
  @inlinable nonisolated public func dynamicTypeSize(_ size: DynamicTypeSize) -> some View { environment(\.dynamicTypeSize, size) }
  /// The nearest one of the range to what the user chose.
  nonisolated public func dynamicTypeSize<T: RangeExpression>(_ range: T) -> some View where T.Bound == DynamicTypeSize {
    transformEnvironment(\.dynamicTypeSize) { s in
      if range.contains(s) { return }
      let all = DynamicTypeSize.allCases.filter { range.contains($0) }
      if let first = all.first, let last = all.last { s = s < first ? first : last }
    }
  }
}
final class _ApxTextLabel: UILabel, UIGestureRecognizerDelegate {
  /// Goes into the paragraph style of the text that is set next.
  var lineSpacing: CGFloat = 0 { didSet { if lineSpacing != oldValue { isSized = false } } }
  var leastLines = 0 { didSet { if leastLines != oldValue { isSized = false } } }
  var line: CGFloat = 0 { didSet { if line != oldValue { isSized = false } } }
  var shown: [String]?
  /// What was set as `attributedText`; nil while a plain string is shown.
  var rich: NSAttributedString?
  /// False once something has changed that the size goes by: a text in another color need not be measured, nor all around it be laid out.
  var isSized = false
  override func invalidateIntrinsicContentSize() { isSized = false; super.invalidateIntrinsicContentSize() }
  var spoken: String? { didSet { if spoken != oldValue { accessibilityLabel = spoken } } }
  /// A style that is more than one color, over all of the text.
  var painted: _ApxFill? { didSet { if let painted, let oldValue, oldValue.looks(like: painted, paintedIn, traitCollection) {} else if painted != nil || oldValue != nil { setNeedsDisplay() }; paintedIn = traitCollection } }
  private var paintedIn = UITraitCollection()
  /// Blocks in place of lines.
  var isCovered = false { didSet { if isCovered != oldValue { setNeedsDisplay() } } }
  private var open: ((URL) -> Void)?, tap: UITapGestureRecognizer?
  /// How much higher the first line is than its font.
  var rise: CGFloat = 0 { didSet { if rise != oldValue { isSized = false } } }
  /// In place of the label: `textRenderer`.
  var drawing: _ApxTextDrawing?, canvas: _ApxTextCanvas?, room = UIEdgeInsets.zero, known: Text.Layout?
  override func layoutSubviews() { super.layoutSubviews(); place() }

  override func sizeThatFits(_ z: CGSize) -> CGSize {
    var s = super.sizeThatFits(z)
    if leastLines > 0 { s.height = max(s.height, CGFloat(leastLines) * line + CGFloat(leastLines - 1) * lineSpacing) }
    return s
  }
  override func drawText(in r: CGRect) {
    if drawing != nil && !isCovered { return }
    guard let c = UIGraphicsGetCurrentContext(), isCovered || painted != nil else { super.drawText(in: at(r)); return }
    if isCovered {
      let lines = max(1, Int((bounds.height / max(1, line + lineSpacing)).rounded())), h = bounds.height / CGFloat(lines)
      UIColor.apxPlaceholder.setFill()
      for i in 0 ..< lines {
        let w = lines > 1 && i == lines - 1 ? bounds.width * 0.6 : bounds.width
        UIBezierPath(roundedRect: CGRect(x: 0, y: CGFloat(i) * h + h * 0.15, width: w, height: h * 0.7), cornerRadius: 3).fill()
      }
      return
    }
    painted!.paint(through: { super.drawText(in: at(r)) }, in: c, bounds, traitCollection)
  }
  /// A text with more room than it has lines begins at the top.
  private func at(_ r: CGRect) -> CGRect {
    if leastLines == 0 { return r }
    return CGRect(x: r.minX, y: r.minY, width: r.width, height: min(r.height, super.sizeThatFits(CGSize(width: r.width, height: 1e5)).height))
  }

  private var copying: _ApxCopying?
  func follow(_ f: ((URL) -> Void)?, isSelectable: Bool) {
    if isSelectable != (copying != nil) { copying?.end(); copying = isSelectable ? _ApxCopying(self) : nil }
    open = f; isUserInteractionEnabled = f != nil || isSelectable
    if f != nil, tap == nil { let t = UITapGestureRecognizer(target: self, action: #selector(tapped)); t.delegate = self; addGestureRecognizer(t); tap = t }
  }
  @objc private func tapped(_ t: UITapGestureRecognizer) { if let u = link(at: t.location(in: self)) { open?(u) } }
  /// Only a link takes a touch: what the text stands in gets the others.
  override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { super.point(inside: p, with: e) && (open == nil || copying != nil || link(at: p) != nil) }
  private func link(at p: CGPoint) -> URL? {
    guard rich != nil, let text = attributedText, text.length > 0 else { return nil }
    // As it is drawn: a line that the label cuts is one line to it, but the end of a paragraph to a style that cuts.
    guard let t = laidText() else { return nil }
    let h = t.manager.usedRect(for: t.container).height, y = p.y - (leastLines > 0 ? 0 : max(0, (bounds.height - h) / 2))
    var found: URL?
    t.manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: text.length)) { line, _, _, r, stop in
      guard y >= line.minY, y < line.maxY else { return }
      stop.pointee = true
      text.enumerateAttribute(.apxLink, in: r) { u, part, stop in
        guard let u = u as? URL else { return }
        for l in t.letters(part) {
          let b = t.manager.boundingRect(forGlyphRange: l, in: t.container)
          if p.x >= b.minX - 0.5, p.x <= b.maxX + 0.5 { found = u; stop.pointee = true; return }
        }
      }
    }
    return found
  }
}
extension _ApxFill {
  /// In place of the colors of what `draw` draws, as on `box`.
  func paint(through draw: () -> Void, in c: CGContext, _ box: CGRect, _ t: UITraitCollection) {
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    draw()
    c.setBlendMode(.sourceIn)
    c.beginTransparencyLayer(auxiliaryInfo: nil)
    c.setBlendMode(.normal)
    paint(CGPath(rect: box, transform: nil), nil, FillStyle(), in: c, box: box, t)
    c.endTransparencyLayer()
    c.endTransparencyLayer()
  }
}
extension Image.Scale { var symbolScale: UIImage.SymbolScale { switch self { case .small: .small; case .medium: .medium; case .large: .large } } }
extension _ApxFill {
  /// In a scheme that the app chose, whatever the screen has.
  func inScheme(_ s: ColorScheme?) -> _ApxFill {
    guard let s, case .native(let c) = self else { return self }
    return .native((c as! UIColor).resolvedColor(with: UITraitCollection(userInterfaceStyle: s == .dark ? .dark : .light)))
  }
}
#endif
