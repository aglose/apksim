// TextField, SecureField and TextEditor: UIKit's field and text view, their traits from the environment, and what happens on return.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

// MARK: What a field shows and writes

/// The text of a field, or a value that is written as text. The app's text is written with each letter; so is a value with a format, if
/// what is there can be read. With a Formatter it is written when the editing ends.
struct _ApxTextSource {
  let get: () -> String, set: (String) -> Void, isText: Bool, waits: Bool
  init(_ b: Binding<String>) { get = { b.wrappedValue }; set = { b.wrappedValue = $0 }; isText = true; waits = false }
  init(get: @escaping () -> String, set: @escaping (String) -> Void, waits: Bool = false) { self.get = get; self.set = set; isText = false; self.waits = waits }
  init<F: ParseableFormatStyle>(_ v: Binding<F.FormatInput>, _ f: F) where F.FormatOutput == String {
    self.init(get: { f.format(v.wrappedValue) }, set: { if let n = try? f.parseStrategy.parse($0) { v.wrappedValue = n } })
  }
  init<F: ParseableFormatStyle>(_ v: Binding<F.FormatInput?>, _ f: F) where F.FormatOutput == String {
    self.init(get: { v.wrappedValue.map { f.format($0) } ?? "" }, set: { if $0.isEmpty { v.wrappedValue = nil } else if let n = try? f.parseStrategy.parse($0) { v.wrappedValue = n } })
  }
  init<V>(_ v: Binding<V>, _ f: Formatter) {
    let read = { (s: String) -> Void in
      var o: AnyObject?
      if f.getObjectValue(&o, for: s, errorDescription: nil), let n = o as? V { v.wrappedValue = n }
    }
    self.init(get: { f.string(for: v.wrappedValue) ?? "" }, set: read, waits: true)
  }
}

/// What is selected in a field, or where its cursor stands.
public struct TextSelection: Equatable, Hashable, Sendable {
  public enum Indices: Equatable, Hashable, Sendable {
    case selection(Range<String.Index>)
    case multiSelection(RangeSet<String.Index>)
  }
  public var indices: Indices
  public var affinity: TextSelectionAffinity = .automatic
  public init(range: Range<String.Index>) { indices = .selection(range) }
  public init(insertionPoint: String.Index) { indices = .selection(insertionPoint..<insertionPoint) }
  public init(ranges: RangeSet<String.Index>) { indices = .multiSelection(ranges) }
  public var isInsertion: Bool { switch indices { case .selection(let r): return r.isEmpty; case .multiSelection(let s): return s.isEmpty } }
  /// The one that UIKit can show: of several the whole from the first to the last.
  func range(in s: String) -> NSRange? {
    switch indices {
    case .selection(let r): return r.upperBound <= s.endIndex ? NSRange(r, in: s) : nil
    case .multiSelection(let m): return m.ranges.isEmpty || m.ranges.first!.lowerBound > s.endIndex ? nil : NSRange(m.ranges.first!.lowerBound..<min(m.ranges.last!.upperBound, s.endIndex), in: s)
    }
  }
}
public enum TextSelectionAffinity: Equatable, Hashable, Sendable { case automatic, upstream, downstream }

