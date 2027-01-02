// A text that the app draws itself: where its lines, runs and letters are, and the renderer that gets them.
import Foundation

/// A value that is attached to a part of a text, for a renderer to find.
public protocol TextAttribute: Hashable {}
@usableFromInline struct _ApxTextAttribute: Equatable {
  let value: AnyHashable, type: ObjectIdentifier
  init<T: TextAttribute>(_ v: T) { value = v; type = ObjectIdentifier(T.self) }
}
extension Text { nonisolated public func customAttribute<T: TextAttribute>(_ value: T) -> Text { var t = self; t.changes.append(.attribute(_ApxTextAttribute(value))); return t } }

#if canImport(UIKit)
import CoreGraphics
import UIKit

extension NSAttributedString.Key { static let apxAttributes = NSAttributedString.Key("apx.attributes") }
/// The values of one run: an object, as those of an attributed string are.
final class _ApxRunAttributes: NSObject { let all: [ObjectIdentifier: AnyHashable]; init(_ a: [ObjectIdentifier: AnyHashable]) { all = a }
  override func isEqual(_ o: Any?) -> Bool { (o as? _ApxRunAttributes)?.all == all }
  override var hash: Int { all.count }
}
/// An image among the letters, made anew each time the text is shown.
final class _ApxTextPicture: NSTextAttachment {
  var of: Image?, color = UIColor.clear
  func isSame(_ o: _ApxTextPicture) -> Bool { of == o.of && bounds == o.bounds && color == o.color }
}
private extension NSAttributedString {
  /// As it looks: a color or picture is another object when the text was put together again.
  func looksLike(_ o: NSAttributedString, _ t: UITraitCollection) -> Bool {
    if self === o || isEqual(o) { return true }
    if string != o.string { return false }
    func same(_ a: Any, _ b: Any) -> Bool {
      if let x = a as? UIColor, let y = b as? UIColor { return x == y || x.resolvedColor(with: t) == y.resolvedColor(with: t) }
      if let x = a as? _ApxTextPicture, let y = b as? _ApxTextPicture { return x === y || x.isSame(y) }
      return (a as AnyObject).isEqual(b)
    }
    var i = 0
    while i < length {
      var r = NSRange(), q = NSRange()
      let a = attributes(at: i, effectiveRange: &r), b = o.attributes(at: i, effectiveRange: &q)
      if a.count != b.count || !a.allSatisfy({ k, v in b[k].map { same(v, $0) } ?? false }) { return false }
      i = max(i + 1, min(NSMaxRange(r), NSMaxRange(q)))
    }
    return true
  }
}
private func looksLike(_ a: _ApxFill, _ b: _ApxFill, _ t: UITraitCollection) -> Bool {
  switch (a, b) {
  case (.gradient(let x), .gradient(let y)): return _apxSame(x.kind, y.kind) && x.stops.count == y.stops.count && zip(x.stops, y.stops).allSatisfy { $0.at == $1.at && looksLike($0.fill, $1.fill, t) }
  case (.opacity(let p, let x), .opacity(let q, let y)): return p == q && looksLike(x, y, t)
  case (.blended(let p, let x), .blended(let q, let y)): return p == q && looksLike(x, y, t)
  case (.shadowed(let p, let x), .shadowed(let q, let y)): return p.radius == q.radius && p.x == q.x && p.y == q.y && p.isInner == q.isInner && looksLike(p.color, q.color, t) && looksLike(x, y, t)
  case (.material(let p), .material(let q)): return p == q
  case (.image(let p), .image(let q)): return p.image === q.image && p.part == q.part && p.scale == q.scale && p.origin == q.origin
  case (.anchored(let p, let x), .anchored(let q, let y)): return p == q && looksLike(x, y, t)
  case (.other(let p), .other(let q)): return p === q
  default: if a.solid != nil && b.solid != nil { return a.uiColor.resolvedColor(with: t) == b.uiColor.resolvedColor(with: t) }; return false
  }
}

