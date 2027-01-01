// What a button is to the kernel: one element with a view around the label's, that can be pressed.
import Foundation

class _ApxPressable: _ApxLeaf<_ApxView> {
  var press: () -> Void = {}
  /// The finger is on it: a ButtonStyle of the app's shows that. It can be lifted after the page has gone, and the host with it: nothing is shown then.
  var isPressed = false { didSet { if isPressed != oldValue && isAlive { show() } } }
  /// Makes the label, with a closure of the app's: again when the finger comes or goes, and when an object that the closure read changes.
  var show: () -> Void = {}
  override func update() { show() }
  func enable(_ on: Bool) {}
  /// Its label, laid out as one: several views stand one below the other.
  func label<L: View>(_ l: L, _ cx: _ApxContext) { only(_ApxRoot(content: l), cx) }
  override func measure(_ p: ProposedViewSize) -> CGSize { alone?.size(p) ?? .zero }
  override func arrange(_ r: CGRect) { super.arrange(r); alone?.place(CGRect(origin: .zero, size: r.size), asked) }
  override var alone: _ApxNode? { children.first?.elements.first }
}