public struct TextField<Label: View>: View {
  let source: _ApxTextSource, prompt: Text?, label: Label
  var axis = Axis.horizontal, onEditingChanged: (Bool) -> Void = { _ in }, onCommit: () -> Void = {}, selection: Binding<TextSelection?>?
  nonisolated init(_ s: _ApxTextSource, _ p: Text?, _ l: Label) { source = s; prompt = p; label = l }
  nonisolated public init(text: Binding<String>, prompt: Text? = nil, @ViewBuilder label: () -> Label) { self.init(_ApxTextSource(text), prompt, label()) }
  nonisolated public init(text: Binding<String>, prompt: Text? = nil, axis: Axis, @ViewBuilder label: () -> Label) { self.init(_ApxTextSource(text), prompt, label()); self.axis = axis }
  nonisolated public init(text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil, @ViewBuilder label: () -> Label) { self.init(_ApxTextSource(text), prompt, label()); self.axis = axis ?? .horizontal; self.selection = selection }
  nonisolated public init<F: ParseableFormatStyle>(value: Binding<F.FormatInput>, format: F, prompt: Text? = nil, @ViewBuilder label: () -> Label) where F.FormatOutput == String { self.init(_ApxTextSource(value, format), prompt, label()) }
  nonisolated public init<F: ParseableFormatStyle>(value: Binding<F.FormatInput?>, format: F, prompt: Text? = nil, @ViewBuilder label: () -> Label) where F.FormatOutput == String { self.init(_ApxTextSource(value, format), prompt, label()) }
  nonisolated public init<V>(value: Binding<V>, formatter: Formatter, prompt: Text? = nil, @ViewBuilder label: () -> Label) { self.init(_ApxTextSource(value, formatter), prompt, label()) }
  public var body: some View {
    _ApxTextField(source: source, prompt: prompt, label: label, isSecure: false, isTall: axis == .vertical, editing: onEditingChanged, commit: onCommit, selection: selection)
  }
}
extension TextField where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void = { _ in }, onCommit: @escaping () -> Void = {}) { self.init(_ApxTextSource(text), nil, Text(titleKey)); self.onEditingChanged = onEditingChanged; self.onCommit = onCommit }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, onEditingChanged: @escaping (Bool) -> Void = { _ in }, onCommit: @escaping () -> Void = {}) { self.init(_ApxTextSource(text), nil, Text(title)); self.onEditingChanged = onEditingChanged; self.onCommit = onCommit }
  nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil) { self.init(text: text, selection: selection, prompt: prompt, axis: axis) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil) { self.init(text: text, selection: selection, prompt: prompt, axis: axis) { Text(title) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, axis: Axis) { self.init(_ApxTextSource(text), nil, Text(titleKey)); self.axis = axis }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, axis: Axis) { self.init(_ApxTextSource(text), nil, Text(title)); self.axis = axis }
  nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil, axis: Axis) { self.init(_ApxTextSource(text), prompt, Text(titleKey)); self.axis = axis }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, prompt: Text? = nil, axis: Axis) { self.init(_ApxTextSource(text), prompt, Text(title)); self.axis = axis }
  nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) { self.init(_ApxTextSource(text), prompt, Text(titleKey)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, prompt: Text? = nil) { self.init(_ApxTextSource(text), prompt, Text(title)) }
  nonisolated public init<F>(_ titleKey: LocalizedStringKey, value: Binding<F.FormatInput>, format: F, prompt: Text? = nil) where F: ParseableFormatStyle, F.FormatOutput == String { self.init(_ApxTextSource(value, format), prompt, Text(titleKey)) }
  nonisolated public init<F>(_ titleKey: LocalizedStringKey, value: Binding<F.FormatInput?>, format: F, prompt: Text? = nil) where F: ParseableFormatStyle, F.FormatOutput == String { self.init(_ApxTextSource(value, format), prompt, Text(titleKey)) }
  @_disfavoredOverload nonisolated public init<S, F>(_ title: S, value: Binding<F.FormatInput>, format: F, prompt: Text? = nil) where S: StringProtocol, F: ParseableFormatStyle, F.FormatOutput == String { self.init(_ApxTextSource(value, format), prompt, Text(title)) }
  @_disfavoredOverload nonisolated public init<S, F>(_ title: S, value: Binding<F.FormatInput?>, format: F, prompt: Text? = nil) where S: StringProtocol, F: ParseableFormatStyle, F.FormatOutput == String { self.init(_ApxTextSource(value, format), prompt, Text(title)) }
  nonisolated public init<V>(_ titleKey: LocalizedStringKey, value: Binding<V>, formatter: Formatter, prompt: Text? = nil) { self.init(_ApxTextSource(value, formatter), prompt, Text(titleKey)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, V>(_ title: S, value: Binding<V>, formatter: Formatter, prompt: Text? = nil) { self.init(_ApxTextSource(value, formatter), prompt, Text(title)) }
  nonisolated public init<V>(_ titleKey: LocalizedStringKey, value: Binding<V>, formatter: Formatter, onEditingChanged: @escaping (Bool) -> Void = { _ in }, onCommit: @escaping () -> Void = {}) { self.init(_ApxTextSource(value, formatter), nil, Text(titleKey)); self.onEditingChanged = onEditingChanged; self.onCommit = onCommit }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, V>(_ title: S, value: Binding<V>, formatter: Formatter, onEditingChanged: @escaping (Bool) -> Void = { _ in }, onCommit: @escaping () -> Void = {}) { self.init(_ApxTextSource(value, formatter), nil, Text(title)); self.onEditingChanged = onEditingChanged; self.onCommit = onCommit }
}

public struct SecureField<Label: View>: View {
  let text: Binding<String>, prompt: Text?, label: Label
  var onCommit: () -> Void = {}
  nonisolated public init(text: Binding<String>, prompt: Text? = nil, @ViewBuilder label: () -> Label) { self.text = text; self.prompt = prompt; self.label = label() }
  public var body: some View { _ApxTextField(source: _ApxTextSource(text), prompt: prompt, label: label, isSecure: true, isTall: false, editing: { _ in }, commit: onCommit) }
}
extension SecureField where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, prompt: Text?) { self.init(text: text, prompt: prompt) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, prompt: Text?) { self.init(text: text, prompt: prompt) { Text(title) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>) { self.init(text: text) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>) { self.init(text: text) { Text(title) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, text: Binding<String>, onCommit: @escaping () -> Void) { self.init(text: text) { Text(titleKey) }; self.onCommit = onCommit }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, text: Binding<String>, onCommit: @escaping () -> Void) { self.init(text: text) { Text(title) }; self.onCommit = onCommit }
}

public struct TextEditor: View {
  let text: Binding<String>, selection: Binding<TextSelection?>?
  var rich: _ApxRich?                                         // of an AttributedString: RichText.swift
  nonisolated public init(text: Binding<String>) { self.text = text; selection = nil }
  nonisolated public init(text: Binding<String>, selection: Binding<TextSelection?>) { self.text = text; self.selection = selection }
  public var body: some View { _ApxEditor(source: _ApxTextSource(text), selection: selection, rich: rich) }
}

// MARK: Styles

public protocol TextFieldStyle {}
public struct DefaultTextFieldStyle: TextFieldStyle { nonisolated public init() {} }
public struct PlainTextFieldStyle: TextFieldStyle { nonisolated public init() {} }
public struct RoundedBorderTextFieldStyle: TextFieldStyle { nonisolated public init() {} }
extension TextFieldStyle where Self == DefaultTextFieldStyle { @inlinable nonisolated public static var automatic: DefaultTextFieldStyle { DefaultTextFieldStyle() } }
extension TextFieldStyle where Self == PlainTextFieldStyle { @inlinable nonisolated public static var plain: PlainTextFieldStyle { PlainTextFieldStyle() } }
extension TextFieldStyle where Self == RoundedBorderTextFieldStyle { @inlinable nonisolated public static var roundedBorder: RoundedBorderTextFieldStyle { RoundedBorderTextFieldStyle() } }
public protocol TextEditorStyle {}
public struct AutomaticTextEditorStyle: TextEditorStyle { nonisolated public init() {} }
public struct PlainTextEditorStyle: TextEditorStyle { nonisolated public init() {} }
extension TextEditorStyle where Self == AutomaticTextEditorStyle { @inlinable nonisolated public static var automatic: AutomaticTextEditorStyle { AutomaticTextEditorStyle() } }
extension TextEditorStyle where Self == PlainTextEditorStyle { @inlinable nonisolated public static var plain: PlainTextEditorStyle { PlainTextEditorStyle() } }

public struct SubmitLabel: Sendable {
  let key: UIReturnKeyType
  public static var done: SubmitLabel { SubmitLabel(key: .done) }
  public static var go: SubmitLabel { SubmitLabel(key: .go) }
  public static var send: SubmitLabel { SubmitLabel(key: .send) }
  public static var join: SubmitLabel { SubmitLabel(key: .join) }
  public static var route: SubmitLabel { SubmitLabel(key: .route) }
  public static var search: SubmitLabel { SubmitLabel(key: .search) }
  public static var `return`: SubmitLabel { SubmitLabel(key: .default) }
  public static var next: SubmitLabel { SubmitLabel(key: .next) }
  public static var `continue`: SubmitLabel { SubmitLabel(key: .continue) }
}
public struct SubmitTriggers: OptionSet, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static var text: SubmitTriggers { SubmitTriggers(rawValue: 1) }
  public static var search: SubmitTriggers { SubmitTriggers(rawValue: 2) }
}
public struct TextInputAutocapitalization: Sendable {
  let type: UITextAutocapitalizationType
  public static var never: TextInputAutocapitalization { TextInputAutocapitalization(type: .none) }
  public static var words: TextInputAutocapitalization { TextInputAutocapitalization(type: .words) }
  public static var sentences: TextInputAutocapitalization { TextInputAutocapitalization(type: .sentences) }
  public static var characters: TextInputAutocapitalization { TextInputAutocapitalization(type: .allCharacters) }
  init(type: UITextAutocapitalizationType) { self.type = type }
  public init?(_ type: UITextAutocapitalizationType) { self.type = type }
}
public protocol TextSelectability { static var allowsSelection: Bool { get } }
public struct EnabledTextSelectability: TextSelectability { public init() {}; public static var allowsSelection: Bool { true } }
public struct DisabledTextSelectability: TextSelectability { public init() {}; public static var allowsSelection: Bool { false } }
extension TextSelectability where Self == EnabledTextSelectability { @inlinable public static var enabled: EnabledTextSelectability { EnabledTextSelectability() } }
extension TextSelectability where Self == DisabledTextSelectability { @inlinable public static var disabled: DisabledTextSelectability { DisabledTextSelectability() } }

