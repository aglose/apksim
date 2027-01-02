// What a view does when the user copies, cuts and pastes, for commands by their selector, and for keys: while the focus is on it or in it.
// It stands in the kit's chain of responders, which finds it as it finds a UIView that answers.
#if canImport(UIKit)
import CoreGraphics
import CoreTransferable
import Foundation
import ObjectiveC
import UIKit
import UniformTypeIdentifiers

public enum MoveCommandDirection: Hashable, Sendable { case up, down, left, right }

final class _ApxCommandView: _ApxBox {
  var answers: [Selector: () -> Void] = [:], keys: ((KeyPress) -> KeyPress.Result)?, phases = KeyPress.Phases()
  /// The keys are left to a field in this view while something is typed there: the arrows and Backspace are about its text.
  var leavesTyping = false
  /// Methods that this class has by now. A view without an answer says that it has none.
  nonisolated(unsafe) private static var taught: Set<Selector> = []
  func answer(_ all: [Selector: () -> Void]) {
    answers = all
    for s in all.keys where Self.taught.insert(s).inserted {
      let run: @convention(block) (_ApxCommandView, Any?) -> Void = { v, _ in v.answers[s]?() }
      class_replaceMethod(_ApxCommandView.self, s, imp_implementationWithBlock(unsafeBitCast(run, to: AnyObject.self)), "v@:@")
    }
  }
  override func responds(to s: Selector!) -> Bool { if let s, Self.taught.contains(s) { return answers[s] != nil }; return super.responds(to: s) }
  override func canPerformAction(_ s: Selector, withSender sender: Any?) -> Bool { Self.taught.contains(s) ? answers[s] != nil : super.canPerformAction(s, withSender: sender) }

  private func heard(_ all: Set<UIPress>, _ e: UIPressesEvent?, _ phase: KeyPress.Phases) -> Bool {
    if leavesTyping, let r = _apxFirstResponder(in: window), r is UIKeyInput, (r as? UITextView)?.isEditable ?? true { return false }
    guard let keys, phases.contains(phase), let k = all.lazy.compactMap(\.key).first, let key = KeyEquivalent(k) else { return false }
    var m = EventModifiers()
    for (f, n) in [(UIKeyModifierFlags.shift, EventModifiers.shift), (.control, .control), (.alternate, .option), (.command, .command), (.alphaShift, .capsLock), (.numericPad, .numericPad)] where k.modifierFlags.contains(f) { m.insert(n) }
    let r = keys(KeyPress(phase: phase, key: key, characters: k.characters.hasPrefix("UIKeyInput") ? String(key.character) : k.characters, modifiers: m))
    if r == .handled { _ = e?.perform(NSSelectorFromString("_apxTake")) }            // a field that has the focus does not type it
    return r == .handled
  }
  override func pressesBegan(_ p: Set<UIPress>, with e: UIPressesEvent?) { if !heard(p, e, .down) { super.pressesBegan(p, with: e) } }
  override func pressesChanged(_ p: Set<UIPress>, with e: UIPressesEvent?) { if !heard(p, e, .repeat) { super.pressesChanged(p, with: e) } }
  override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) { if !heard(p, e, .up) { super.pressesEnded(p, with: e) } }
}
extension KeyEquivalent {
  /// A letter as the key that it is, whatever else is pressed: `characters` has the other one.
  fileprivate init?(_ k: UIKey) {
    let named: [String: KeyEquivalent] = [
      UIKeyCommand.inputUpArrow: .upArrow, UIKeyCommand.inputDownArrow: .downArrow, UIKeyCommand.inputLeftArrow: .leftArrow, UIKeyCommand.inputRightArrow: .rightArrow, UIKeyCommand.inputEscape: .escape,
      UIKeyCommand.inputHome: .home, UIKeyCommand.inputEnd: .end, UIKeyCommand.inputPageUp: .pageUp, UIKeyCommand.inputPageDown: .pageDown, "\n": .return,
    ]
    let s = k.charactersIgnoringModifiers
    if let n = named[s] { self = n } else if s.count == 1 { self.init(s.first!) } else { return nil }
  }
}
final class _ApxCommandWrapper: _ApxWrapper {
  let ui = _ApxCommandView()
  override var view: _ApxView? { ui }
}
private struct _ApxCommandModifier: ViewModifier {
  typealias Body = Never
  var answers: [Selector: () -> Void] = [:], keys: ((KeyPress) -> KeyPress.Result)?, phases = KeyPress.Phases(), leavesTyping = false
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxCommandWrapper>.make(m, c, old, cx, new: { _ApxCommandWrapper($0, $1) }, tune: { w, m in
      let isOn = cx.environment.isEnabled
      w.ui.answer(isOn ? m.answers : [:]); w.ui.keys = isOn ? m.keys : nil; w.ui.phases = m.phases; w.ui.leavesTyping = m.leavesTyping
    })
  }
}
private let copying = #selector(UIResponderStandardEditActions.copy(_:)), cutting = #selector(UIResponderStandardEditActions.cut(_:)), pasting = #selector(UIResponderStandardEditActions.paste(_:))

// MARK: The pasteboard

