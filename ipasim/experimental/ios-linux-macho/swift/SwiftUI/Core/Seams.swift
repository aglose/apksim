// Where the parts meet: what one owner calls and another writes. DESIGN.md, sections 4 and 7.
// A requirement of ours stands behind `#if !APX_CLIENT` and has exactly ONE default, in the extension of the protocol itself.
import Foundation

/// What the runner counts of the kernel's work, for the control command `counts`: in the order of APX_COUNTS in runtime/apx.h, where each is explained.
enum _ApxCounted: Int32 { case bodies, measured, placed, turns, preferences }

// MARK: Motion/ gives, everybody uses: `_ApxNode.animate(_:to:from:apply:)` in Motion/Animator.swift for a value that a node draws or lays out by

// MARK: Draw/ gives `_ApxFill`, what a style is at a place, beside its painting (Draw/Paint.swift)

// MARK: Controls/ gives; alerts, menus, bars, swipe actions read it
/// A button, toggle, picker row, submenu or divider as data, read from the nodes that its view made. Such nodes override `action`.
public struct _ApxAction {
  public var title: String, image: AnyObject? = nil, isDestructive = false, isCancel = false, isOn: Bool? = nil, isEnabled = true, stays: Bool? = nil, children: [_ApxAction] = [], run: () -> Void = {}
  /// The children stand in the menu itself: a section, or a picker in a menu.
  public var isInline = false
#if canImport(UIKit)
  /// The children side by side: pictures that one chooses from.
  var isPalette = false
  /// What stands for the image while it is on, where the app says how a chosen one looks.
  var chosenImage: AnyObject? = nil
  /// A submenu's own elements, with the groups that `children` does not tell of.
  var elements: (() -> [AnyObject])? = nil
#endif
}
public protocol _ApxActionNode: _ApxNode { var action: _ApxAction { get } }
public func _apxActions(_ n: _ApxNode) -> [_ApxAction] { if let a = n as? _ApxActionNode { return [a.action] }; return n.children.flatMap(_apxActions) }

// MARK: Lists/ reads rows without making all of them: `_ApxRowSource`, beside ForEach in Structure.swift
/// The node of a scroll view, for what is inside of it. It calls `scrollMoved()` when it has moved, or its container changed its size.
public protocol _ApxScroller: _ApxNode {
  var scrollAxes: Axis.Set { get }
  /// The room for content without what covers it: `containerRelativeFrame`.
  var containerSize: CGSize { get }
  /// What `containerRelativeFrame` counts with: `containerSize`, but where the scroll view is as large as its content the room that it was offered.
  var roomSize: CGSize { get }
}
extension _ApxNode {
  /// The scroll view that this node is in, within its host.
  public final var scroller: (any _ApxScroller)? {
    var n = above
    while let x = n { if let s = x as? any _ApxScroller { return s }; n = x.above }
    return nil
  }
  /// What asked for places in the window, or for the size of the container, looks again.
  public final func scrollMoved() { context.host.windowMoved() }
}

// MARK: App/ and Navigation/: the other trees that an app writes. As with views, the default goes on with `body` (App/Scene.swift)
open class _ApxPartNode {
  public final var context: _ApxContext, children: [_ApxPartNode] = []
  /// Keeps the state of a scene or toolbar item.
  public final let slots: _ApxNode
  public init(_ cx: _ApxContext) { context = cx; slots = _ApxPartState(cx) }
  /// State of the part changed: the owner of the tree makes it again. Set at its root.
  public final var changed: (() -> Void)? { get { (slots as! _ApxPartState).changed } set { (slots as! _ApxPartState).changed = newValue } }
  open func end() { for c in children { c.end() }; slots.end() }
}
private final class _ApxPartState: _ApxNode {
  var changed: (() -> Void)?
  override func update() { changed?() }
}