extension EnvironmentValues {
  private enum Border {}
  private enum Content {}
  private enum Keyboard {}
  private enum Capitals {}
  private enum Correction {}
  private enum Return {}
  private enum Submits {}
  var hasFieldBorder: Bool { get { self[_ApxKey(Border.self, false)] } set { self[_ApxKey(Border.self, false)] = newValue } }
  public var textContentType: String? { get { self[_ApxKey(Content.self, nil)] } set { self[_ApxKey(Content.self, nil)] = newValue } }
  var keyboardType: UIKeyboardType { get { self[_ApxKey(Keyboard.self, .default)] } set { self[_ApxKey(Keyboard.self, .default)] = newValue } }
  var capitals: UITextAutocapitalizationType { get { self[_ApxKey(Capitals.self, .sentences)] } set { self[_ApxKey(Capitals.self, .sentences)] = newValue } }
  public var autocorrectionDisabled: Bool { get { disableAutocorrection ?? false } set { disableAutocorrection = newValue } }
  public var disableAutocorrection: Bool? { get { self[_ApxKey(Correction.self, nil)] } set { self[_ApxKey(Correction.self, nil)] = newValue } }
  var returnKey: UIReturnKeyType { get { self[_ApxKey(Return.self, .default)] } set { self[_ApxKey(Return.self, .default)] = newValue } }
  /// The `onSubmit` actions around a field, the nearest first. A search field runs those for `.search`.
  var submits: _ApxSubmits? { get { self[_ApxKey(Submits.self, nil)] } set { self[_ApxKey(Submits.self, nil)] = newValue } }
}
extension View {
  nonisolated public func textFieldStyle<S: TextFieldStyle>(_ style: S) -> some View { environment(\.hasFieldBorder, S.self == RoundedBorderTextFieldStyle.self) }
  /// The two of iOS look the same.
  nonisolated public func textEditorStyle(_ style: some TextEditorStyle) -> some View { self }
  nonisolated public func keyboardType(_ type: UIKeyboardType) -> some View { environment(\.keyboardType, type) }
  nonisolated public func textContentType(_ textContentType: UITextContentType?) -> some View { environment(\.textContentType, textContentType?.rawValue) }
  nonisolated public func textInputAutocapitalization(_ autocapitalization: TextInputAutocapitalization?) -> some View { environment(\.capitals, autocapitalization?.type ?? .sentences) }
  nonisolated public func autocapitalization(_ style: UITextAutocapitalizationType) -> some View { environment(\.capitals, style) }
  nonisolated public func disableAutocorrection(_ disable: Bool? = true) -> some View { environment(\.disableAutocorrection, disable) }
  nonisolated public func autocorrectionDisabled(_ disable: Bool = true) -> some View { environment(\.disableAutocorrection, disable) }
  nonisolated public func submitLabel(_ submitLabel: SubmitLabel) -> some View { environment(\.returnKey, submitLabel.key) }
  nonisolated public func onSubmit(of triggers: SubmitTriggers = .text, _ action: @escaping () -> Void) -> some View { modifier(_ApxSubmitModifier(triggers: triggers, action: action)) }
  nonisolated public func submitScope(_ isBlocking: Bool = true) -> some View { transformEnvironment(\.submits) { if isBlocking { $0 = nil } } }
}

