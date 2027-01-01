// What runs when a view comes and goes and when a value changes. All of it after the screen is right (`_ApxHost.after`).
import Combine
import Foundation

// MARK: onAppear, onDisappear

@frozen public struct _AppearanceActionModifier: ViewModifier {                  // LAYOUT: probed
  public typealias Body = Never
  public var appear: (() -> Void)?
  public var disappear: (() -> Void)?
  @inlinable public init(appear: (() -> Void)? = nil, disappear: (() -> Void)? = nil) { self.appear = appear; self.disappear = disappear }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxAppearanceNode ?? _ApxAppearanceNode(cx)
    n.context = cx; n.appear = m.appear; n.disappear = m.disappear
    n.only(c, cx)
    if n !== old { n.isShown = true }
    return n
  }
}
/// UNDOCUMENTED: a view inside appears before one around it, and siblings in their order, as their nodes come to be; they
/// disappear from the outside in. A container that hides a view without ending it (a page, a tab) sets `isShown` of the nodes below.
public final class _ApxAppearanceNode: _ApxNode {
  var appear: (() -> Void)?, disappear: (() -> Void)?
  var isShown = false {
    didSet {
      if isShown == oldValue { return }
      if isShown { context.host.after(.appear) { [weak self] in if let self, self.isShown, !self.hasAppeared { self.hasAppeared = true; self.appear?() } } }
      else if hasAppeared { hasAppeared = false; let f = disappear; context.host.after(.disappear) { f?() } }
    }
  }
  private var hasAppeared = false
  public override func end() { if isAlive { isShown = false }; super.end() }
  /// For all below a node: a page that another one covers, and comes back from under it.
  public static func show(_ shown: Bool, below n: _ApxNode) {   // rows out of sight (`isHidden`) stay so
    if n.isHidden && shown { return }
    for c in n.below { show(shown, below: c) }
    for t in n.shownTrees { if let r = t.root { show(shown, below: r) } }
    (n as? _ApxAppearanceNode)?.isShown = shown
    (n as? _ApxTaskNode)?.isShown = shown
  }
  /// For an element of a container that shows only some: what is below it, and the structure and modifiers between it and the container.
  static func show(_ shown: Bool, around e: _ApxNode, upTo container: _ApxNode) {
    show(shown, below: e)
    var n: _ApxNode? = e
    while let x = n, x !== container {
      // A structure of several elements appears with the others.
      if x !== e && x.children.count > 1 && !(x is _ApxWrapper) { return }
      (x as? _ApxAppearanceNode)?.isShown = shown; (x as? _ApxTaskNode)?.isShown = shown
      n = x.above
    }
  }
}
extension View {
  @inlinable nonisolated public func onAppear(perform action: (() -> Void)? = nil) -> some View { modifier(_AppearanceActionModifier(appear: action)) }
  @inlinable nonisolated public func onDisappear(perform action: (() -> Void)? = nil) -> some View { modifier(_AppearanceActionModifier(disappear: action)) }
}

// MARK: onChange

