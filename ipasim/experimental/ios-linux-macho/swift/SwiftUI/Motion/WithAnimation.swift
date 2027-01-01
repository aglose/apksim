// Which animation a change gets: `withAnimation`, and the modifiers that say it for what is in them.
import Foundation

public func withAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
  var t = Transaction.current
  t.animation = animation
  return try withTransaction(t, body)
}
public struct AnimationCompletionCriteria: Hashable, Sendable {
  let removal: Bool
  public static let logicallyComplete = AnimationCompletionCriteria(removal: false)
  public static let removed = AnimationCompletionCriteria(removal: true)
}
/// A change that animates nothing is over at once.
public func withAnimation<Result>(_ animation: Animation? = .default, completionCriteria: AnimationCompletionCriteria = .logicallyComplete, _ body: () throws -> Result, completion: @escaping () -> Void) rethrows -> Result {
  var t = Transaction.current
  t.animation = animation
  return try _apxWith(t, _ApxAnimationGroup(removal: completionCriteria.removal, completion), body)
}
func _apxWith<R>(_ t: Transaction, _ g: _ApxAnimationGroup, _ body: () throws -> R) rethrows -> R {
  var t = t
  t.groups.append(g)
  defer { g.close() }
  return try withTransaction(t, body)
}
extension Transaction {
  /// UNDOCUMENTED: that one which is added while nothing is under way is called with the end of the change that the transaction is used for.
  public mutating func addAnimationCompletion(criteria: AnimationCompletionCriteria = .logicallyComplete, _ completion: @escaping () -> Void) {
    let g = _ApxAnimationGroup(removal: criteria.removal, completion)
    groups.append(g)
    _apxOnMain { g.close() }                           // after the turn in which it is used
  }
}