// MARK: onSubmit

final class _ApxSubmits {
  let outer: _ApxSubmits?
  var triggers: SubmitTriggers = [], action: () -> Void = {}
  init(_ o: _ApxSubmits?) { outer = o }
  /// All of them run, the nearest first.
  func run(_ t: SubmitTriggers) { if !triggers.isDisjoint(with: t) { action() }; outer?.run(t) }
}
struct _ApxSubmitModifier: ViewModifier {
  typealias Body = Never
  let triggers: SubmitTriggers, action: () -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let outer = cx.environment.submits
    let n = (old as? _ApxSubmitNode).flatMap { $0.submits.outer === outer ? $0 : nil } ?? _ApxSubmitNode(cx)
    if n.from !== cx.environment.head { n.from = cx.environment.head; n.inner = cx.environment; n.inner.submits = n.submits }
    n.context = cx; n.submits.triggers = m.triggers; n.submits.action = m.action
    var down = cx; down.environment = n.inner
    n.only(c, down); return n
  }
}
final class _ApxSubmitNode: _ApxNode {
  let submits: _ApxSubmits
  var from: _ApxEnvironmentEntry?, inner: EnvironmentValues
  override init(_ cx: _ApxContext) {
    submits = _ApxSubmits(cx.environment.submits); from = cx.environment.head; inner = cx.environment; inner.submits = submits
    super.init(cx)
  }
}