/// A text in its place, which TextKit laid out. Its glyphs are the characters here.
final class _ApxLaidText {
  let storage: NSTextStorage, manager = NSLayoutManager(), container: NSTextContainer, traits: UITraitCollection
  /// Where it begins in the view. UNDOCUMENTED: at the top also when the renderer wants more room than the text has.
  let start = CGPoint.zero
  /// A style that is more than one color, over all of the text.
  let painted: _ApxFill?
  private let source: NSAttributedString, size: CGSize
  init(_ s: NSAttributedString, _ z: CGSize, lines: Int, _ mode: NSLineBreakMode, _ t: UITraitCollection, _ fill: _ApxFill?) {
    storage = NSTextStorage(attributedString: s); traits = t; painted = fill; source = s; size = z
    container = NSTextContainer(size: CGSize(width: z.width + 0.01, height: 1e6))
    container.lineFragmentPadding = 0; container.maximumNumberOfLines = lines; container.lineBreakMode = mode
    manager.addTextContainer(container); storage.addLayoutManager(manager)
  }
  /// Two are the same when they look the same: who reads a layout in each update must not see another one each time.
  func looksLike(_ o: _ApxLaidText) -> Bool {
    if self === o { return true }
    let a = container, b = o.container
    if size != o.size || a.maximumNumberOfLines != b.maximumNumberOfLines || a.lineBreakMode != b.lineBreakMode || traits != o.traits || (painted == nil) != (o.painted == nil) { return false }
    if let p = painted, let q = o.painted, !SwiftUI.looksLike(p, q, traits) { return false }
    return source.looksLike(o.source, traits)
  }
  /// The characters of a range that stand together.
  func letters(_ r: NSRange) -> [NSRange] {
    let s = storage.string as NSString
    var out: [NSRange] = [], i = r.location
    while i < NSMaxRange(r) { let c = NSIntersectionRange(s.rangeOfComposedCharacterSequence(at: i), r); out.append(c); i = max(i + 1, NSMaxRange(c)) }
    return out
  }
  func bounds(_ r: NSRange, baseline: CGFloat) -> Text.Layout.TypographicBounds {
    var b = Text.Layout.TypographicBounds()
    let box = manager.boundingRect(forGlyphRange: r, in: container)
    b.origin = CGPoint(x: start.x + box.minX, y: baseline); b.width = box.width
    storage.enumerateAttributes(in: r) { a, _, _ in
      let f = a[.font] as? UIFont ?? .systemFont(ofSize: 17), up = a[.baselineOffset] as? CGFloat ?? 0, picture = (a[.attachment] as? NSTextAttachment)?.bounds ?? .zero
      b.ascent = max(b.ascent, f.ascender + up, picture.maxY); b.descent = max(b.descent, -f.descender - up, -picture.minY); b.leading = max(b.leading, f.leading)
    }
    return b
  }
  func lines() -> [Text.Layout.Line] {
    var out: [Text.Layout.Line] = []
    let all = NSRange(location: 0, length: storage.length)
    manager.enumerateLineFragments(forGlyphRange: all) { [self] rect, _, _, r, _ in
      let base = start.y + rect.minY + manager.location(forGlyphAt: r.location).y
      var runs: [Text.Layout.Run] = []
      storage.enumerateAttributes(in: r) { _, part, _ in
        // Text that goes the other way is a run of its own.
        var from = part.location, i = from + 1
        func goesLeft(_ k: Int) -> Bool { storage.string.isEmpty ? false : (storage.string as NSString).character(at: k).isRightToLeft }
        while i <= NSMaxRange(part) {
          if i == NSMaxRange(part) || goesLeft(i) != goesLeft(from) { runs.append(Text.Layout.Run(text: self, range: NSRange(location: from, length: i - from), baseline: base, isRightToLeft: goesLeft(from))); from = i }
          i += 1
        }
      }
      let b = bounds(r, baseline: base)
      out.append(Text.Layout.Line(origin: b.origin, runs: runs, bounds: b))
    }
    return out
  }
  var isTruncated: Bool {
    guard storage.length > 0 else { return false }
    let shown = manager.glyphRange(for: container)
    return NSMaxRange(shown) < storage.length || shown.length > 0 && manager.truncatedGlyphRange(inLineFragmentForGlyphAt: NSMaxRange(shown) - 1).location != NSNotFound
  }
  func draw(_ r: NSRange, moved: CGPoint, in g: GraphicsContext) {
    g._apx.draw { c in
      UIGraphicsPushContext(c)
      let at = CGPoint(x: start.x + moved.x, y: start.y + moved.y)
      func letters() { traits.performAsCurrent { manager.drawGlyphs(forGlyphRange: r, at: at) } }
      // UNDOCUMENTED: a part that the renderer moves takes its colors along.
      if let painted { painted.paint(through: letters, in: c, CGRect(origin: at, size: size), traits) } else { letters() }
      UIGraphicsPopContext()
    }
  }
}
extension unichar { var isRightToLeft: Bool { (0x590 ... 0x8ff).contains(self) || (0xfb1d ... 0xfdff).contains(self) || (0xfe70 ... 0xfeff).contains(self) } }

