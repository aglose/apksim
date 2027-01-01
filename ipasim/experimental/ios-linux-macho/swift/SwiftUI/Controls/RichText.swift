// A TextEditor of an AttributedString: its selection with the attributes that are typed next, and what formatting an editor lets in.
// UNDOCUMENTED where the documentation says no more than the name; DESIGN.md, 8.
#if canImport(UIKit)
import Foundation
import UIKit

// MARK: The selection

public struct AttributedTextSelection: Equatable, Sendable {
  @frozen public enum Indices: Equatable, Sendable {
    case insertionPoint(AttributedString.Index)
    case ranges(RangeSet<AttributedString.Index>)
  }
  /// nil: nothing was selected yet, which is the end of the text.
  var indices: Indices?, typing: AttributeContainer?
  public init() {}
  public init(insertionPoint: AttributedString.Index, typingAttributes: AttributeContainer? = nil) { indices = .insertionPoint(insertionPoint); typing = typingAttributes }
  public init(range: Range<AttributedString.Index>) { indices = range.isEmpty ? .insertionPoint(range.lowerBound) : .ranges(RangeSet(range)) }
  public init(ranges: RangeSet<AttributedString.Index>) { indices = .ranges(ranges) }
  public func indices(in text: AttributedString) -> Indices {
    switch indices {
    case nil: return .insertionPoint(text.endIndex)
    case .insertionPoint(let i): return .insertionPoint(min(max(i, text.startIndex), text.endIndex))
    case .ranges(let r)?:
      if let last = r.ranges.last, last.upperBound <= text.endIndex { return .ranges(r) }
      return r.ranges.isEmpty ? .insertionPoint(text.endIndex) : .ranges(r.intersection(RangeSet(text.startIndex..<text.endIndex)))
    }
  }
  /// Those of the next letter: what the app or the user chose, or those of the letter before, as far as added text takes them over.
  public func typingAttributes(in text: AttributedString) -> AttributeContainer {
    if let typing { return typing }
    switch indices(in: text) {
    case .insertionPoint(let i): return _apxBefore(i, text)
    case .ranges(let r): return r.ranges.first.flatMap { f in text[f].runs.first?.attributes } ?? AttributeContainer()
    }
  }
  /// Of each run that is selected, in order; of an insertion point those that are typed.
  public func attributes(in text: AttributedString) -> Attributes {
    switch indices(in: text) {
    case .insertionPoint: return Attributes(all: [typingAttributes(in: text)])
    case .ranges(let r): return Attributes(all: r.ranges.flatMap { text[$0].runs.map(\.attributes) })
    }
  }
  public struct Attributes: Sequence, Sendable {
    let all: [AttributeContainer]
    public func makeIterator() -> IndexingIterator<[AttributeContainer]> { all.makeIterator() }
    public subscript<K: AttributedStringKey>(_: K.Type) -> [K.Value?] where K.Value: Sendable { all.map { $0[K.self] } }
  }
}
private func _apxBefore(_ i: AttributedString.Index, _ s: AttributedString) -> AttributeContainer {
  if s.startIndex == s.endIndex { return AttributeContainer() }
  // At the start of the text or of a paragraph there is no letter before, only the one after.
  let at = i > s.startIndex ? s.characters.index(before: i) : i
  return s.runs[at].attributes.filter(inheritedByAddedText: true)
}
extension AttributedString {
  /// Where a selection stands after a change of the letters: with the text that it had.
  public mutating func transform<E>(updating selection: inout AttributedTextSelection, body: (inout AttributedString) throws(E) -> Void) throws(E) {
    switch selection.indices(in: self) {
    case .insertionPoint(let i):
      var r = i..<i
      try transform(updating: &r, body: body)
      let typing = selection.typing
      selection = .init(insertionPoint: r.lowerBound, typingAttributes: typing)
    case .ranges(let s):
      var r = Array(s.ranges)
      try transform(updating: &r, body: body)
      selection = .init(ranges: RangeSet(r))
    }
  }
  /// The attributes of what is selected; at an insertion point, of what is typed there next.
  public mutating func transformAttributes<E>(in selection: inout AttributedTextSelection, body: (inout AttributeContainer) throws(E) -> Void) throws(E) {
    switch selection.indices(in: self) {
    case .insertionPoint(let i):
      var a = selection.typingAttributes(in: self)
      try body(&a)
      selection = .init(insertionPoint: i, typingAttributes: a)
    case .ranges(let all):
      var parts: [(Range<Index>, AttributeContainer)] = []
      for r in all.ranges { for run in self[r].runs { var a = run.attributes; try body(&a); parts.append((run.range, a)) } }
      transform(updating: &selection) { s in for (r, a) in parts { s[r].setAttributes(a) } }
    }
  }
  /// What was selected goes, the text is there, and the insertion point is behind it.
  public mutating func replaceSelection(_ selection: inout AttributedTextSelection, with text: some AttributedStringProtocol) {
    var new = AttributedString()
    new.append(text)
    var spans: [NSRange], first = 0
    switch selection.indices(in: self) {
    case .insertionPoint(let i): spans = [_apxSpan(i..<i, self)]
    case .ranges(let r): spans = r.ranges.map { _apxSpan($0, self) }
    }
    first = spans.first?.location ?? utf16.count
    for s in spans.dropFirst().reversed() { removeSubrange(_apxRange(s, self)) }
    replaceSubrange(_apxRange(spans.first ?? NSRange(location: first, length: 0), self), with: new)
    selection = .init(insertionPoint: utf16.index(startIndex, offsetBy: first + new.utf16.count))
  }
  public mutating func replaceSelection(_ selection: inout AttributedTextSelection, withCharacters characters: some Collection<Character>) {
    let a = selection.typingAttributes(in: self)
    replaceSelection(&selection, with: AttributedString(String(characters), attributes: a))
  }
  public subscript(_ selection: AttributedTextSelection) -> DiscontiguousAttributedSubstring {
    if case .ranges(let r) = selection.indices(in: self) { return self[r] }
    return self[RangeSet<Index>()]
  }
}
/// In UTF-16 units, as the kit counts.
private func _apxSpan(_ r: Range<AttributedString.Index>, _ s: AttributedString) -> NSRange {
  let a = s.utf16.distance(from: s.startIndex, to: r.lowerBound)
  return NSRange(location: a, length: s.utf16.distance(from: r.lowerBound, to: r.upperBound))
}
private func _apxRange(_ r: NSRange, _ s: AttributedString) -> Range<AttributedString.Index> {
  let n = s.utf16.count, a = s.utf16.index(s.startIndex, offsetBy: min(r.location, n))
  return a..<s.utf16.index(a, offsetBy: min(r.length, n - min(r.location, n)))
}

