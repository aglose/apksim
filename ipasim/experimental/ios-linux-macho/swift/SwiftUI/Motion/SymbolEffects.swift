// symbolEffect: how the symbols in a view move. The modifiers stand in the environment, and the image of a symbol reads them.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import QuartzCore
import Symbols
import UIKit

/// One modifier. `turns` counts the changes of a discrete one's value.
struct _ApxSymbolEffect: Equatable {
  let id: ObjectIdentifier, configuration: SymbolEffectConfiguration, options: SymbolEffectOptions
  var isActive = false, turns = 0
}
extension EnvironmentValues {
  private enum Effects {}
  var symbolEffects: [_ApxSymbolEffect] { get { self[_ApxKey(Effects.self, [])] } set { self[_ApxKey(Effects.self, [])] = newValue } }
}
private final class _ApxSymbolEffectNode<Value>: _ApxNode {
  var value: Value?, effect: _ApxSymbolEffect?
  private var from: _ApxEnvironmentEntry?, inner: EnvironmentValues?
  func show<C: View>(_ c: C, _ e: _ApxSymbolEffect, _ cx: _ApxContext) {
    if inner == nil || from !== cx.environment.head || effect != e { inner = cx.environment; inner!.symbolEffects.append(e); from = cx.environment.head; effect = e }
    context = cx
    var down = cx
    down.environment = inner!
    only(c, down)
  }
}
/// The names of the fields are guesses.
public struct _DiscreteSymbolEffectModifier<Value: Equatable>: ViewModifier {
  public typealias Body = Never
  var configuration: SymbolEffectConfiguration, options: SymbolEffectOptions, value: Value
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSymbolEffectNode<Value> ?? _ApxSymbolEffectNode(cx)
    let turns = (n.effect?.turns ?? 0) + (n.value == nil || n.value == m.value ? 0 : 1)
    n.value = m.value
    n.show(c, _ApxSymbolEffect(id: ObjectIdentifier(n), configuration: m.configuration, options: m.options, turns: turns), cx); return n
  }
}
public struct _IndefiniteSymbolEffectModifier: ViewModifier {
  public typealias Body = Never
  var configuration: SymbolEffectConfiguration, options: SymbolEffectOptions, isActive: Bool
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSymbolEffectNode<Never> ?? _ApxSymbolEffectNode(cx)
    n.show(c, _ApxSymbolEffect(id: ObjectIdentifier(n), configuration: m.configuration, options: m.options, isActive: m.isActive), cx); return n
  }
}
extension View {
  nonisolated public func symbolEffect<T: IndefiniteSymbolEffect & SymbolEffect>(_ effect: T, options: SymbolEffectOptions = .default, isActive: Bool = true) -> some View {
    modifier(_IndefiniteSymbolEffectModifier(configuration: effect.configuration, options: options, isActive: isActive))
  }
  nonisolated public func symbolEffect<T: DiscreteSymbolEffect & SymbolEffect, U: Equatable>(_ effect: T, options: SymbolEffectOptions = .default, value: U) -> some View {
    modifier(_DiscreteSymbolEffectModifier(configuration: effect.configuration, options: options, value: value))
  }
  nonisolated public func symbolEffectsRemoved(_ isEnabled: Bool = true) -> some View { transformEnvironment(\.symbolEffects) { if isEnabled { $0 = [] } } }
}

/// What the effects around a symbol do to its image. UNDOCUMENTED, and as it looks on a phone: how far and how fast (UIView._apxPlay in UIKit's overlay).
struct _ApxSymbolMotion {
  private var seen: [ObjectIdentifier: _ApxSymbolEffect] = [:]
  private(set) var larger: CGFloat = 1
  /// true: the image has another size than before.
  mutating func show(_ list: [_ApxSymbolEffect], on ui: UIView) -> Bool {
    if list.isEmpty && seen.isEmpty { return false }
    var scale: CGFloat = 1, isGone = false
    let was = seen, before = larger, wasGone = ui.layer.opacity == 0
    seen = [:]
    for (i, e) in list.enumerated() {
      let c = e.configuration, old = was[e.id], key = "symbolEffect\(i)"
      seen[e.id] = e
      if e.isActive {
        switch c._apxName {
        case "scale": scale *= c._apxDetails.contains("down") ? 0.8 : c._apxDetails.contains("up") ? 1.25 : 1; continue
        // UNDOCUMENTED: a symbol with `.drawOn` waits unseen while the effect is active, and is drawn when it no longer is.
        case "disappear", "drawOff", "drawOn": isGone = true; continue
        case "appear": if old?.isActive == false { fade(ui, from: 0) }; continue
        default: break
        }
      }
      if e.turns > (old?.turns ?? e.turns) { ui._apxPlay(c, e.options, key, isEndless: false) }
      else if e.isActive && old?.isActive != true { ui._apxPlay(c, e.options, key, isEndless: true) }
      else if !e.isActive && old?.isActive == true { ui._apxStop(key) }
    }
    if was.values.contains(where: { seen[$0.id] == nil && $0.isActive }) { ui._apxStop("symbolEffect") }
    if isGone != wasGone { ui.layer.opacity = isGone ? 0 : 1; if !was.isEmpty { fade(ui, from: isGone ? 1 : 0) } }
    larger = scale
    return scale != before
  }
  private func fade(_ ui: UIView, from: Float) {
    let a = CABasicAnimation(keyPath: "opacity")
    a.fromValue = from; a.toValue = 1 - from; a.duration = 0.3
    ui.layer.add(a, forKey: "symbolEffectFade")
  }
}
#endif