// MARK: The field

struct _ApxTextField<L: View>: View {
  typealias Body = Never
  let source: _ApxTextSource, prompt: Text?, label: L, isSecure: Bool, isTall: Bool, editing: (Bool) -> Void, commit: () -> Void
  var selection: Binding<TextSelection?>?
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    // The nodes of a vertical and of a horizontal field are of two classes, and to go from one to the other is another field.
    let n: _ApxNode & _ApxFieldNode = v.isTall ? old as? _ApxTallFieldNode ?? _ApxTallFieldNode(cx) : old as? _ApxLineFieldNode ?? _ApxLineFieldNode(cx)
    n.context = cx; n.link = cx.environment.focusLink
    n.editor.source = v.source; n.editor.editing = v.editing; n.editor.commit = v.commit; n.editor.isSecure = v.isSecure; n.editor.selection = v.selection
    n.only(_ApxControlLabel(label: v.label, isHidden: true), cx.inside)
    n.editor.title = _apxTitle(n); n.editor.prompt = v.prompt
    n.setUp(); return n
  }
}
/// What both classes know of their field.
struct _ApxFieldState {
  var source = _ApxTextSource(.constant("")), editing: (Bool) -> Void = { _ in }, commit: () -> Void = {}, isSecure = false, title = "", prompt: Text?, selection: Binding<TextSelection?>?
  func placeholder(_ e: EnvironmentValues) -> NSAttributedString {
    var e = e
    e.foregroundStyles = [AnyShapeStyle(Color(uiColor: .placeholderText))]
    let all = NSMutableAttributedString()
    for r in (prompt ?? Text(verbatim: title)).shown(e) { all.append(r.attributed(e)) }
    return all
  }
}
/// The field that has the keyboard, or had it last.
nonisolated(unsafe) weak var _apxFieldInUse: _ApxFieldNode?
protocol _ApxFieldNode: _ApxFocusable { var editor: _ApxFieldState { get set }; var link: _ApxFocusLink? { get set }; func setUp(); func takeIn() }
extension _ApxFieldNode {
  /// Writes what was typed, where that waits for the end.
  func takeIn() {}
  /// The user moved the cursor: `text` and `r` are what the control has.
  func moved(_ text: String, _ r: NSRange) {
    guard let b = editor.selection, let r = Range(r, in: text) else { return }
    let new = TextSelection(range: r)
    if b.wrappedValue != new { b.wrappedValue = new }
  }
  func began() {
    _apxFieldInUse = self
    link?.changed(true, self); editor.editing(true)
    after(.presentation) { [weak self] in if let self, self.isAlive, self.responder.isFirstResponder { self.comeIntoSight() } }
  }
  /// UNDOCUMENTED: with the least move, and a little room below it.
  func comeIntoSight() {
    var n = above
    while let x = n {
      if let s = x as? _ApxScrollNode {
        let at = s.origin(of: self), z = frame?.size ?? .zero
        s.go(.rect(CGRect(x: at.x, y: at.y, width: z.width, height: z.height + 8)), nil, Transaction()); return
      }
      n = x.above
    }
  }
  func finished() { if _apxFieldInUse === self { _apxFieldInUse = nil }; link?.changed(false, self); editor.editing(false) }
  /// Return: the actions run while the field still has the focus, as they ask which one has it. If none of them moves it, or asks for this one again,
  /// the keyboard goes.
  func submit() {
    let asked = link?.requests
    takeIn()                                                   // the actions read the value
    editor.commit(); context.environment.submits?.run(.text)
    after(.presentation) { [weak self] in
      if let self, self.isAlive, self.responder.isFirstResponder, self.link?.requests == asked { self.responder.resignFirstResponder() }
    }
  }
}
/// The traits of both. UITextField and UITextView declare them each for itself.
private func traits(_ e: EnvironmentValues) -> (UIKeyboardType, UITextAutocapitalizationType, UITextAutocorrectionType, UIReturnKeyType, UITextContentType?) {
  (e.keyboardType, e.capitals, e.disableAutocorrection == true ? .no : .default, e.returnKey, e.textContentType.map { UITextContentType(rawValue: $0) })
}
private func alignment(_ e: EnvironmentValues) -> NSTextAlignment {
  let rtl = e.layoutDirection == .rightToLeft
  switch e.multilineTextAlignment { case .center: return .center; case .leading: return rtl ? .right : .left; case .trailing: return rtl ? .left : .right }
}