// MARK: What formatting an editor lets in

public protocol AttributedTextFormattingDefinition<Scope> {
  associatedtype Scope: AttributeScope
  associatedtype Body: AttributedTextFormattingDefinition
  @AttributedTextFormatting.DefinitionBuilder<Scope> var body: Body { get }
}
extension AttributedTextFormattingDefinition where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }
extension Never: AttributedTextFormattingDefinition { public typealias Scope = AttributeScopes.SwiftUIAttributes }
/// Changes one attribute, as the others of its run say.
public protocol AttributedTextValueConstraint<Scope, AttributeKey>: Hashable, Sendable, AttributedTextFormattingDefinition where Body == Never {
  associatedtype AttributeKey: AttributedStringKey
  typealias Attributes = AttributedTextFormatting.Attributes<Scope>
  func constrain(_ container: inout Attributes)
}
public enum AttributedTextFormatting {
  /// The attributes of a run, by the names in the scope.
  @dynamicMemberLookup public struct Attributes<Scope: AttributeScope> {
    var all: AttributeContainer
    public subscript<K: AttributedStringKey>(dynamicMember path: KeyPath<Scope, K>) -> K.Value? where K.Value: Sendable { get { all[K.self] } set { all[K.self] = newValue } }
    public subscript<K: AttributedStringKey>(_: K.Type) -> K.Value? where K.Value: Sendable { get { all[K.self] } set { all[K.self] = newValue } }
  }
  /// All that a scope has.
  public struct EmptyDefinition<Scope: AttributeScope>: AttributedTextFormattingDefinition { public typealias Body = Never; public init() {} }
  /// Only some values of an attribute; for the others the default.
  public struct ValueConstraint<Scope: AttributeScope, AttributeKey: AttributedStringKey>: AttributedTextValueConstraint where AttributeKey.Value: Sendable & Hashable {
    public typealias Body = Never
    let values: Set<AttributeKey.Value?>, other: AttributeKey.Value?
    public init(for key: KeyPath<Scope, AttributeKey>, values: Set<AttributeKey.Value?>, default other: AttributeKey.Value?) { self.values = values; self.other = other }
    public func constrain(_ container: inout Attributes<Scope>) { if !values.contains(container.all[AttributeKey.self]) { container.all[AttributeKey.self] = other } }
  }
  public struct TupleDefinition<Scope: AttributeScope>: AttributedTextFormattingDefinition {
    public typealias Body = Never
    let parts: [any AttributedTextFormattingDefinition]
  }
  @resultBuilder public enum DefinitionBuilder<Scope: AttributeScope> {
    public static func buildExpression<D: AttributedTextFormattingDefinition>(_ d: D) -> D where D.Scope == Scope { d }
    public static func buildBlock() -> EmptyDefinition<Scope> { EmptyDefinition() }
    public static func buildBlock<D: AttributedTextFormattingDefinition>(_ d: D) -> D where D.Scope == Scope { d }
    public static func buildBlock<each D: AttributedTextFormattingDefinition>(_ d: repeat each D) -> TupleDefinition<Scope> {
      var all: [any AttributedTextFormattingDefinition] = []
      repeat all.append(each d)
      return TupleDefinition(parts: all)
    }
  }
}
private protocol _ApxTuple { var parts: [any AttributedTextFormattingDefinition] { get } }
extension AttributedTextFormatting.TupleDefinition: _ApxTuple {}

