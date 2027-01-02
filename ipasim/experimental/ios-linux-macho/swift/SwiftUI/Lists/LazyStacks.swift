// LazyVStack, LazyHStack, LazyVGrid and LazyHGrid, on the container of Lazy.swift.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct PinnedScrollableViews: OptionSet, Sendable {
  public let rawValue: UInt32
  public init(rawValue: UInt32) { self.rawValue = rawValue }
  public static let sectionHeaders = PinnedScrollableViews(rawValue: 1)
  public static let sectionFooters = PinnedScrollableViews(rawValue: 2)
}
public struct GridItem: Equatable, Sendable {
  public enum Size: Equatable, Sendable { case fixed(CGFloat), flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity), adaptive(minimum: CGFloat, maximum: CGFloat = .infinity) }
  public var size: Size
  public var spacing: CGFloat?
  public var alignment: Alignment?
  public init(_ size: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) { self.size = size; self.spacing = spacing; self.alignment = alignment }
}

/// UNDOCUMENTED but for what each kind means: the room without the spacings goes to the fixed ones first, and to each of the others an equal
/// share of what is left when its turn comes, within its limits. An adaptive one fills its share with as many as fit.
func _apxTracks(_ items: [GridItem], _ w: CGFloat, _ align: HorizontalAlignment?) -> [_ApxTrack] {
  let gaps = items.dropLast().map { $0.spacing ?? 8 }
  var rest = w - gaps.reduce(0, +), left = 0
  for i in items { if case .fixed(let f) = i.size { rest -= f } else { left += 1 } }
  var out: [_ApxTrack] = [], at: CGFloat = 0
  for (n, i) in items.enumerated() {
    switch i.size {
    case .fixed(let f): out.append(_ApxTrack(at: at, width: max(0, f), alignment: i.alignment)); at += f
    case .flexible(let low, let high):
      let share = max(low, min(high, max(0, rest / CGFloat(left))))
      out.append(_ApxTrack(at: at, width: share, alignment: i.alignment)); at += share; rest -= share; left -= 1
    case .adaptive(let low, let high):
      let share = max(0, rest / CGFloat(left)), gap = i.spacing ?? 8
      let count = max(1, ((share + gap) / (max(low, 1) + gap)).rounded(.down)), each = max(min(low, share), min(high, (share - gap * (count - 1)) / count))
      for k in 0 ..< Int(count) { out.append(_ApxTrack(at: at, width: each, alignment: i.alignment)); at += each + (k < Int(count) - 1 ? gap : 0) }
      rest -= each * count + gap * (count - 1); left -= 1
    }
    if n < gaps.count { at += gaps[n] }
  }
  // Tracks that do not fill the width stand in it as the grid's alignment says.
  if let align, at < w - 0.01 {
    let own = ViewDimensions(node: nil, size: CGSize(width: w, height: 0)), all = ViewDimensions(node: nil, size: CGSize(width: at, height: 0))
    let by = own[align] - all[align]
    for k in out.indices { out[k].at += by }
  }
  return out
}

func _apxLazy<C: View>(_ l: _ApxLazyLook, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
  let n = old as? _ApxRowsNode ?? _ApxRowsNode(l, cx)
  if !_apxSame(n.look, l) || n.context.environment.layoutDirection != cx.environment.layoutDirection { n.look = l; n.sizeChanged() }
  n.take(c, cx); return n
}

public struct LazyVStack<Content: View>: View {
  public typealias Body = Never
  let alignment: HorizontalAlignment, spacing: CGFloat?, pinned: PinnedScrollableViews, content: Content
  public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Content) {
    self.alignment = alignment; self.spacing = spacing; pinned = pinnedViews; self.content = content()
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _apxLazy(_ApxLazyLook(horizontal: v.alignment, spacing: v.spacing ?? 8, pinned: v.pinned), v.content, old, cx) }
}
public struct LazyHStack<Content: View>: View {
  public typealias Body = Never
  let alignment: VerticalAlignment, spacing: CGFloat?, pinned: PinnedScrollableViews, content: Content
  public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Content) {
    self.alignment = alignment; self.spacing = spacing; pinned = pinnedViews; self.content = content()
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _apxLazy(_ApxLazyLook(vertical: false, across: v.alignment, spacing: v.spacing ?? 8, pinned: v.pinned), v.content, old, cx) }
}
public struct LazyVGrid<Content: View>: View {
  public typealias Body = Never
  let columns: [GridItem], alignment: HorizontalAlignment, spacing: CGFloat?, pinned: PinnedScrollableViews, content: Content
  public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Content) {
    self.columns = columns; self.alignment = alignment; self.spacing = spacing; pinned = pinnedViews; self.content = content()
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _apxLazy(_ApxLazyLook(horizontal: v.alignment, spacing: v.spacing ?? 8, pinned: v.pinned, items: v.columns.isEmpty ? [GridItem()] : v.columns), v.content, old, cx)
  }
}
public struct LazyHGrid<Content: View>: View {
  public typealias Body = Never
  let rows: [GridItem], alignment: VerticalAlignment, spacing: CGFloat?, pinned: PinnedScrollableViews, content: Content
  public init(rows: [GridItem], alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = .init(), @ViewBuilder content: () -> Content) {
    self.rows = rows; self.alignment = alignment; self.spacing = spacing; pinned = pinnedViews; self.content = content()
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _apxLazy(_ApxLazyLook(vertical: false, across: v.alignment, spacing: v.spacing ?? 8, pinned: v.pinned, items: v.rows.isEmpty ? [GridItem()] : v.rows), v.content, old, cx)
  }
}