/// One line.
final class _ApxLineFieldNode: _ApxLeaf<_ApxTextInput>, _ApxFieldNode {
  var editor = _ApxFieldState(), link: _ApxFocusLink?
  var responder: UIResponder { ui }
  init(_ cx: _ApxContext) {
    super.init(_ApxTextInput(frame: .zero), cx)
    ui.node = self; ui.delegate = ui
    on(ui, .editingChanged, -10) { [weak self] in self?.typed() }
  }
  override var drawn: [_ApxNode] { [] }
  func setUp() {
    let e = context.environment, t = traits(e), l = _ApxTextLook(e)
    ui.keyboardType = t.0; ui.autocapitalizationType = t.1; ui.autocorrectionType = t.2; ui.returnKeyType = t.3; ui.textContentType = t.4 ?? UITextContentType(rawValue: "")
    if ui.isSecureTextEntry != editor.isSecure { ui.isSecureTextEntry = editor.isSecure }
    if ui.font != l.uiFont { ui.font = l.uiFont; sizeChanged() }
    ui.textColor = l.fill.uiColor; ui.tintColor = e.tintColorNow; ui.textAlignment = alignment(e)
    let border: UITextField.BorderStyle = e.hasFieldBorder ? .roundedRect : .none
    if ui.borderStyle != border { ui.borderStyle = border; sizeChanged() }
    ui.isEnabled = e.isEnabled
    ui.attributedPlaceholder = editor.placeholder(e)
    ui.accessibilityLabel = ui.placeholder == editor.title ? nil : editor.title
    sync()
    if ui.window != nil { arrived() }
  }
  /// The field is in a window: only now can it get the focus.
  func arrived() { link?.take(self) }
  func sync() {
    if !editor.source.isText && ui.isEditing { return }                        // half a number is no number yet
    let s = editor.source.get()
    if ui.text ?? "" != s && ui.markedTextRange == nil { ui.text = s }
    if let want = editor.selection?.wrappedValue?.range(in: s), ui.isFirstResponder, ui.range != want { ui.range = want }
  }
  private func typed() {
    if editor.source.waits { isTyped = true; return }
    editor.source.set(ui.text ?? "")
    after(.change) { [weak self] in if let self, self.isAlive { self.sync() } }
  }
  /// Typed, and not yet written.
  private var isTyped = false
  func takeIn() { if isTyped { isTyped = false; editor.source.set(ui.text ?? "") } }
  func ended() {
    takeIn()
    finished()
    after(.change) { [weak self] in if let self, self.isAlive { self.sync() } }
  }
  /// UNDOCUMENTED: gone while it is being typed in, it writes what it has.
  override func end() { if isAlive { takeIn() }; link?.drop(self); ui.node = nil; super.end() }
  /// UNDOCUMENTED: the ideal width is that of the text or the prompt.
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let s = ui.intrinsicContentSize
    let w = p.width.map { $0 == .infinity ? $0 : max($0, 0) } ?? max(s.width, 10)
    return CGSize(width: w, height: ui.borderStyle == .none ? ceil(ui.font?.lineHeight ?? 20) : 34)
  }
}
final class _ApxTextInput: UITextField, UITextFieldDelegate {
  weak var node: _ApxLineFieldNode?
  override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { node?.arrived() } }
  var range: NSRange {
    get {
      guard let r = selectedTextRange else { return NSRange(location: 0, length: 0) }
      return NSRange(location: offset(from: beginningOfDocument, to: r.start), length: offset(from: r.start, to: r.end))
    }
    set {
      if let a = position(from: beginningOfDocument, offset: newValue.location), let b = position(from: a, offset: newValue.length) { selectedTextRange = textRange(from: a, to: b) }
    }
  }
  func textFieldDidChangeSelection(_ f: UITextField) { if isEditing { node?.moved(text ?? "", range) } }
  func textFieldDidBeginEditing(_ f: UITextField) { node?.began() }
  func textFieldDidEndEditing(_ f: UITextField) { node?.ended() }
  func textFieldShouldReturn(_ f: UITextField) -> Bool { node?.submit(); return false }
}