/// A definition as the editor uses it: what stays of a text, and what a run becomes.
struct _ApxFormatting {
  let keys: [any AttributedStringKey.Type], rules: [(inout AttributeContainer) -> Void]
  init<D: AttributedTextFormattingDefinition>(_ d: D) {
    var all: [(inout AttributeContainer) -> Void] = []
    func rule<C: AttributedTextValueConstraint>(_ c: C) -> (inout AttributeContainer) -> Void {
      { a in
        // It is to change this one attribute alone.
        var held = AttributedTextFormatting.Attributes<C.Scope>(all: a)
        c.constrain(&held)
        _apxCopy(C.AttributeKey.self, held.all, &a)
      }
    }
    func visit<E: AttributedTextFormattingDefinition>(_ e: E) {
      if let t = e as? any _ApxTuple { for p in t.parts { visit(p) } } else if let c = e as? any AttributedTextValueConstraint { all.append(rule(c)) } else if E.Body.self != Never.self { visit(e.body) }
    }
    visit(d)
    keys = Array(D.Scope.attributeKeys); rules = all
  }
  func apply(_ a: AttributeContainer) -> AttributeContainer {
    let given = a
    var a = AttributeContainer()
    for k in keys { _apxCopy(k, given, &a) }
    for r in rules { r(&a) }
    return a
  }
  func apply(_ s: AttributedString) -> AttributedString {
    var out = AttributedString()
    for r in s.runs { out.append(AttributedString(String(s[r.range].characters), attributes: apply(r.attributes))) }
    return out == s ? s : out
  }
}
private func _apxCopy<K: AttributedStringKey>(_: K.Type, _ from: AttributeContainer, _ to: inout AttributeContainer) { to[K.self] = from[K.self] }

extension EnvironmentValues {
  private enum Formatting {}
  var formatting: _ApxFormatting? { get { self[_ApxKey(Formatting.self, nil)] } set { self[_ApxKey(Formatting.self, nil)] = newValue } }
}
extension View {
  /// UNDOCUMENTED: that it counts for what an editor shows and for what it writes, but not for a text that nobody edits.
  nonisolated public func attributedTextFormattingDefinition<D: AttributedTextFormattingDefinition>(_ definition: D) -> some View { environment(\.formatting, _ApxFormatting(definition)) }
  nonisolated public func attributedTextFormattingDefinition<S: AttributeScope>(_ scope: KeyPath<AttributeScopes, S.Type>) -> some View { environment(\.formatting, _ApxFormatting(AttributedTextFormatting.EmptyDefinition<S>())) }
}

// MARK: The editor

