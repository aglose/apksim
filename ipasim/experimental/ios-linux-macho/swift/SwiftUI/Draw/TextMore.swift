// What a text does beside being read: it changes with an animation, is copied, and says something else aloud.
import Foundation

extension Text {
  @_disfavoredOverload public func accessibilityLabel<S: StringProtocol>(_ label: S) -> Text { spoken(Text(verbatim: String(label))) }
  public func accessibilityLabel(_ label: Text) -> Text { spoken(label) }
  public func accessibilityLabel(_ labelKey: LocalizedStringKey) -> Text { spoken(Text(labelKey)) }
  private func spoken(_ t: Text) -> Text { var r = Text(_apx: ""); r.storage = .other(_ApxSpokenStorage(self, t)); return r }
}
final class _ApxSpokenStorage: _ApxTextStorage {
  let text: Text, label: Text
  init(_ t: Text, _ l: Text) { text = t; label = l }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
    var r = text.runs(e, l)
    for i in r.indices { r[i].spoken = i == 0 ? label.string(e) : "" }
    return r
  }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxSpokenStorage).map { $0.text == text && $0.label == label } ?? false }
  override var next: Date? { text.next }
}

#if canImport(UIKit)
import QuartzCore
import Symbols
import UIKit

// MARK: contentTransition

public struct ContentTransition: Equatable, Sendable {
  enum Kind: Equatable { case identity, interpolate, opacity, numbers, symbol }
  let kind: Kind
  public static let identity = ContentTransition(kind: .identity), interpolate = ContentTransition(kind: .interpolate), opacity = ContentTransition(kind: .opacity)
  /// UNDOCUMENTED: how the digits roll. Here they fade, as with `opacity`.
  public static func numericText(countsDown: Bool = false) -> ContentTransition { ContentTransition(kind: .numbers) }
  public static func numericText(value: Double) -> ContentTransition { ContentTransition(kind: .numbers) }
  public static func symbolEffect<T: ContentTransitionSymbolEffect & SymbolEffect>(_ effect: T, options: SymbolEffectOptions = .default) -> ContentTransition { ContentTransition(kind: .symbol) }
  public static var symbolEffect: ContentTransition { ContentTransition(kind: .symbol) }
}
extension EnvironmentValues {
  private enum ContentTag {}
  /// UNDOCUMENTED: which one there is at first. A text that changes in an animation fades.
  public var contentTransition: ContentTransition {
    get { self[_ApxKey(ContentTag.self, .interpolate)] }
    set { self[_ApxKey(ContentTag.self, .interpolate)] = newValue }
  }
  private enum DrawingTag {}
  public var contentTransitionAddsDrawingGroup: Bool {
    get { self[_ApxKey(DrawingTag.self, false)] }
    set { self[_ApxKey(DrawingTag.self, false)] = newValue }
  }
}
extension View {
  nonisolated public func contentTransition(_ transition: ContentTransition) -> some View { environment(\.contentTransition, transition) }
}
extension _ApxNode {
  /// The contents of `v` are about to be others: in an animation the old ones fade into them. Their time is that of the default animation.
  final func content(of v: UIView) {
    guard nodeTransaction.animation != nil, context.environment.contentTransition != .identity, v.window != nil else { return }
    let t = CATransition()
    t.type = .fade; t.duration = 0.35
    v.layer.add(t, forKey: "apx.content")
  }
}

// MARK: textSelection

extension View {
  nonisolated public func textSelection<S: TextSelectability>(_ selectability: S) -> some View { environment(\.isTextSelectable, S.allowsSelection) }
}
extension EnvironmentValues {
  private enum SelectableTag {}
  var isTextSelectable: Bool {
    get { self[_ApxKey(SelectableTag.self, false)] }
    set { self[_ApxKey(SelectableTag.self, false)] = newValue }
  }
}
/// A long press on a text that can be selected offers to copy all of it, as on an iPhone, where no part of it can be chosen.
final class _ApxCopying: NSObject, UIEditMenuInteractionDelegate {
  private weak var label: UILabel?
  private var menu: UIInteraction?, press: UILongPressGestureRecognizer!
  init(_ l: UILabel) {
    label = l; super.init()
    press = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
    l.addGestureRecognizer(press)
    if #available(iOS 16, *) { let i = UIEditMenuInteraction(delegate: self); l.addInteraction(i); menu = i }
  }
  func end() { if let press { label?.removeGestureRecognizer(press) }; if let menu { label?.removeInteraction(menu) } }
  @objc private func pressed(_ g: UILongPressGestureRecognizer) {
    guard g.state == .began, #available(iOS 16, *), let label else { return }
    (menu as? UIEditMenuInteraction)?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: g.location(in: label)))
  }
  @available(iOS 16, *) func editMenuInteraction(_ i: UIEditMenuInteraction, menuFor c: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
    let title = Bundle(for: UIView.self).localizedString(forKey: "Copy", value: "Copy", table: nil)
    return UIMenu(children: [UIAction(title: title) { [weak self] _ in UIPasteboard.general.string = self?.label.map { $0.attributedText?.string ?? $0.text ?? "" } }])
  }
}
#endif