/// Of many lines, as high as its text. UNDOCUMENTED: return makes a new line, whatever the label of the key is.
class _ApxTallFieldNode: _ApxLeaf<_ApxTextArea>, _ApxFieldNode {
  var editor = _ApxFieldState(), link: _ApxFocusLink?
  var responder: UIResponder { ui }
  init(_ cx: _ApxContext) {
    super.init(_ApxTextArea(frame: .zero), cx)
    ui.node = self; ui.delegate = ui
    ui.backgroundColor = .clear; ui.textContainerInset = .zero; ui.textContainer.lineFragmentPadding = 0; ui.isScrollEnabled = false
    ui.contentInsetAdjustmentBehavior = .never                  // the layout keeps it out of the bars, also while a page is on its way in
  }
  override var drawn: [_ApxNode] { [] }
  func setUp() {
    let e = context.environment, t = traits(e), l = _ApxTextLook(e)
    ui.keyboardType = t.0; ui.autocapitalizationType = t.1; ui.autocorrectionType = t.2; ui.returnKeyType = t.3; ui.textContentType = t.4 ?? UITextContentType(rawValue: "")
    if ui.font != l.uiFont { ui.font = l.uiFont; sizeChanged() }
    ui.textColor = l.fill.uiColor; ui.tintColor = e.tintColorNow; ui.textAlignment = alignment(e)
    ui.isEditable = e.isEnabled
    let border = !(self is _ApxEditorNode) && e.hasFieldBorder
    if border != hasBorder {
      hasBorder = border
      ui.textContainerInset = border ? UIEdgeInsets(top: 7, left: 7, bottom: 7, right: 7) : .zero
      ui.layer.cornerRadius = border ? 6 : 0; ui.layer.borderWidth = border ? 0.5 : 0
      sizeChanged()
    }
    if border { ui.backgroundColor = .systemBackground; ui.layer.borderColor = UIColor.separator.resolvedColor(with: e.traits).cgColor } else { ui.backgroundColor = .clear }
    ui.hint.attributedText = editor.placeholder(e)
    ui.accessibilityLabel = editor.title.isEmpty ? nil : editor.title
    sync()
    if ui.window != nil { arrived() }
  }
  private var hasBorder = false
  func arrived() { link?.take(self) }
  func sync() {
    let s = editor.source.get()
    if (editor.source.isText || !ui.isFirstResponder) && ui.text != s && ui.markedTextRange == nil { ui.text = s; sizeChanged() }
    ui.hint.isHidden = !ui.text.isEmpty
    if let want = editor.selection?.wrappedValue?.range(in: s), ui.isFirstResponder, ui.selectedRange != want { ui.selectedRange = want }
  }
  func typed() {
    ui.hint.isHidden = !ui.text.isEmpty
    editor.source.set(ui.text)
    sizeChanged()
    after(.change) { [weak self] in if let self, self.isAlive { self.sync() } }
  }
  override func end() { link?.drop(self); ui.node = nil; super.end() }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let w = min(p.width ?? 1e5, 1e5), line = ui.font?.lineHeight ?? 20, i = ui.textContainerInset, e = context.environment
    var s = ui.sizeThatFits(CGSize(width: w, height: 1e5))
    if ui.text.isEmpty { s = ui.hint.sizeThatFits(CGSize(width: max(0, w - i.left - i.right), height: 1e5)); s.width += i.left + i.right; s.height += i.top + i.bottom }
    func lines(_ n: Int) -> CGFloat { ceil(line * CGFloat(max(1, n))) + i.top + i.bottom }
    return CGSize(width: p.width ?? max(s.width, 10), height: min(max(ceil(s.height), lines(e.leastLines)), e.lineLimit.map(lines) ?? .infinity))
  }
  override func arrange(_ r: CGRect) {
    super.arrange(r)
    ui.isScrollEnabled = ui.sizeThatFits(CGSize(width: r.width, height: 1e5)).height > r.height + 1
  }
}
final class _ApxTextArea: UITextView, UITextViewDelegate {
  weak var node: _ApxTallFieldNode?
  let hint = UILabel()
  override init(frame: CGRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer); setUp() }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  private func setUp() { hint.numberOfLines = 0; hint.isUserInteractionEnabled = false; addSubview(hint) }
  override func layoutSubviews() {
    super.layoutSubviews()
    let i = textContainerInset, p = textContainer.lineFragmentPadding, w = max(0, bounds.width - i.left - i.right - 2 * p)
    hint.frame = CGRect(x: i.left + p, y: i.top, width: w, height: hint.sizeThatFits(CGSize(width: w, height: 1e5)).height)
  }
  override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { node?.arrived() } }
  func textViewDidBeginEditing(_ v: UITextView) { node?.began() }
  func textViewDidEndEditing(_ v: UITextView) { node?.finished() }
  func textViewDidChangeSelection(_ v: UITextView) { if isFirstResponder { node?.moved(text, selectedRange) } }
  func textViewDidChange(_ v: UITextView) { node?.typed() }
  // What an editor of an AttributedString does to its app's text, and not to the picture of it.
  private func styled(_ f: (_ApxRichEditorNode) -> Void) -> Bool { guard let n = node as? _ApxRichEditorNode, allowsEditingTextAttributes else { return false }; f(n); return true }
  var hidesStyles = false
  override func canPerformAction(_ a: Selector, withSender s: Any?) -> Bool {
    if hidesStyles, s is UIMenuController, [#selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:))].contains(a) { return false }
    return super.canPerformAction(a, withSender: s)
  }
  override func toggleBoldface(_ sender: Any?) { if !styled({ $0.toggle(.traitBold) }) { super.toggleBoldface(sender) } }
  override func toggleItalics(_ sender: Any?) { if !styled({ $0.toggle(.traitItalic) }) { super.toggleItalics(sender) } }
  override func toggleUnderline(_ sender: Any?) { if !styled({ $0.toggleUnderline() }) { super.toggleUnderline(sender) } }
  override func increaseSize(_ sender: Any?) { if !styled({ $0.grow(1) }) { super.increaseSize(sender) } }
  override func decreaseSize(_ sender: Any?) { if !styled({ $0.grow(-1) }) { super.decreaseSize(sender) } }
  /// The kit's panel to find text came or went, by whomever.
  @objc(_apxFindShown:) func findShown(_ isShown: Bool) { (node as? _ApxEditorNode)?.findShown(isShown) }
}