final class _ApxFormatBar: UIToolbar {}
extension EnvironmentValues {
  private enum Hidden {}
  var formatControlsHidden: TextInputFormattingControlPlacement.Set { get { self[_ApxKey(Hidden.self, [])] } set { self[_ApxKey(Hidden.self, [])] = newValue } }
}
extension View {
  /// Documented: an editor has them in both places by itself, if its text is an AttributedString. UNDOCUMENTED: which they are; here bold, italic and underlined.
  nonisolated public func textInputFormattingControlVisibility(_ visibility: Visibility, for placement: TextInputFormattingControlPlacement.Set) -> some View {
    transformEnvironment(\.formatControlsHidden) { if visibility == .hidden { $0.formUnion(placement) } else { $0.subtract(placement) } }
  }
}

struct _ApxRich { let text: Binding<AttributedString>, selection: Binding<AttributedTextSelection>? }
extension TextEditor {
  nonisolated public init(text: Binding<AttributedString>, selection: Binding<AttributedTextSelection>? = nil) {
    self.init(text: Binding(get: { String(text.wrappedValue.characters) }, set: { _ in }))
    rich = _ApxRich(text: text, selection: selection)
  }
}
/// The kit's text view shows the text as `Text` would. What is typed is found by comparing, and gets the attributes that the selection says.
/// A paste is plain text.
final class _ApxRichEditorNode: _ApxEditorNode {
  private var own = AttributedTextSelection(), isWriting = false
  init(_ r: _ApxRich, _ cx: _ApxContext) { now = r; super.init(cx) }
  var now: _ApxRich
  private var selection: AttributedTextSelection {
    get { now.selection?.wrappedValue ?? own }
    set { if let b = now.selection { if b.wrappedValue != newValue { b.wrappedValue = newValue } } else { own = newValue } }
  }
  private func allowed(_ s: AttributedString) -> AttributedString { context.environment.formatting?.apply(s) ?? s }
  private func pictured(_ s: AttributedString) -> NSAttributedString {
    let e = context.environment, all = NSMutableAttributedString()
    for r in _ApxAttributedStorage(s).runs(e, _ApxTextLook(e)) { all.append(r.attributed(e)) }
    if e.multilineTextAlignment != .leading {
      all.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: all.length)) { v, r, _ in
        let p = (v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        if p.alignment == .natural { p.alignment = ui.textAlignment; all.addAttribute(.paragraphStyle, value: p, range: r) }
      }
    }
    return all
  }
  // MARK: What the user does to the look of what is selected, or of what is typed next
  private func change(_ f: (inout AttributeContainer, [NSAttributedString.Key: Any]) -> Void) {
    var s = now.text.wrappedValue, at = selection
    s.transformAttributes(in: &at) { a in f(&a, pictured(AttributedString("x", attributes: a)).attributes(at: 0, effectiveRange: nil)) }
    now.text.wrappedValue = allowed(s); selection = at
    after(.change) { [weak self] in if let self, self.isAlive { self.sync() } }
  }
  /// Whether all of it is so: then it goes, and else every part gets it.
  private func isAll(_ f: @escaping ([NSAttributedString.Key: Any]) -> Bool) -> Bool {
    var s = now.text.wrappedValue, at = selection, all = true
    s.transformAttributes(in: &at) { a in if !f(pictured(AttributedString("x", attributes: a)).attributes(at: 0, effectiveRange: nil)) { all = false } }
    return all
  }
  private func base(_ a: AttributeContainer) -> Font { a.swiftUI.font ?? context.environment.font ?? .body }
  func toggle(_ t: UIFontDescriptor.SymbolicTraits) {
    let on = isAll { ($0[.font] as? UIFont)?.fontDescriptor.symbolicTraits.contains(t) == true }
    change { a, _ in a.swiftUI.font = t == .traitBold ? base(a).bold(!on) : base(a).italic(!on) }
  }
  func toggleUnderline() {
    let on = isAll { ($0[.underlineStyle] as? Int ?? 0) != 0 }
    change { a, _ in a.swiftUI.underlineStyle = on ? nil : .single }
  }
  func grow(_ by: CGFloat) { change { a, now in if let f = now[.font] as? UIFont { a.swiftUI.font = base(a).pointSize(max(1, f.pointSize + by)) } } }
  /// The buttons over the keyboard, unless the app has said that they are not to be there, or has its own bar.
  private lazy var tools: _ApxFormatBar = {
    let b = _ApxFormatBar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
    func item(_ image: String, _ title: String, _ f: @escaping () -> Void) -> UIBarButtonItem {
      let i = UIBarButtonItem(title: nil, image: UIImage(systemName: image), primaryAction: UIAction { _ in f() }, menu: nil)
      i.accessibilityLabel = title; return i
    }
    b.items = [item("bold", "Bold") { [weak self] in self?.toggle(.traitBold) }, .flexibleSpace(), item("italic", "Italic") { [weak self] in self?.toggle(.traitItalic) }, .flexibleSpace(),
               item("underline", "Underline") { [weak self] in self?.toggleUnderline() }]
    return b
  }()

  override func setUp() {
    let hidden = context.environment.formatControlsHidden
    ui.allowsEditingTextAttributes = true; ui.hidesStyles = hidden.contains(.contextMenu)
    if hidden.contains(.inputAssistant) { if ui.inputAccessoryView is _ApxFormatBar { ui.inputAccessoryView = nil } } else if ui.inputAccessoryView == nil { ui.inputAccessoryView = tools }
    editor.selection = Binding(get: { nil }, set: { [weak self] in if let self, !self.isWriting, let r = $0?.range(in: self.ui.text) { self.went(r) } })
    isWriting = true                                          // the kit gives the font and colour that it is told to all letters
    super.setUp()
    isWriting = false
  }
  /// The user moved the cursor. After a letter this comes before the letter is in the app's text, and `typed` says where it stands.
  private func went(_ r: NSRange) {
    let s = now.text.wrappedValue
    if String(s.characters) != ui.text { return }
    if _apxSpan(selection, s) != r { selection = .init(range: _apxRange(r, s)) }
  }
  override func sync() {
    let s = allowed(now.text.wrappedValue), want = pictured(s), was = isWriting
    isWriting = true
    if ui.markedTextRange == nil, !(ui.attributedText ?? NSAttributedString()).isEqual(to: want) {
      let at = ui.selectedRange
      ui.attributedText = want
      ui.selectedRange = NSRange(location: min(at.location, want.length), length: min(at.length, max(0, want.length - at.location)))
      sizeChanged()
    }
    ui.hint.isHidden = !ui.text.isEmpty
    if ui.isFirstResponder {
      let r = _apxSpan(selection, s)
      if ui.selectedRange != r { ui.selectedRange = r }
      // Of the size of what comes next is the cursor.
      ui.typingAttributes = pictured(allowed(AttributedString("x", attributes: selection.typingAttributes(in: s)))).attributes(at: 0, effectiveRange: nil)
    }
    isWriting = was
  }
  override func typed() {
    let old = now.text.wrappedValue, a = Array(String(old.characters).utf16), b = Array(ui.text.utf16), caret = ui.selectedRange
    // What is behind the cursor stayed, and what is before the change.
    var last = 0, first = 0
    while last < min(a.count, b.count - caret.location), a[a.count - 1 - last] == b[b.count - 1 - last] { last += 1 }
    while first < min(a.count, b.count) - last, a[first] == b[first] { first += 1 }
    if first > 0, UTF16.isLeadSurrogate(a[first - 1]) { first -= 1 }
    if last > 0, UTF16.isTrailSurrogate(a[a.count - last]) { last -= 1 }
    let gone = NSRange(location: first, length: a.count - last - first), s = selection
    let attributes = _apxSpan(s, old) == gone || gone.length == 0 && _apxSpan(s, old).location == first ? s.typingAttributes(in: old)
      : (gone.length > 0 ? AttributedTextSelection(range: _apxRange(gone, old)) : .init(insertionPoint: _apxRange(gone, old).lowerBound)).typingAttributes(in: old)
    var new = old
    new.replaceSubrange(_apxRange(gone, old), with: AttributedString(String(decoding: b[first..<(b.count - last)], as: UTF16.self), attributes: attributes))
    new = allowed(new)
    now.text.wrappedValue = new
    selection = .init(range: _apxRange(caret, new))
    sizeChanged()
    after(.change) { [weak self] in if let self, self.isAlive { self.sync() } }
  }
}
private func _apxSpan(_ s: AttributedTextSelection, _ text: AttributedString) -> NSRange {
  switch s.indices(in: text) {
  case .insertionPoint(let i): return _apxSpan(i..<i, text)
  case .ranges(let r): return r.ranges.isEmpty ? NSRange(location: 0, length: 0) : _apxSpan(r.ranges.first!.lowerBound..<r.ranges.last!.upperBound, text)
  }
}
#endif
