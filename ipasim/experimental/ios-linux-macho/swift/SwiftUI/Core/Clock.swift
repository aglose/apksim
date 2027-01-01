// The nodes that show the time. Each waits for its next moment with a timer; when somebody sets the clock, to a time before that or long after
// it, they look anew.
import Foundation

protocol _ApxTellsTime: _ApxNode { func clockWasSet() }
enum _ApxClock {
  nonisolated(unsafe) private static var nodes: [ObjectIdentifier: () -> _ApxTellsTime?] = [:]
  nonisolated(unsafe) private static var observer: NSObjectProtocol?
  static func watch(_ n: _ApxTellsTime) {
    if observer == nil {
      observer = NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: nil) { _ in if _apxIsMain() { wasSet() } }
    }
    nodes[ObjectIdentifier(n)] = { [weak n] in n }
  }
  static func forget(_ n: _ApxTellsTime) { nodes[ObjectIdentifier(n)] = nil }
  private static func wasSet() {
    nodes = nodes.filter { $0.value() != nil }
    for n in nodes.values.compactMap({ $0() }) where n.isAlive { n.clockWasSet() }
  }
}