final class _ApxTransactionNode: _ApxNode, _ApxTransactionScope {
  var rule: (inout Transaction) -> Void = { _ in }, value: Any?
  /// The change of the tree that it is for; nil: every one.
  var only: Int?
  override init(_ cx: _ApxContext) { super.init(cx); cx.host.scopes += 1 }
  func change(_ t: inout Transaction) { if only == nil || only == context.host.change { rule(&t) } }
  override func end() { if isAlive { context.host.scopes -= 1 }; super.end() }
  static func make<C: View>(_ c: C, _ old: _ApxNode?, _ cx: _ApxContext, _ f: (_ApxTransactionNode, Bool) -> Void) -> _ApxNode {
    let n = old as? _ApxTransactionNode ?? _ApxTransactionNode(cx)
    n.context = cx; f(n, old == nil); n.only(c, cx); return n
  }
}
@frozen public struct _AnimationModifier<Value: Equatable>: ViewModifier {        // LAYOUT: probed
  public typealias Body = Never
  public var animation: Animation?
  public var value: Value
  @inlinable public init(animation: Animation?, value: Value) { self.animation = animation; self.value = value }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxTransactionNode.make(c, old, cx) { n, new in
      if new { n.only = -1 } else if (n.value as? Value) != m.value { n.only = cx.host.change }
      n.value = m.value
      let a = m.animation; n.rule = { $0.animation = a }
    }
  }
}
extension _AnimationModifier: Equatable {}
/// What `EquatableView.animation(_:)` is.
@frozen public struct _AnimationView<Content: View & Equatable>: View {          // LAYOUT: guess
  public typealias Body = Never
  public var content: Content, animation: Animation?
  @inlinable public init(content: Content, animation: Animation?) { self.content = content; self.animation = animation }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _AnimationModifier._apxNode(_AnimationModifier(animation: v.animation, value: v.content), v.content, old, cx)
  }
}
struct _ApxAlwaysAnimation: ViewModifier {
  typealias Body = Never
  var animation: Animation?
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxTransactionNode.make(c, old, cx) { n, _ in let a = m.animation; n.rule = { $0.animation = a } }
  }
}
@frozen public struct _TransactionModifier: ViewModifier {                        // LAYOUT: probed
  public typealias Body = Never
  public var transform: (inout Transaction) -> Void
  @inlinable public init(transform: @escaping (inout Transaction) -> Void) { self.transform = transform }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxTransactionNode.make(c, old, cx) { n, _ in n.rule = m.transform }
  }
}
@frozen public struct _ValueTransactionModifier<Value: Equatable>: ViewModifier {
  public typealias Body = Never
  public var value: Value
  public var transform: (inout Transaction) -> Void
  @inlinable public init(value: Value, transform: @escaping (inout Transaction) -> Void) { self.value = value; self.transform = transform }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxTransactionNode.make(c, old, cx) { n, new in
      if new { n.only = -1 } else if (n.value as? Value) != m.value { n.only = cx.host.change }
      n.value = m.value; n.rule = m.transform
    }
  }
}
extension View {
  @inlinable nonisolated public func animation<V: Equatable>(_ animation: Animation?, value: V) -> some View { modifier(_AnimationModifier(animation: animation, value: value)) }
  @available(*, deprecated, message: "Use withAnimation or animation(_:value:) instead.")
  @_disfavoredOverload nonisolated public func animation(_ animation: Animation?) -> some View { modifier(_ApxAlwaysAnimation(animation: animation)) }
  /// Only for the modifiers that `body` puts around the content.
  nonisolated public func animation<V: View>(_ animation: Animation?, @ViewBuilder body: (PlaceholderContentView<Self>) -> V) -> some View {
    transaction({ $0.animation = animation }, body: body)
  }
  @inlinable nonisolated public func transaction(_ transform: @escaping (inout Transaction) -> Void) -> some View { modifier(_TransactionModifier(transform: transform)) }
  @inlinable nonisolated public func transaction(value: some Equatable, _ transform: @escaping (inout Transaction) -> Void) -> some View { modifier(_ValueTransactionModifier(value: value, transform: transform)) }
  nonisolated public func transaction<V: View>(_ transform: @escaping (inout Transaction) -> Void, @ViewBuilder body: (PlaceholderContentView<Self>) -> V) -> some View {
    body(PlaceholderContentView(content: self, passes: true)).modifier(_TransactionModifier(transform: transform))
  }
}
/// The content of a modifier made by a closure, a transition or an animator.
public struct PlaceholderContentView<Value>: View {
  public typealias Body = Never
  let make: (_ApxNode?, _ApxContext) -> _ApxNode, same: (Any) -> Bool, content: Any
  /// `passes`: the transaction that the modifiers around it get is not the content's.
  init<C: View>(content c: C, passes: Bool = false) {
    content = c
    same = { ($0 as? C).map { _apxSame($0, c) } ?? false }
    make = passes ? { _ApxOutsideNode.make(c, $0, $1) } : { C._apxNode(c, $0, $1) }
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { v.make(old, cx) }
}
extension PlaceholderContentView: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { a.same(b.content) } }
/// UNDOCUMENTED: what is in it gets the transaction as it is around `transaction(_:body:)`, whose own change ends here.
final class _ApxOutsideNode: _ApxNode, _ApxTransactionScope {
  private var isAsked = false
  override init(_ cx: _ApxContext) { super.init(cx); cx.host.scopes += 1 }
  override func end() { if isAlive { context.host.scopes -= 1 }; super.end() }
  static func make<C: View>(_ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxOutsideNode ?? _ApxOutsideNode(cx); n.context = cx; n.only(c, cx); return n
  }
  func change(_ t: inout Transaction) {
    var n = above
    while let x = n, !(x is _ApxTransactionNode) { n = x.above }
    if let n { t = n.above?.nodeTransaction ?? context.host.transaction }
  }
}

// MARK: What an update does to a scroll view

public struct ScrollContentOffsetAdjustmentBehavior: Sendable {
  let n: Int
  /// An update that says so leaves the offset alone when the content changes.
  static var isOff: Bool { Transaction.current.scrollContentOffsetAdjustmentBehavior.n != 0 }
  public static var automatic: ScrollContentOffsetAdjustmentBehavior { .init(n: 0) }
  public static var disabled: ScrollContentOffsetAdjustmentBehavior { .init(n: 1) }
}
private struct Adjusting: TransactionKey { static let defaultValue = ScrollContentOffsetAdjustmentBehavior.automatic }
private struct Keeping: TransactionKey { static let defaultValue = false }
extension Transaction {
  public var scrollContentOffsetAdjustmentBehavior: ScrollContentOffsetAdjustmentBehavior { get { self[Adjusting.self] } set { self[Adjusting.self] = newValue } }
  public var scrollPositionUpdatePreservesVelocity: Bool { get { self[Keeping.self] } set { self[Keeping.self] = newValue } }
}
