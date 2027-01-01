// `matchedGeometryEffect`: views of one name have the frame of one of them. DESIGN.md, 4.
import Foundation

@frozen @propertyWrapper public struct Namespace: DynamicProperty {              // LAYOUT: probed
  @frozen public struct ID: Hashable { @usableFromInline var id: Int }
  @usableFromInline var id: Int
  @inlinable public init() { id = 0 }
  public var wrappedValue: Namespace.ID { ID(id: id) }
  nonisolated(unsafe) private static var last = 0
  private final class Number { let n: Int; init() { Namespace.last += 1; n = Namespace.last } }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    let n = o.slots[slot] as? Number ?? Number()
    o.slots[slot] = n; id = n.n
  }
}
@frozen public struct MatchedGeometryProperties: OptionSet, Sendable {
  public let rawValue: UInt32
  @inlinable public init(rawValue: UInt32) { self.rawValue = rawValue }
  public static let position = MatchedGeometryProperties(rawValue: 1), size = MatchedGeometryProperties(rawValue: 2)
  public static let frame: MatchedGeometryProperties = [.position, .size]
}
@frozen public struct _MatchedGeometryEffect<ID: Hashable>: ViewModifier {        // LAYOUT: probed
  public typealias Body = Never
  public var id: ID
  public var namespace: Namespace.ID
  public var properties: MatchedGeometryProperties
  public var anchor: UnitPoint
  public var isSource: Bool
  @usableFromInline init(id: ID, namespace: Namespace.ID, properties: MatchedGeometryProperties, anchor: UnitPoint, isSource: Bool) {
    self.id = id; self.namespace = namespace; self.properties = properties; self.anchor = anchor; self.isSource = isSource
  }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxMatchWrapper>.make(m, c, old, cx, new: { _ApxMatchWrapper($0, $1) }, tune: { w, m in
      w.set(_ApxMatchName(id: AnyHashable(m.id), space: m.namespace.id), m.properties, m.anchor, m.isSource)
    })
  }
}
extension View {
  nonisolated public func matchedGeometryEffect<ID: Hashable>(id: ID, in namespace: Namespace.ID, properties: MatchedGeometryProperties = .frame, anchor: UnitPoint = .center, isSource: Bool = true) -> some View {
    modifier(_MatchedGeometryEffect(id: id, namespace: namespace, properties: properties, anchor: anchor, isSource: isSource))
  }
}

struct _ApxMatchName: Hashable { var id: AnyHashable, space: Int }
/// The views of one tree that have a name, and where the source of each name was last, in the coordinates of the tree's container.
final class _ApxMatches {
  fileprivate var all: [_ApxMatchWrapper.Number: _ApxMatchWrapper] = [:]
  fileprivate var places: [_ApxMatchName: Place] = [:]
  /// `gone`: the change of the tree with which the view went. One that comes with the same change takes its place; a later one finds nothing there.
  fileprivate struct Place { var rect: CGRect, by: _ApxMatchWrapper.Number, gone: Int? = nil }
  /// After the layout, when all have their place: those that go where another one is.
  func settle() {
    for w in all.values.sorted(by: { $0.number < $1.number }) { w.follow() }
    if places.contains(where: { $1.gone != nil }) { places = places.filter { $1.gone == nil } }
  }
}
/// The layout around it knows nothing of the effect: it only gives its content another place.
final class _ApxMatchWrapper: _ApxWrapper {
  /// Its address would name another one, once it is gone.
  typealias Number = Int
  nonisolated(unsafe) private static var last = 0
  let number: Number
  /// It is on its way out: what comes in its place is where it goes.
  var isLeaving: Bool { left != nil }
  private var left: Int?
  func leave() { if left == nil { left = context.host.change } }
  private var name = _ApxMatchName(id: 0, space: 0), properties = MatchedGeometryProperties.frame, anchor = UnitPoint.center, isSource = true
  private var seat: CGRect?, target: CGRect?
  private var matches: _ApxMatches { context.host.matches }
  override init(_ e: _ApxNode, _ cx: _ApxContext) { Self.last += 1; number = Self.last; super.init(e, cx); cx.host.matches.all[number] = self }
  override func end() {
    if isAlive {
      matches.all[number] = nil
      if matches.places[name]?.by == number { let now = context.host.change; if left ?? now == now { matches.places[name]!.gone = now } else { matches.places[name] = nil } }
    }
    super.end()
  }
  func set(_ n: _ApxMatchName, _ p: MatchedGeometryProperties, _ a: UnitPoint, _ s: Bool) {
    if n == name && p == properties && a == anchor && s == isSource { return }
    name = n; properties = p; anchor = a; isSource = s; sizeChanged()
  }
  override func arrange(_ r: CGRect) {
    let isNew = seat == nil, whole = inContainer(r), before = matches.places[name].flatMap { $0.gone ?? context.host.change == context.host.change ? $0 : nil }
    seat = r
    if isSource && !isLeaving { matches.places[name] = .init(rect: whole, by: number) }
    if isNew, let before, isSource, before.by != number, nodeTransaction.animation != nil {
      go(r, from: matched(r, whole, before.rect))
    } else if isSource && !isLeaving { go(r) } else if target == nil { go(r) }
  }
  /// `r` changed to be where the other one is, as far as `properties` says, both in the container; the result is in the coordinates of `r`.
  private func matched(_ r: CGRect, _ mine: CGRect, _ other: CGRect) -> CGRect {
    var t = mine
    if properties.contains(.size) { t.size = other.size }
    let at = properties.contains(.position) ? other : mine, anchor = context.environment.seen(anchor)
    t.origin = CGPoint(x: at.minX + at.width * anchor.x - t.width * anchor.x, y: at.minY + at.height * anchor.y - t.height * anchor.y)
    return t.offsetBy(dx: r.minX - mine.minX, dy: r.minY - mine.minY)
  }
  fileprivate func follow() {
    guard let seat, !isSource || isLeaving else { return }
    guard let p = matches.places[name], let by = matches.all[p.by], by !== self, !by.isLeaving, by.isSource else { go(seat); return }
    go(matched(seat, inContainer(seat), p.rect))
  }
  private func go(_ r: CGRect, from: CGRect? = nil) {
    if r == target && from == nil { if _ApxAnimator.shared.find(self, 0) == nil { put(r) }; return }
    let was = from ?? target
    target = r
    // On its way out a view has to be moved by this node: nothing below may be placed with an animation any more.
    if let was, from != nil || isLeaving || _ApxAnimator.shared.find(self, 0) != nil {
      animate(0, to: r, from: was, nodeTransaction, keeps: true) { [unowned self] r in context.host.still { self.put(r) } }
    } else { put(r) }
  }
  private func put(_ r: CGRect) { inside.place(r, r.size == seat?.size ? asked : ProposedViewSize(r.size)) }
  /// The layout asks for the content's own size, whatever it is given here.
  override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? { inside.guide(k, d) }
}
