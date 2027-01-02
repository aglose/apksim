// `commands` of a scene. A phone shows no menus, but what they are most used for, a button's keyboard shortcut, works: the buttons stand unseen
// behind the content of each window.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import Observation
import UIKit

/// The commands around a scene. An object, so that another value concerns those who show it and not every view.
final class _ApxCommandBox: Observable {
  private let registrar = ObservationRegistrar(), outer: _ApxCommandBox?
  private var own: AnyView?
  /// `commandsRemoved` and `commandsReplaced`: what a scene inside has does not count.
  var hidesInner = false
  init(_ o: _ApxCommandBox?) { outer = o }
  func set(_ v: AnyView?) { registrar.withMutation(of: self, keyPath: \.all) { own = v } }
  var all: [AnyView] {
    var r: [AnyView] = [], b: _ApxCommandBox? = self
    while let x = b { x.registrar.access(x, keyPath: \.all); if x.hidesInner { r = [] }; if let v = x.own { r.append(v) }; b = x.outer }
    return r
  }
}
extension EnvironmentValues {
  private enum Menus {}
  var sceneCommands: _ApxCommandBox? { get { self[_ApxKey(Menus.self, nil)] } set { self[_ApxKey(Menus.self, nil)] = newValue } }
}
private struct _ApxCommandScene<S: Scene>: Scene {
  typealias Body = Never
  let scene: S, commands: AnyView?, hidesInner: Bool
  static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxCommandPart ?? _ApxCommandPart(cx), outer = cx.environment.sceneCommands
    if n.box == nil || n.outer !== outer { n.box = _ApxCommandBox(outer); n.outer = outer }
    if n.from !== cx.environment.head || n.inner == nil { n.from = cx.environment.head; var e = cx.environment; e.sceneCommands = n.box; n.inner = e }
    n.context = cx; n.box!.hidesInner = s.hidesInner; n.box!.set(s.commands)
    var down = cx; down.environment = n.inner!
    n.children = [S._apxPart(s.scene, n.children.first, down)]; return n
  }
}
private final class _ApxCommandPart: _ApxPartNode { var box: _ApxCommandBox?, outer: _ApxCommandBox?, from: _ApxEnvironmentEntry?, inner: EnvironmentValues? }
/// Around the content of a window.
struct _ApxCommandButtons: ViewModifier {
  @Environment(\.sceneCommands) private var box
  func body(content: Content) -> some View {
    if let box {
      content.background { VStack { ForEach(box.all.indices, id: \.self) { box.all[$0] } }.frame(width: 0, height: 0).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
    } else { content }
  }
}

// MARK: What commands are made of

/// Ours, which know their buttons. An app's own type is asked for its body.
private protocol _ApxCommandContent { var buttons: AnyView? { get } }
private func buttons<C: Commands>(_ c: C) -> AnyView? { if let c = c as? any _ApxCommandContent { return c.buttons }; return C.Body.self == Never.self ? nil : AnyView(_ApxCommandBody(commands: .init(value: c))) }
private struct _ApxCommandBody<C: Commands>: View {
  /// With its state and environment as a view has them.
  struct Holder: DynamicProperty { var value: C; mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) { _apxAttachProperties(of: &value, o, slot) } }
  var commands: Holder
  var body: some View { buttons(commands.value.body) }
}
extension CommandGroup: _ApxCommandContent { fileprivate var buttons: AnyView? { AnyView(content) } }
extension CommandMenu: _ApxCommandContent { fileprivate var buttons: AnyView? { AnyView(content) } }
extension Group: _ApxCommandContent where Content: Commands { fileprivate var buttons: AnyView? { SwiftUI.buttons(content) } }
extension Optional: _ApxCommandContent where Wrapped: Commands { fileprivate var buttons: AnyView? { flatMap { SwiftUI.buttons($0) } } }
extension TupleCommandContent: _ApxCommandContent {
  fileprivate var buttons: AnyView? { let all = Mirror(reflecting: value).children.compactMap { ($0.value as? any Commands).flatMap { SwiftUI.buttons($0) } }; return AnyView(ForEach(all.indices, id: \.self) { all[$0] }) }
}
/// One of two, or of a newer system.
public struct _ApxSomeCommands: Commands, _ApxCommandContent {
  public typealias Body = Never
  let made: AnyView?
  fileprivate var buttons: AnyView? { made }
  public init<C: Commands>(_ c: C) { made = SwiftUI.buttons(c) }
}
extension CommandsBuilder {
  @inlinable public static func buildBlock() -> EmptyCommands { EmptyCommands() }
  @_disfavoredOverload @inlinable public static func buildBlock<each C: Commands>(_ content: repeat each C) -> TupleCommandContent<(repeat each C)> { TupleCommandContent((repeat each content)) }
  @inlinable public static func buildIf<C: Commands>(_ content: C?) -> C? { content }
  public static func buildEither<C: Commands>(first: C) -> _ApxSomeCommands { _ApxSomeCommands(first) }
  public static func buildEither<C: Commands>(second: C) -> _ApxSomeCommands { _ApxSomeCommands(second) }
  public static func buildLimitedAvailability<C: Commands>(_ content: C) -> _ApxSomeCommands { _ApxSomeCommands(content) }
}
extension Group where Content: Commands { public init(@CommandsBuilder content: () -> Content) { self.content = content() } }
extension CommandGroup {
  nonisolated public init(before group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { content = addition() }
  nonisolated public init(after group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { content = addition() }
  nonisolated public init(replacing group: CommandGroupPlacement, @ViewBuilder addition: () -> Content) { content = addition() }
}
extension CommandMenu {
  nonisolated public init(_ nameKey: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.content = content() }
  nonisolated public init(_ name: Text, @ViewBuilder content: () -> Content) { self.content = content() }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ name: S, @ViewBuilder content: () -> Content) { self.content = content() }
}
extension Scene {
  nonisolated public func commands<C: Commands>(@CommandsBuilder content: () -> C) -> some Scene { _ApxCommandScene(scene: self, commands: buttons(content()), hidesInner: false) }
  nonisolated public func commandsRemoved() -> some Scene { _ApxCommandScene(scene: self, commands: nil, hidesInner: true) }
  nonisolated public func commandsReplaced<C: Commands>(@CommandsBuilder content: () -> C) -> some Scene { _ApxCommandScene(scene: self, commands: buttons(content()), hidesInner: true) }
}
#endif
