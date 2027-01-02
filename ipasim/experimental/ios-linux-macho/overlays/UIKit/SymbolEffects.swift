// How symbols move: UIImageView.addSymbolEffect, and what SwiftUI's symbolEffect plays.
import Foundation
import QuartzCore
import Symbols
import UIKit

extension UIView {
  /// Plays an effect that moves the symbol which this view shows; `key` is what `_apxStop` ends it by. Gives the seconds that it takes, or nil when
  /// it has no end. UNDOCUMENTED, and as it looks on a phone: how far and how fast. All layers move as one, but for those that light up in turn.
  @discardableResult public func _apxPlay(_ c: SymbolEffectConfiguration, _ o: SymbolEffectOptions, _ key: String, isEndless: Bool) -> TimeInterval? {
    let d = c._apxDetails
    func has(_ s: String) -> Bool { d.contains(s) }
    var path = "transform.scale", values: [Double] = [], time = 0.6
    switch c._apxName {
    case "bounce": values = has("down") ? [1, 0.8, 1.05, 1] : [1, 1.2, 0.95, 1]
    case "pulse": path = "opacity"; values = [1, 0.35, 1]; time = 1.2
    case "breathe": values = [1, 1.12, 1]; time = 2
    case "rotate": path = "transform.rotation.z"; values = [0, has("counterClockwise") ? -2 * .pi : 2 * .pi]; time = 1.5
    case "wiggle":
      if has("up") || has("down") { path = "transform.translation.y"; values = has("up") ? [0, -3, 2, -1, 0] : [0, 3, -2, 1, 0] }
      else if has("left") || has("right") || has("forward") || has("backward") { path = "transform.translation.x"; values = has("left") || has("backward") ? [0, -3, 2, -1, 0] : [0, 3, -2, 1, 0] }
      else { path = "transform.rotation.z"; values = has("counterClockwise") ? [0, -0.2, 0.15, -0.08, 0] : [0, 0.2, -0.15, 0.08, 0] }
    case "variableColor":
      if let time = light(c, o, key, isEndless: isEndless) { return time.isInfinite ? nil : time }
      path = "opacity"; values = [1, 0.5, 1]; time = 1.2      // a symbol without such layers is one layer
    default: return 0
    }
    let a = CAKeyframeAnimation(keyPath: path)
    a.values = values; a.duration = time / max(0.01, o._apxSpeed)
    let r = o._apxRepeat, count = r.forEver ?? isEndless ? Float.infinity : Float(max(1, r.count ?? 1))
    let whole: TimeInterval? = count == .infinity ? nil : (a.duration + r.delay) * Double(count) - r.delay
    a.repeatCount = count
    if r.delay > 0 && count != 1 {
      // The pause is a part of what repeats.
      let g = CAAnimationGroup()
      g.animations = [a]; g.duration = a.duration + r.delay; g.repeatCount = count; a.repeatCount = 1
      layer.add(g, forKey: key)
    } else { layer.add(a, forKey: key) }
    return whole
  }
  /// Ends what was begun with a key that begins so.
  public func _apxStop(_ key: String) {
    for k in layer.animationKeys() ?? [] where k.hasPrefix(key) { layer.removeAnimation(forKey: k) }
    if let i = self as? UIImageView, i.lights?.hasPrefix(key) == true { i.endLights() }
  }
  /// The layers one after the other. nil: the symbol has none; infinity: without an end.
  private func light(_ c: SymbolEffectConfiguration, _ o: SymbolEffectOptions, _ key: String, isEndless: Bool) -> TimeInterval? {
    let d = c._apxDetails, r = o._apxRepeat, step = 0.25 / max(0.01, o._apxSpeed), isForEver = r.forEver ?? isEndless
    func frames(_ image: UIImage?) -> [UIImage]? {
      guard let image, var all = image._apxFrames(ofLayers: (d.contains("hideInactiveLayers") ? 1 : 0) | (d.contains("cumulative") ? 0 : 2)) else { return nil }
      if d.contains("reversing") { all += all.dropLast().dropFirst().reversed() }
      return all + Array(repeating: image, count: Int((r.delay / step).rounded(.up)))
    }
    guard let i = self as? UIImageView, let all = frames(i.image) else { return nil }
    func begin(_ i: UIImageView, _ all: [UIImage]) {
      i.stopAnimating()
      i.animationImages = all; i.animationDuration = step * Double(all.count); i.animationRepeatCount = isForEver ? 0 : max(1, r.count ?? 1)
      i.startAnimating()
    }
    begin(i, all)
    i.lights = key
    // Another image has other layers, and out of a window nothing moves. One that is as it was goes on where it is.
    i._apxImageChanged = { [weak i] in
      guard let i else { return }
      guard isForEver || i.isAnimating, let all = frames(i.image) else { return i.endLights() }
      if i.isAnimating && all.count == i.animationImages?.count { i.animationImages = all } else { begin(i, all) }
    }
    return isForEver ? .infinity : i.animationDuration * Double(i.animationRepeatCount)
  }
}