/// The older form: the action gets the new value.
@frozen public struct _ValueActionModifier<Value: Equatable>: ViewModifier {      // LAYOUT: probed
  public typealias Body = Never
  public var value: Value
  public var action: (Value) -> Void
  @inlinable public init(value: Value, action: @escaping (Value) -> Void) { self.value = value; self.action = action }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxChangeNode.make(m.value, false, c, old, cx) { $1 }.run(m.action)
  }
}
struct _ApxChangeModifier<Value: Equatable>: ViewModifier {
  typealias Body = Never
  var value: Value, initial: Bool, action: (Value, Value) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxChangeNode.make(m.value, m.initial, c, old, cx) { ($0, $1) }.run { m.action($0.0, $0.1) }
  }
}
/// The action that runs is the one that came with the new value: its closure sees the view as it is then.
final class _ApxChangeNode<Value: Equatable>: _ApxNode {
  var value: Value
  init(_ v: Value, _ cx: _ApxContext) { value = v; super.init(cx) }
  struct Made<A> {
    let node: _ApxChangeNode, change: A?
    func run(_ f: @escaping (A) -> Void) -> _ApxNode { if let change { node.context.host.after(.change) { f(change) } }; return node }
  }
  static func make<C: View, A>(_ v: Value, _ initial: Bool, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext, _ f: (Value, Value) -> A) -> Made<A> {
    var change: A?, n: _ApxChangeNode
    if let was = old as? _ApxChangeNode {
      n = was
      if n.value != v { change = f(n.value, v); n.value = v }
    } else {
      n = _ApxChangeNode(v, cx)
      if initial { change = f(v, v) }
    }
    n.context = cx
    n.only(c, cx)
    return Made(node: n, change: change)
  }
}
extension View {
  @available(iOS, deprecated: 17.0)
  @inlinable nonisolated public func onChange<V: Equatable>(of value: V, perform action: @escaping (_ newValue: V) -> Void) -> some View {
    modifier(_ValueActionModifier(value: value, action: action))
  }
  @available(iOS 17, *)
  nonisolated public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (_ oldValue: V, _ newValue: V) -> Void) -> some View {
    modifier(_ApxChangeModifier(value: value, initial: initial, action: action))
  }
  @available(iOS 17, *)
  nonisolated public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping () -> Void) -> some View {
    modifier(_ApxChangeModifier(value: value, initial: initial, action: { _, _ in action() }))
  }
}

// MARK: onReceive

/// What `onReceive` makes, in the app itself: Xcode inlines it.
@frozen public struct SubscriptionView<PublisherType: Publisher, Content: View>: View where PublisherType.Failure == Never {  // LAYOUT: probed. Probed is all but the place of `content`, which was empty.
  public typealias Body = Never
  public var content: Content
  public var publisher: PublisherType
  public var action: (PublisherType.Output) -> Void
  @inlinable nonisolated public init(content: Content, publisher: PublisherType, action: @escaping (PublisherType.Output) -> Void) {
    self.content = content; self.publisher = publisher; self.action = action
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let was = old as? _ApxReceiveNode<PublisherType>, n = was ?? _ApxReceiveNode(v.publisher, cx)
    let other = was == nil || !_apxSame(n.publisher, v.publisher)
    n.context = cx; n.publisher = v.publisher; n.action = v.action
    n.only(v.content, cx)
    if other { n.subscribe() }
    return n
  }
}
/// Subscribed for as long as the view is there, also while a page covers it. UNDOCUMENTED: it subscribes when the screen is right, as a publisher
/// with a value sends it at once; anew when the parent gives another publisher, which one that is made in a body mostly is. The action is
/// the one of the last body. What another thread sends goes to the main one.
final class _ApxReceiveNode<P: Publisher>: _ApxNode where P.Failure == Never {
  var publisher: P, action: (P.Output) -> Void = { _ in }
  private var subscription: AnyCancellable?, number = 0
  init(_ p: P, _ cx: _ApxContext) { publisher = p; super.init(cx) }
  func subscribe() {
    number += 1
    let mine = number
    context.host.after(.appear) { [weak self] in
      guard let self, self.isAlive, self.number == mine else { return }
      self.subscription = self.publisher.sink { [weak self] v in
        if _apxIsMain() { self?.got(v, mine) } else { _apxOnMain { self?.got(v, mine) } }
      }
    }
  }
  private func got(_ v: P.Output, _ n: Int) { if isAlive && n == number { action(v) } }
  override func end() { subscription = nil; super.end() }
}
extension View {
  @inlinable nonisolated public func onReceive<P: Publisher>(_ publisher: P, perform action: @escaping (P.Output) -> Void) -> some View where P.Failure == Never {
    SubscriptionView(content: self, publisher: publisher, action: action)
  }
}

// MARK: task