extension Text {
  public struct Layout: RandomAccessCollection, Equatable {
    @frozen public struct CharacterIndex: Hashable, Comparable, Strideable, Sendable, BitwiseCopyable {      // LAYOUT: guess
      var value: Int
      public static func < (a: Self, b: Self) -> Bool { a.value < b.value }
      public func distance(to other: Self) -> Int { other.value - value }
      public func advanced(by n: Int) -> Self { Self(value: value + n) }
    }
    @frozen public struct DrawingOptions: OptionSet, Sendable, BitwiseCopyable {
      public let rawValue: UInt32
      @inlinable public init(rawValue: UInt32) { self.rawValue = rawValue }
      /// Nothing here moves a letter to a whole pixel.
      @inlinable public static var disablesSubpixelQuantization: DrawingOptions { DrawingOptions(rawValue: 1) }
    }
    @frozen public struct TypographicBounds: Equatable, Sendable, BitwiseCopyable {              // LAYOUT: guess
      public var origin: CGPoint, width: CGFloat, ascent: CGFloat, descent: CGFloat, leading: CGFloat
      public init() { origin = .zero; width = 0; ascent = 0; descent = 0; leading = 0 }
      public var rect: CGRect { CGRect(x: origin.x, y: origin.y - ascent, width: width, height: ascent + descent) }
    }
    public struct Line: RandomAccessCollection, Equatable {
      /// Of its baseline. One that is moved is drawn there.
      public var origin: CGPoint { didSet { let d = CGPoint(x: origin.x - oldValue.x, y: origin.y - oldValue.y); moved.x += d.x; moved.y += d.y } }
      var runs: [Run], bounds: TypographicBounds, moved = CGPoint.zero
      init(origin o: CGPoint, runs r: [Run], bounds b: TypographicBounds) { origin = o; runs = r; bounds = b }
      public var startIndex: Int { 0 }
      public var endIndex: Int { runs.count }
      public subscript(i: Int) -> Run { var r = runs[i]; r.moved = moved; return r }
      public var typographicBounds: TypographicBounds { bounds.moved(moved) }
    }
    /// A range of characters in one look.
    public struct Run: RandomAccessCollection, Equatable {
      public typealias SubSequence = RunSlice
      let text: _ApxLaidText, range: NSRange, baseline: CGFloat, isRightToLeft: Bool, letters: [NSRange]
      var moved = CGPoint.zero
      init(text t: _ApxLaidText, range r: NSRange, baseline b: CGFloat, isRightToLeft d: Bool) { text = t; range = r; baseline = b; isRightToLeft = d; letters = t.letters(r) }
      public static func == (a: Run, b: Run) -> Bool { a.range == b.range && a.moved == b.moved && a.text.looksLike(b.text) }
      public var startIndex: Int { 0 }
      public var endIndex: Int { letters.count }
      public subscript(i: Int) -> RunSlice { RunSlice(run: self, indices: i ..< i + 1) }
      public subscript(bounds: Range<Int>) -> RunSlice { RunSlice(run: self, indices: bounds) }
      public subscript<T: TextAttribute>(key: T.Type) -> T? {
        guard range.length > 0 else { return nil }
        return (text.storage.attribute(.apxAttributes, at: range.location, effectiveRange: nil) as? _ApxRunAttributes)?.all[ObjectIdentifier(T.self)]?.base as? T
      }
      public var typographicBounds: TypographicBounds { text.bounds(range, baseline: baseline).moved(moved) }
      public var layoutDirection: LayoutDirection { isRightToLeft ? .rightToLeft : .leftToRight }
      public var characterIndices: [CharacterIndex] { letters.map { CharacterIndex(value: $0.location) } }
    }
    public struct RunSlice: RandomAccessCollection, Equatable {
      public typealias SubSequence = RunSlice
      public typealias Indices = Range<Int>
      public var run: Run
      public var indices: Range<Int>
      public init(run: Run, indices: Range<Int>) { self.run = run; self.indices = indices }
      var range: NSRange {
        guard let first = indices.first, let last = indices.last else { return NSRange(location: run.range.location, length: 0) }
        return NSUnionRange(run.letters[first], run.letters[last])
      }
      public var startIndex: Int { indices.lowerBound }
      public var endIndex: Int { indices.upperBound }
      public subscript(i: Int) -> RunSlice { RunSlice(run: run, indices: i ..< i + 1) }
      public subscript(bounds: Range<Int>) -> RunSlice { RunSlice(run: run, indices: bounds) }
      public subscript<T: TextAttribute>(key: T.Type) -> T? { run[key] }
      public var typographicBounds: TypographicBounds { run.text.bounds(range, baseline: run.baseline).moved(run.moved) }
      public var characterIndices: [CharacterIndex] { indices.map { CharacterIndex(value: run.letters[$0].location) } }
    }
    let lines: [Line], text: _ApxLaidText
    public let isTruncated: Bool
    public static func == (a: Layout, b: Layout) -> Bool { a.text.looksLike(b.text) }
    init(_ t: _ApxLaidText) { text = t; isTruncated = t.isTruncated; lines = t.lines() }
    public var startIndex: Int { 0 }
    public var endIndex: Int { lines.count }
    public subscript(i: Int) -> Line { lines[i] }
  }
  /// The layout of every text below the reader, as it is on the screen.
  public struct LayoutKey: PreferenceKey, Sendable {
    public struct AnchoredLayout: Equatable { public var origin: Anchor<CGPoint>, layout: Text.Layout }
    public static var defaultValue: [AnchoredLayout] { [] }
    public static func reduce(value: inout [AnchoredLayout], nextValue: () -> [AnchoredLayout]) { value += nextValue() }
  }
}
private extension Text.Layout.TypographicBounds { func moved(_ d: CGPoint) -> Self { var b = self; b.origin.x += d.x; b.origin.y += d.y; return b } }