/// As large as it is let, and scrolls.
struct _ApxEditor: View {
  typealias Body = Never
  let source: _ApxTextSource, selection: Binding<TextSelection?>?, rich: _ApxRich?
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = v.rich.map { r in old as? _ApxRichEditorNode ?? _ApxRichEditorNode(r, cx) } ?? old as? _ApxEditorNode ?? _ApxEditorNode(cx)
    if let r = v.rich { (n as? _ApxRichEditorNode)?.now = r }
    n.context = cx; n.link = cx.environment.focusLink; n.editor.source = v.source; n.editor.selection = v.selection
    n.setUp(); return n
  }
}
/// UNDOCUMENTED: the room around the text, and that it is as wide and high as is proposed.
class _ApxEditorNode: _ApxTallFieldNode {
  override init(_ cx: _ApxContext) {
    super.init(cx)
    ui.backgroundColor = .systemBackground; ui.isScrollEnabled = true
    ui.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0); ui.textContainer.lineFragmentPadding = 5
  }
  override func setUp() { super.setUp(); setUpFind() }
  override func arrived() { super.arrived(); setUpFind() }
  override func measure(_ p: ProposedViewSize) -> CGSize { p.replacingUnspecifiedDimensions(by: CGSize(width: 100, height: 100)) }
  override func arrange(_ r: CGRect) { setFrame(ui, r) }
}
#endif