/// Starts with the view, or anew with another id, and is cancelled when the view goes.
public final class _ApxTaskNode: _ApxNode {
  var start: (() -> Task<Void, Never>)?, id: Any?
  private var task: Task<Void, Never>?
  var isShown = false { didSet { if isShown != oldValue { if isShown { again() } else { task?.cancel(); task = nil } } } }
  func again() {
    task?.cancel(); task = nil
    context.host.after(.task) { [weak self] in if let self, self.isShown, self.task == nil { self.task = self.start?() } }
  }
  public override func end() { if isAlive { isShown = false }; super.end() }

  static func make<ID: Equatable, C: View>(_ id: ID, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext, _ start: @escaping () -> Task<Void, Never>) -> _ApxNode {
    let n = old as? _ApxTaskNode ?? _ApxTaskNode(cx)
    n.context = cx; n.start = start
    n.only(c, cx)
    let other = (n.id as? ID).map { $0 != id } ?? true
    n.id = id
    if n !== old { n.isShown = true } else if other && n.isShown { n.again() }
    return n
  }
}
@frozen public struct _TaskModifier: ViewModifier {
  public typealias Body = Never
  @usableFromInline let action: @Sendable () async -> Void
  @usableFromInline let priority: TaskPriority
  @inlinable nonisolated public init(priority: TaskPriority, action: @escaping @Sendable () async -> Void) { self.priority = priority; self.action = action }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxTaskNode.make(0, c, old, cx) { Task(priority: m.priority, operation: m.action) }
  }
}
@frozen public struct _TaskValueModifier<Value: Equatable>: ViewModifier {
  public typealias Body = Never
  @usableFromInline let action: @Sendable () async -> Void
  @usableFromInline let priority: TaskPriority
  @usableFromInline let value: Value
  @inlinable nonisolated public init(value: Value, priority: TaskPriority, action: @escaping @Sendable () async -> Void) { self.value = value; self.priority = priority; self.action = action }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxTaskNode.make(m.value, c, old, cx) { Task(priority: m.priority, operation: m.action) }
  }
}
/// The forms of newer SDKs: with a name and an executor, and an action that says where it wants to run.
@available(iOS 17, *) public struct _TaskModifier2: ViewModifier {
  public typealias Body = Never
  let name: String, priority: TaskPriority, start: () -> Task<Void, Never>
  @available(iOS 18, *)
  nonisolated public init(name: String, executorPreference: (any TaskExecutor)?, priority: TaskPriority, action: __owned @escaping @isolated(any) () async -> Void) {
    self.name = name; self.priority = priority
    start = { _apxTask(name, executorPreference, priority, action) }
  }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxTaskNode.make(0, c, old, cx, m.start) }
}
@available(iOS 17, *) public struct _TaskValueModifier2<ID: Equatable>: ViewModifier {
  public typealias Body = Never
  let id: ID, start: () -> Task<Void, Never>
  @available(iOS 18, *)
  nonisolated public init(id: ID, name: String, executorPreference: (any TaskExecutor)?, priority: TaskPriority, action: __owned @escaping @isolated(any) () async -> Void) {
    self.id = id
    start = { _apxTask(name, executorPreference, priority, action) }
  }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxTaskNode.make(m.id, c, old, cx, m.start) }
}
@available(iOS 18, *) private func _apxTask(_ name: String, _ on: (any TaskExecutor)?, _ p: TaskPriority, _ f: @escaping @isolated(any) () async -> Void) -> Task<Void, Never> {
  Task(executorPreference: on, priority: p) { await f() }
}
extension View {
  @inlinable nonisolated public func task(priority: TaskPriority = .userInitiated, @_inheritActorContext _ action: @escaping @Sendable () async -> Void) -> some View {
    modifier(_TaskModifier(priority: priority, action: action))
  }
  nonisolated public func task<T: Equatable>(id value: T, priority: TaskPriority = .userInitiated, @_inheritActorContext _ action: @escaping @Sendable () async -> Void) -> some View {
    modifier(_TaskValueModifier(value: value, priority: priority, action: action))
  }
}