extension GraphicsContext {
  public func draw(_ line: Text.Layout.Line, options: Text.Layout.DrawingOptions = .init()) { for r in line { draw(r, options: options) } }
  public func draw(_ run: Text.Layout.Run, options: Text.Layout.DrawingOptions = .init()) { run.text.draw(run.range, moved: run.moved, in: self) }
  public func draw(_ slice: Text.Layout.RunSlice, options: Text.Layout.DrawingOptions = .init()) { slice.run.text.draw(slice.range, moved: slice.run.moved, in: self) }
}

// MARK: The renderer

@preconcurrency public protocol TextRenderer: Animatable {
  func draw(layout: Text.Layout, in ctx: inout GraphicsContext)
  func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize
  var displayPadding: EdgeInsets { get }
}
extension TextRenderer {
  public func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize { text.sizeThatFits(proposal) }
  public var displayPadding: EdgeInsets { EdgeInsets() }
}
public struct TextProxy {
  let size: (ProposedViewSize) -> CGSize
  public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { size(proposal) }
}
/// The renderer of the texts below, without its type.
final class _ApxTextDrawing {
  let draw: (Text.Layout, inout GraphicsContext) -> Void, size: (ProposedViewSize, TextProxy) -> CGSize, padding: EdgeInsets
  init<R: TextRenderer>(_ r: R) { draw = { r.draw(layout: $0, in: &$1) }; size = { r.sizeThatFits(proposal: $0, text: $1) }; padding = r.displayPadding }
}
extension EnvironmentValues {
  private enum Renderer {}
  var textDrawing: _ApxTextDrawing? { get { self[_ApxKey(Renderer.self, nil)] } set { self[_ApxKey(Renderer.self, nil)] = newValue } }
}
/// With what of the renderer can be animated.
private struct _ApxTextRendering<R: TextRenderer>: ViewModifier, Animatable {
  var renderer: R
  var animatableData: R.AnimatableData { get { renderer.animatableData } set { renderer.animatableData = newValue } }
  func body(content: Content) -> some View { content.environment(\.textDrawing, _ApxTextDrawing(renderer)) }
}
extension View { nonisolated public func textRenderer<T: TextRenderer>(_ renderer: T) -> some View { modifier(_ApxTextRendering(renderer: renderer)) } }

