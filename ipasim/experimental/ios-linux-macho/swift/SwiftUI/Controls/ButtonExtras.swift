// What of a button needs UIKit: keyboard shortcuts, an action that repeats, the glass styles of iOS 26, and the buttons with an action of
// their own: RenameButton and PasteButton.
#if canImport(UIKit)
import CoreGraphics
import CoreTransferable
import Foundation
import UIKit
import UniformTypeIdentifiers

// MARK: Keyboard shortcuts

public struct KeyEquivalent: Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
  public var character: Character
  public init(_ character: Character) { self.character = character }
  public init(extendedGraphemeClusterLiteral l: Character) { character = l }
  public static let upArrow = KeyEquivalent("\u{F700}"), downArrow = KeyEquivalent("\u{F701}"), leftArrow = KeyEquivalent("\u{F702}"), rightArrow = KeyEquivalent("\u{F703}")
  public static let escape = KeyEquivalent("\u{1B}"), delete = KeyEquivalent("\u{8}"), deleteForward = KeyEquivalent("\u{F728}"), tab = KeyEquivalent("\t"), space = KeyEquivalent(" "), `return` = KeyEquivalent("\r")
  public static let home = KeyEquivalent("\u{F729}"), end = KeyEquivalent("\u{F72B}"), pageUp = KeyEquivalent("\u{F72C}"), pageDown = KeyEquivalent("\u{F72D}"), clear = KeyEquivalent("\u{F739}")
  var input: String {
    switch self {
    case .upArrow: return UIKeyCommand.inputUpArrow
    case .downArrow: return UIKeyCommand.inputDownArrow
    case .leftArrow: return UIKeyCommand.inputLeftArrow
    case .rightArrow: return UIKeyCommand.inputRightArrow
    case .escape: return UIKeyCommand.inputEscape
    default: return String(character)
    }
  }
}
public struct KeyboardShortcut: Hashable, Sendable {
  /// The keys of a keyboard here are where the app says.
  public struct Localization: Sendable {
    let n: Int
    public static let automatic = Localization(n: 0), withoutMirroring = Localization(n: 1), custom = Localization(n: 2)
  }
  public var key: KeyEquivalent, modifiers: EventModifiers, localization = Localization.automatic
  public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) { self.key = key; self.modifiers = modifiers }
  public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command, localization: Localization) { self.key = key; self.modifiers = modifiers; self.localization = localization }
  public static let defaultAction = KeyboardShortcut(.return, modifiers: []), cancelAction = KeyboardShortcut(.escape, modifiers: [])
  public static func == (a: KeyboardShortcut, b: KeyboardShortcut) -> Bool { a.key == b.key && a.modifiers == b.modifiers }
  public func hash(into h: inout Hasher) { h.combine(key); h.combine(modifiers.rawValue) }
}
/// Of several controls inside, the first one has the shortcut.
final class _ApxShortcut { let shortcut: KeyboardShortcut; weak var taken: _ApxNode?; init(_ s: KeyboardShortcut) { shortcut = s } }
extension EnvironmentValues {
  private enum Shortcut {}
  var shortcut: _ApxShortcut? { get { self[_ApxKey(Shortcut.self, nil)] } set { self[_ApxKey(Shortcut.self, nil)] = newValue } }
  public internal(set) var keyboardShortcut: KeyboardShortcut? { get { shortcut?.shortcut } set { shortcut = newValue.map { _ApxShortcut($0) } } }
}
struct _ApxShortcutModifier: ViewModifier {
  typealias Body = Never
  let shortcut: KeyboardShortcut?
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEnvironmentNode.make(m, c, old, cx) { $0.keyboardShortcut = m.shortcut } }
}
extension View {
  nonisolated public func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> some View { modifier(_ApxShortcutModifier(shortcut: KeyboardShortcut(key, modifiers: modifiers))) }
  nonisolated public func keyboardShortcut(_ shortcut: KeyboardShortcut) -> some View { modifier(_ApxShortcutModifier(shortcut: shortcut)) }
  nonisolated public func keyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View { modifier(_ApxShortcutModifier(shortcut: shortcut)) }
}
/// The key command of a button, at the controller of its screen for as long as the button is there.
private final class Command: NSObject {
  let command: UIKeyCommand
  weak var controller: UIViewController?, node: _ApxPressable?
  nonisolated(unsafe) static var all: [String: () -> Command?] = [:], last = 0
  init(_ s: KeyboardShortcut, _ n: _ApxPressable) {
    var flags = UIKeyModifierFlags()
    for (m, f) in [(EventModifiers.command, UIKeyModifierFlags.command), (.shift, .shift), (.option, .alternate), (.control, .control)] where s.modifiers.contains(m) { flags.insert(f) }
    Command.last += 1
    let id = "\(Command.last)"
    command = UIKeyCommand(__title: "", image: nil, action: #selector(UIViewController._apxShortcut), input: s.key.input, modifierFlags: flags, propertyList: id)
    node = n
    super.init()
    Command.all[id] = { [weak self] in self }
  }
  deinit { controller?.removeKeyCommand(command); if let id = command.propertyList as? String { Command.all[id] = nil } }
}
extension UIViewController {
  @objc func _apxShortcut(_ c: UIKeyCommand) {
    guard let id = c.propertyList as? String, let n = Command.all[id]?()?.node, n.isAlive, n.context.environment.isEnabled else { return }
    n.press()
  }
}
extension _ApxPressable {
  func takeShortcut(_ e: EnvironmentValues) {
    guard let s = e.shortcut, s.taken == nil || s.taken === self else { slots[-20] = nil; return }
    if s.taken === self && slots[-20] != nil { return }
    s.taken = self
    let c = Command(s.shortcut, self)
    slots[-20] = c
    context.host.after(.appear) { [weak self, weak c] in
      guard let self, let c, self.isAlive, let v = self.context.host.controller as? UIViewController else { return }
      c.controller = v; v.addKeyCommand(c.command)
    }
  }
  /// UNDOCUMENTED: how soon and how often an action repeats while the button is held.
  func repeatPress(_ on: Bool) {
    if !on { (slots[-21] as? Timer)?.invalidate(); slots[-21] = nil; return }
    if slots[-21] != nil { return }
    let t = Timer(fire: Date(timeIntervalSinceNow: 0.5), interval: 0.1, repeats: true) { [weak self] t in
      if let self, self.isAlive, self.isPressed { self.press() } else { t.invalidate() }
    }
    slots[-21] = t
    RunLoop.main.add(t, forMode: .common)
  }
}

// MARK: Glass

/// As `glassEffect` draws it: a clear plate with an edge. UNDOCUMENTED: that a prominent one is filled with the tint.
public struct GlassButtonStyle: PrimitiveButtonStyle {
  let glass: Glass
  nonisolated public init() { glass = .regular }
  nonisolated public init(_ glass: Glass) { self.glass = glass }
  public func makeBody(configuration: Configuration) -> some View { _ApxLookButton(configuration: configuration, look: _ApxButtonLook(hasPlate: true, glass: glass)).modifier(_ApxGlassShape()) }
}
public struct GlassProminentButtonStyle: PrimitiveButtonStyle {
  nonisolated public init() {}
  public func makeBody(configuration: Configuration) -> some View { _ApxLookButton(configuration: configuration, look: _ApxButtonLook(hasPlate: true, isProminent: true, glass: .regular)).modifier(_ApxGlassShape()) }
}
/// A capsule, unless the app wants another shape.
private struct _ApxGlassShape: ViewModifier {
  @Environment(\._buttonBorderShape) private var shape
  func body(content: Content) -> some View { content.buttonBorderShape(shape.kind == .automatic ? .capsule : shape) }
}
struct _ApxButtonPlate: ViewModifier {
  let flat: _ApxPlate, glass: Glass?
  private var shape: AnyShape { switch flat.corner { case .radius(let r): AnyShape(RoundedRectangle(cornerRadius: r)); case .capsule: AnyShape(Capsule()); case .circle: AnyShape(Circle()) } }
  func body(content: Content) -> some View {
    if let glass {
      // The clear plate has the size that the corners ask for.
      content.modifier(_ApxPlate(style: AnyShapeStyle(Color.clear), opacity: 1, corner: flat.corner)).background {
        ZStack { _ApxGlassBack(glass: glass, shape: shape); if flat.opacity == 1 { shape.fill(flat.style); shape.stroke(Color.white.opacity(0.4), lineWidth: 0.5) } }
      }
    } else { content.modifier(flat) }
  }
}
extension PrimitiveButtonStyle where Self == GlassButtonStyle {
  nonisolated public static func glass(_ glass: Glass) -> Self { GlassButtonStyle(glass) }
  @inlinable nonisolated public static var glass: GlassButtonStyle { GlassButtonStyle() }
}
extension PrimitiveButtonStyle where Self == GlassProminentButtonStyle { @inlinable nonisolated public static var glassProminent: GlassProminentButtonStyle { GlassProminentButtonStyle() } }

// MARK: RenameButton

public struct RenameAction {
  let run: () -> Void
  public func callAsFunction() { run() }
}
extension EnvironmentValues {
  private enum Rename {}
  public internal(set) var rename: RenameAction? { get { self[_ApxKey(Rename.self, nil)] } set { self[_ApxKey(Rename.self, nil)] = newValue } }
}
struct _ApxRenameModifier: ViewModifier {
  let run: () -> Void
  func body(content: Content) -> some View { content.environment(\.rename, RenameAction(run: run)) }
}
extension View {
  nonisolated public func renameAction(_ isFocused: FocusState<Bool>.Binding) -> some View { modifier(_ApxRenameModifier { isFocused.wrappedValue = true }) }
  nonisolated public func renameAction(_ action: @escaping () -> Void) -> some View { modifier(_ApxRenameModifier(run: action)) }
}
public struct RenameButton<Label: View>: View {
  let label: Label
  @Environment(\.rename) private var rename
  public var body: some View { Button { rename?() } label: { label }.disabled(rename == nil) }
}
extension RenameButton where Label == SwiftUI.Label<Text, Image> { nonisolated public init() { label = SwiftUI.Label("Rename", systemImage: "pencil") } }

// MARK: PasteButton

/// Shows "Paste" and gives what the pasteboard has of the type at the moment of the tap. UNDOCUMENTED: with nothing of it there, nothing happens.
public struct PasteButton: View {
  let paste: () -> Void
  nonisolated public init<T: Transferable>(payloadType: T.Type, onPaste: @escaping ([T]) -> Void) {
    paste = {
      let parts = _apxTransferParts(of: T.self).filter { $0.import != nil }
      let found: [(Data, _ApxTransferPart<T>)] = UIPasteboard.general.items.compactMap { item in
        for p in parts { for (k, v) in item where UTType(k)?.conforms(to: p.type) ?? false { if let d = PasteButton.data(v) { return (d, p) } } }
        return nil
      }
      if found.isEmpty { return }
      Task { @MainActor in
        var all: [T] = []
        for (d, p) in found { if let v = try? await p.import!(d) { all.append(v) } }
        if !all.isEmpty { onPaste(all) }
      }
    }
  }
  nonisolated public init(supportedContentTypes: [UTType], payloadAction: @escaping ([NSItemProvider]) -> Void) {
    paste = {
      let all: [NSItemProvider] = UIPasteboard.general.items.compactMap { item in
        for (k, v) in item where supportedContentTypes.contains(where: { UTType(k)?.conforms(to: $0) ?? false }) { return NSItemProvider(item: v as? NSSecureCoding, typeIdentifier: k) }
        return nil
      }
      if !all.isEmpty { payloadAction(all) }
    }
  }
  private static func data(_ v: Any) -> Data? {
    switch v {
    case let d as Data: return d
    case let s as String: return Data(s.utf8)
    case let u as URL: return Data(u.absoluteString.utf8)
    case let i as UIImage: return i.pngData()
    default: return nil
    }
  }
  public var body: some View { Button(action: paste) { SwiftUI.Label("Paste", systemImage: "doc.on.doc") }.buttonStyle(BorderedProminentButtonStyle()) }
}
#endif