/// The values as their types say that they are written, all of each. The bytes may come later: the pasteboard has them all at once.
private func _apxPut<T: Transferable>(_ values: [T]) {
  if values.isEmpty { return }                                 // documented: then there is nothing to copy
  let parts = _apxTransferParts(of: T.self)
  Task { @MainActor in
    var items: [[String: Any]] = []
    for v in values {
      var item: [String: Any] = [:]
      for p in parts where p.isOffered(v) { if let export = p.export, item[p.type.identifier] == nil, let d = try? await export(v) { item[p.type.identifier] = d } }
      if !item.isEmpty { items.append(item) }
    }
    if !items.isEmpty { UIPasteboard.general.items = items }
  }
}
private func _apxPut(_ providers: [NSItemProvider]) {
  var items = [[String: Any]](repeating: [:], count: providers.count), left = providers.reduce(0) { $0 + $1.registeredTypeIdentifiers.count }
  for (i, p) in providers.enumerated() {
    for t in p.registeredTypeIdentifiers {
      p.loadDataRepresentation(forTypeIdentifier: t) { d, _ in _apxOnMain {
        items[i][t] = d; left -= 1
        let all = items.filter { !$0.isEmpty }
        if left == 0 && !all.isEmpty { UIPasteboard.general.items = all }
      } }
    }
  }
}
/// These are documented for a Mac from version 13 on, and for a phone from 27 on. A keyboard sends the same commands to whoever has the focus here.
extension View {
  nonisolated public func copyable<T: Transferable>(_ payload: @autoclosure @escaping () -> [T]) -> some View { modifier(_ApxCommandModifier(answers: [copying: { _apxPut(payload()) }])) }
  nonisolated public func cuttable<T: Transferable>(for payloadType: T.Type = T.self, action: @escaping () -> [T]) -> some View { modifier(_ApxCommandModifier(answers: [cutting: { _apxPut(action()) }])) }
  /// Documented: `validator` may take some of them out, and with none left nothing is pasted.
  nonisolated public func pasteDestination<T: Transferable>(for payloadType: T.Type = T.self, action: @escaping ([T]) -> Void, validator: @escaping ([T]) -> [T] = { $0 }) -> some View {
    modifier(_ApxCommandModifier(answers: [pasting: { PasteButton(payloadType: T.self) { let v = validator($0); if !v.isEmpty { action(v) } }.paste() }]))
  }
  nonisolated public func onCopyCommand(perform payloadAction: (() -> [NSItemProvider])?) -> some View { modifier(_ApxCommandModifier(answers: payloadAction.map { f in [copying: { _apxPut(f()) }] } ?? [:])) }
  nonisolated public func onCutCommand(perform payloadAction: (() -> [NSItemProvider])?) -> some View { modifier(_ApxCommandModifier(answers: payloadAction.map { f in [cutting: { _apxPut(f()) }] } ?? [:])) }
  nonisolated public func onPasteCommand(of supportedContentTypes: [UTType], perform payloadAction: @escaping ([NSItemProvider]) -> Void) -> some View {
    modifier(_ApxCommandModifier(answers: [pasting: { PasteButton(supportedContentTypes: supportedContentTypes, payloadAction: payloadAction).paste() }]))
  }
  nonisolated public func onPasteCommand<P>(of supportedContentTypes: [UTType], validator: @escaping ([NSItemProvider]) -> P?, perform payloadAction: @escaping (P) -> Void) -> some View {
    onPasteCommand(of: supportedContentTypes) { if let p = validator($0) { payloadAction(p) } }
  }

  // MARK: Commands and keys

  nonisolated public func onCommand(_ selector: Selector, perform action: (() -> Void)?) -> some View { modifier(_ApxCommandModifier(answers: action.map { [selector: $0] } ?? [:])) }
  /// The arrow keys.
  nonisolated public func onMoveCommand(perform action: ((MoveCommandDirection) -> Void)?) -> some View {
    _apxKeys([.upArrow, .downArrow, .leftArrow, .rightArrow], [.down, .repeat], leavesTyping: true, action.map { f in { k in f(k.key == .upArrow ? .up : k.key == .downArrow ? .down : k.key == .leftArrow ? .left : .right); return .handled } })
  }
  /// UNDOCUMENTED: Escape in a field inside is for the view as well, as a dialog is left by it whatever has the focus.
  nonisolated public func onExitCommand(perform action: (() -> Void)?) -> some View { _apxKeys([.escape], .down, action.map { f in { _ in f(); return .handled } }) }
  /// By the key, and by whoever sends `delete:`.
  nonisolated public func onDeleteCommand(perform action: (() -> Void)?) -> some View {
    modifier(_ApxCommandModifier(answers: action.map { [#selector(UIResponderStandardEditActions.delete(_:)): $0] } ?? [:]))._apxKeys([.delete], .down, leavesTyping: true, action.map { f in { _ in f(); return .handled } })
  }
  nonisolated fileprivate func _apxKeys(_ which: Set<KeyEquivalent>?, _ phases: KeyPress.Phases, leavesTyping: Bool = false, _ f: ((KeyPress) -> KeyPress.Result)?) -> some View {
    modifier(_ApxCommandModifier(keys: f.map { f in { k in which?.contains(k.key) ?? true ? f(k) : .ignored } }, phases: phases, leavesTyping: leavesTyping))
  }
  /// The runner's keys come and go at once: none is held, so `repeat` never comes.
  nonisolated public func onKeyPress(_ key: KeyEquivalent, action: @escaping () -> KeyPress.Result) -> some View { _apxKeys([key], [.down, .repeat]) { _ in action() } }
  nonisolated public func onKeyPress(_ key: KeyEquivalent, phases: KeyPress.Phases, action: @escaping (KeyPress) -> KeyPress.Result) -> some View { _apxKeys([key], phases, action) }
  nonisolated public func onKeyPress(keys: Set<KeyEquivalent>, phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View { _apxKeys(keys, phases, action) }
  nonisolated public func onKeyPress(characters: CharacterSet, phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View {
    _apxKeys(nil, phases) { k in k.characters.unicodeScalars.contains(where: characters.contains) ? action(k) : .ignored }
  }
  nonisolated public func onKeyPress(phases: KeyPress.Phases = [.down, .repeat], action: @escaping (KeyPress) -> KeyPress.Result) -> some View { _apxKeys(nil, phases, action) }
}
#endif