/// Over a label that draws nothing itself: larger than it by what the renderer asks for.
final class _ApxTextCanvas: UIView {
  var paint: ((CGContext) -> Void)?
  init() { super.init(frame: .zero); isOpaque = false; isUserInteractionEnabled = false; contentMode = .redraw }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  override func draw(_ r: CGRect) { if let c = UIGraphicsGetCurrentContext() { paint?(c) } }
  override func traitCollectionDidChange(_ p: UITraitCollection?) { super.traitCollectionDidChange(p); setNeedsDisplay() }
}
extension _ApxTextLabel {
  /// As it is drawn, without the smaller size that `minimumScaleFactor` may have chosen.
  func layout() -> Text.Layout? {
    guard let new = laidText() else { return nil }
    if let known, known.text.looksLike(new) { return known }
    known = Text.Layout(new); return known
  }
  func laidText() -> _ApxLaidText? {
    guard let text = attributedText, bounds.width > 0 else { return nil }
    let s = NSMutableAttributedString(attributedString: text)
    // The label's own way to align is no attribute of the text. Where it ends with dots is said by the number of lines: a paragraph that is
    // cut by its own style has one line only.
    s.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: s.length)) { v, r, _ in
      let own = v as? NSParagraphStyle, p = (own?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
      if own == nil { p.alignment = textAlignment }
      p.lineBreakMode = .byWordWrapping
      s.addAttribute(.paragraphStyle, value: p, range: r)
    }
    return _ApxLaidText(s, bounds.size, lines: numberOfLines, lineBreakMode, traitCollection, painted)
  }
  func render(with d: _ApxTextDrawing?, _ e: EnvironmentValues) {
    drawing = d
    guard let d else { canvas?.removeFromSuperview(); canvas = nil; setNeedsDisplay(); return }
    let v = canvas ?? { let v = _ApxTextCanvas(); addSubview(v); canvas = v; setNeedsDisplay(); return v }(), rtl = e.layoutDirection == .rightToLeft
    let left = rtl ? d.padding.trailing : d.padding.leading, right = rtl ? d.padding.leading : d.padding.trailing
    room = UIEdgeInsets(top: d.padding.top, left: left, bottom: d.padding.bottom, right: right)
    v.paint = { [unowned self] c in
      guard !isCovered, let l = layout() else { return }
      c.translateBy(x: left, y: d.padding.top)
      var g = GraphicsContext(c, _ApxCanvasWorld(environment: e, traits: traitCollection, symbols: nil), bounds)
      d.draw(l, &g)
    }
    place()
    v.setNeedsDisplay()
  }
  func place() { canvas?.frame = CGRect(x: -room.left, y: -room.top, width: bounds.width + room.left + room.right, height: bounds.height + room.top + room.bottom) }
}
#endif