private final class Added {
  let configuration: SymbolEffectConfiguration, effect: any SymbolEffect, key: String
  init(_ e: any SymbolEffect, _ k: String) { configuration = e.configuration; effect = e; key = k }
}
nonisolated(unsafe) private var addedKey: UInt8 = 0
nonisolated(unsafe) private var lightsKey: UInt8 = 0
nonisolated(unsafe) private var last = 0

extension UIImageView {
  /// The key of the effect that lights up the layers.
  fileprivate var lights: String? {
    get { objc_getAssociatedObject(self, &lightsKey) as? String }
    set { objc_setAssociatedObject(self, &lightsKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
  }
  fileprivate func endLights() { lights = nil; _apxImageChanged = nil; stopAnimating(); animationImages = nil }
  /// What was added and has no end by itself.
  private var added: [Added] {
    get { objc_getAssociatedObject(self, &addedKey) as? [Added] ?? [] }
    set { objc_setAssociatedObject(self, &addedKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
  }
  private func add(_ e: any SymbolEffect, _ o: SymbolEffectOptions, _ animated: Bool, isEndless: Bool, _ done: UISymbolEffectCompletion?) {
    let c = e.configuration
    // Documented for an effect that is there already: the new one takes its place.
    remove(c._apxName, animated: false, forNew: true, nil)
    last += 1
    let key = "addedEffect\(last)."
    func finished(_ after: TimeInterval) {
      guard let done else { return }
      DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in done(UISymbolEffectCompletionContext(sender: self, effect: e, contentTransition: nil, isFinished: true)) }
    }
    switch c._apxName {
    case "scale":
      let k = c._apxDetails.contains("down") ? 0.8 : c._apxDetails.contains("up") ? 1.25 : 1
      added.append(Added(e, key)); stay(animated, scale: k); finished(animated ? 0.3 : 0)
    case "disappear", "drawOff", "drawOn": added.append(Added(e, key)); stay(animated, opacity: 0); finished(animated ? 0.3 : 0)
    case "appear": stay(animated, opacity: 1); finished(animated ? 0.3 : 0)
    default:
      let time = _apxPlay(c, o, key, isEndless: isEndless)
      if time == nil { added.append(Added(e, key)) } else { finished(time!) }
    }
  }
  /// The state that such an effect leaves the symbol in, until it is removed.
  private func stay(_ animated: Bool, scale: Double? = nil, opacity: Float? = nil) {
    func go(_ path: String, _ from: Any?, _ to: Any) {
      if animated { let a = CABasicAnimation(keyPath: path); a.fromValue = from; a.toValue = to; a.duration = 0.3; layer.add(a, forKey: "symbolState." + path) }
      layer.setValue(to, forKeyPath: path)
    }
    if let scale { go("transform.scale", layer.value(forKeyPath: "transform.scale"), scale) }
    if let opacity { go("opacity", layer.opacity, opacity) }
  }
  private func remove(_ name: String?, animated: Bool, forNew: Bool = false, _ done: (() -> Void)?) {
    let gone = added.filter { name == nil || $0.configuration._apxName == name }
    added.removeAll { a in gone.contains { $0 === a } }
    var time = 0.0
    for a in gone {
      _apxStop(a.key)
      if forNew { continue }
      switch a.configuration._apxName {
      case "scale": stay(animated, scale: 1); time = animated ? 0.3 : 0
      case "disappear", "drawOff", "drawOn": stay(animated, opacity: 1); time = animated ? 0.3 : 0
      default: break
      }
    }
    if let done { DispatchQueue.main.asyncAfter(deadline: .now() + time, execute: done) }
  }

  @preconcurrency public func addSymbolEffect(_ effect: some DiscreteSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default, animated: Bool = true, completion: UISymbolEffectCompletion? = nil) {
    add(effect, options, animated, isEndless: false, completion)
  }
  @preconcurrency public func addSymbolEffect(_ effect: some IndefiniteSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default, animated: Bool = true, completion: UISymbolEffectCompletion? = nil) {
    add(effect, options, animated, isEndless: true, completion)
  }
  @preconcurrency public func addSymbolEffect(_ effect: some DiscreteSymbolEffect & IndefiniteSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default, animated: Bool = true, completion: UISymbolEffectCompletion? = nil) {
    add(effect, options, animated, isEndless: true, completion)
  }
  private func take(_ e: any SymbolEffect, _ animated: Bool, _ done: UISymbolEffectCompletion?) {
    remove(e.configuration._apxName, animated: animated, done.map { done in { [weak self] in done(UISymbolEffectCompletionContext(sender: self, effect: e, contentTransition: nil, isFinished: true)) } })
  }
  @preconcurrency public func removeSymbolEffect(ofType effect: some DiscreteSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default, animated: Bool = true, completion: UISymbolEffectCompletion? = nil) { take(effect, animated, completion) }
  @preconcurrency public func removeSymbolEffect(ofType effect: some IndefiniteSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default, animated: Bool = true, completion: UISymbolEffectCompletion? = nil) { take(effect, animated, completion) }
  @preconcurrency public func removeSymbolEffect(ofType effect: some DiscreteSymbolEffect & IndefiniteSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default, animated: Bool = true, completion: UISymbolEffectCompletion? = nil) { take(effect, animated, completion) }
  @preconcurrency public func removeAllSymbolEffects(options: SymbolEffectOptions = .default, animated: Bool = true) { remove(nil, animated: animated, nil) }

  /// UNDOCUMENTED: whichever transition it is, the old symbol becomes smaller and fainter, and the new one the other way round.
  @preconcurrency public func setSymbolImage(_ image: UIImage, contentTransition: some ContentTransitionSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default, completion: UISymbolEffectCompletion? = nil) {
    let time = 0.35 / max(0.01, options._apxSpeed), was = self.image
    self.image = image
    if was != nil && window != nil {
      let old = CABasicAnimation(keyPath: "transform.scale"), fade = CABasicAnimation(keyPath: "opacity"), all = CAAnimationGroup()
      old.fromValue = contentTransition.configuration._apxDetails.contains("upUp") ? 1.4 : 0.6; old.toValue = 1; fade.fromValue = 0; fade.toValue = 1
      all.animations = [old, fade]; all.duration = time
      layer.add(all, forKey: "symbolContent")
    }
    guard let completion else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + (window == nil ? 0 : time)) { [weak self] in completion(UISymbolEffectCompletionContext(sender: self, effect: nil, contentTransition: contentTransition, isFinished: true)) }
  }
}

private final class Transition {
  let effect: any ContentTransitionSymbolEffect & SymbolEffect, options: SymbolEffectOptions
  init(_ e: any ContentTransitionSymbolEffect & SymbolEffect, _ o: SymbolEffectOptions) { effect = e; options = o }
}
extension UISymbolContentTransition {
  public convenience init(_ contentTransition: any ContentTransitionSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default) {
    self.init(_apxStart: contentTransition.configuration._apxDetails.contains("upUp") ? 1.4 : 0.6, speed: options._apxSpeed, effect: Transition(contentTransition, options))
  }
  public var contentTransition: any ContentTransitionSymbolEffect & SymbolEffect { (_apxEffect as! Transition).effect }
  public var options: SymbolEffectOptions { (_apxEffect as! Transition).options }
}
extension UIBarButtonItem {
  @preconcurrency public func setSymbolImage(_ image: UIImage, contentTransition: some ContentTransitionSymbolEffect & SymbolEffect, options: SymbolEffectOptions = .default) {
    _apxSetSymbolImage(image, transition: UISymbolContentTransition(contentTransition, options: options))
  }
}

public typealias UISymbolEffectCompletion = @MainActor (UISymbolEffectCompletionContext) -> Void
@MainActor public struct UISymbolEffectCompletionContext: Sendable {
  public private(set) weak var sender: AnyObject?
  public let effect: (any SymbolEffect)?
  public let contentTransition: (any ContentTransitionSymbolEffect & SymbolEffect)?
  public let isFinished: Bool
}
