// What an app hears of a drag, and which items of a container go together (iOS 26), with a finger that is a call. And the work that scenes do in the
// background, of which the runner tells them. Both need nothing of UIKit's; Transferable items and the long press are for apps/CheckUIRest.
import Foundation
import SwiftUI

private func word(_ s: String) -> Text { Text(verbatim: s) }
nonisolated(unsafe) private var lastDrag: DragSession?, lastDrop: DropSession?
extension View {
  nonisolated fileprivate func saysDrags(_ n: String = "drag") -> some View { onDragSessionUpdated { lastDrag = $0; log.append("\(n) \($0.phase)") } }
  nonisolated fileprivate func saysDrops(_ n: String = "drop") -> some View { onDropSessionUpdated { lastDrop = $0; log.append("\(n) \($0.phase)") } }
  /// A place of 10 by 4 that takes what is dropped.
  nonisolated fileprivate func shelf(isEnabled: Bool = true, later: Bool = false, takes: Bool = true) -> some View {
    frame(width: 10, height: 4)._apxTestDestination(isEnabled: isEnabled, later: later) { i, s in log.append("took \(i.joined(separator: " "))"); return takes }
  }
  nonisolated fileprivate func atTheTop() -> some View { frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }
}
/// The crate is at 0,0, the shelf at 0,1.
private func crate<S: View>(_ shelf: S) -> _ApxTestWindow {
  _ApxTestWindow(VStack(alignment: .leading, spacing: 0) { word("crate")._apxTestDraggable("crate", id: 7).dragConfiguration(DragConfiguration(allowMove: true)).saysDrags(); shelf }.atTheTop())
}
private let onShelf = CGPoint(x: 4, y: 3), nowhere = CGPoint(x: 30, y: 50)

func dragSessions() {
  let w = crate(word("shelf").shelf().dropConfiguration { s in DropConfiguration(operation: s.suggestedOperations.contains(.move) ? .move : .copy) }.saysDrops())
  _ = said()
  guard let d = _ApxTestDrag(w, "crate") else { expect(false, true, "the crate can be dragged"); return }
  expect(said(), ["drag initial", "drag active"])
  expect(lastDrag?.draggedItemIDs(for: Int.self), [7]); expect(lastDrag?.draggedItemIDs(for: String.self), [], "ids of another type"); expect(lastDrag?.draggedItemIndex, 0)
  let id = lastDrag?.id
  d.move(to: onShelf)
  expect(said(), ["drop entering", "drop active", "drag active"])
  expect(lastDrag?.location, onShelf, "in the view of the source, which is at the corner"); expect(lastDrag?.id, id, "one session")
  expect(lastDrop?.location, CGPoint(x: 4, y: 2), "in the destination"); expect(lastDrop?.size, CGSize(width: 10, height: 4)); expect(lastDrop?.itemsCount, 1)
  expect(lastDrop?.localSession?.draggedItemIDs(for: Int.self), [7]); expect(lastDrop?.suggestedOperations, [.copy, .move])
  d.move(to: nowhere); expect(said(), ["drop exiting", "drag active"])
  d.move(to: onShelf); d.drop()
  expect(said(), ["drop entering", "drop active", "drag active", "drop active", "drag active", "drag ending(move)", "took crate", "drop ended(move)", "drag ended(move)", "drop dataTransferCompleted", "drag dataTransferCompleted"])
}

func dragEnds() {
  func end<S: View>(_ shelf: S, at p: CGPoint = onShelf, _ f: (_ApxTestDrag) -> Void = { $0.drop() }) -> [String] {
    let w = crate(shelf.saysDrops()), d = _ApxTestDrag(w, "crate")
    d?.move(to: p); _ = said()
    if let d { f(d) }
    return said().filter { !$0.hasSuffix("active") }
  }
  expect(end(word("shelf").shelf()), ["drag ending(copy)", "took crate", "drop ended(copy)", "drag ended(copy)", "drop dataTransferCompleted", "drag dataTransferCompleted"], "without a choice it is a copy")
  expect(end(word("shelf").shelf(later: true)), ["drag ending(copy)", "drop ended(copy)", "drag ended(copy)", "took crate", "drop dataTransferCompleted", "drag dataTransferCompleted"], "the data comes later")
  expect(end(word("shelf").shelf(takes: false)), ["drag ending(copy)", "took crate", "drop ended(cancel)", "drag ended(cancel)"])
  expect(end(word("shelf").shelf().dropConfiguration { _ in DropConfiguration(operation: .forbidden) }), ["drop exiting", "drag ending(forbidden)", "drag ended(forbidden)"])
  expect(end(word("shelf").shelf(), at: nowhere), ["drag ending(cancel)", "drag ended(cancel)"])
  expect(end(word("shelf").shelf()) { $0.cancel() }, ["drop exiting", "drag ending(cancel)", "drag ended(cancel)"])
  expect(end(word("shelf").shelf(isEnabled: false)), ["drag ending(cancel)", "drag ended(cancel)"])
  expect(end(word("shelf").shelf().disabled(true)), ["drag ending(cancel)", "drag ended(cancel)"])
  expect(_ApxTestDrag(_ApxTestWindow(word("crate")._apxTestDraggable("crate", id: 7).disabled(true)), "crate") == nil, true, "a disabled source")
}

private struct Leaving: View {
  @State var isThere = true
  var body: some View {
    VStack(spacing: 0) {
      Button { isThere = false } label: { word("hide") }
      if isThere { word("crate")._apxTestDraggable("crate", id: 7) }
    }.saysDrags()
  }
}
/// Who listens hears of the closest one, and of all that are beside one another.
func dragListeners() {
  let w = _ApxTestWindow(VStack(alignment: .leading, spacing: 0) {
    word("crate")._apxTestDraggable("crate", id: 7)
    VStack(alignment: .leading, spacing: 0) { word("in").shelf().saysDrops("inner"); word("out").frame(width: 10, height: 4) }._apxTestDestination { i, _ in log.append("outside"); return true }
  }.saysDrops("outer").atTheTop())
  let d = _ApxTestDrag(w, "crate")
  _ = said()
  d?.move(to: onShelf); expect(said(), ["inner entering", "inner active"], "the innermost one, whose listener is not the outer's")
  d?.move(to: CGPoint(x: 4, y: 7)); expect(said(), ["inner exiting", "outer entering", "outer active"])
  d?.drop(); expect(said(), ["outer active", "outside", "outer ended(copy)", "outer dataTransferCompleted"])
  let two = _ApxTestWindow(VStack(alignment: .leading, spacing: 0) { word("crate")._apxTestDraggable("crate", id: 7); word("a").shelf(); word("b").shelf() }.saysDrops().atTheTop())
  let e = _ApxTestDrag(two, "crate")
  e?.move(to: onShelf); let first = lastDrop
  e?.move(to: CGPoint(x: 4, y: 7)); expect(said(), ["drop entering", "drop active", "drop exiting", "drop entering", "drop active"])
  expect(first?.id, lastDrop?.id, "one drag is one session"); expect(lastDrop?.location, CGPoint(x: 4, y: 2), "in the one that it is over")
  e?.cancel(); _ = said()
  // A source that goes away takes its drag with it.
  let gone = _ApxTestWindow(Leaving()), f = _ApxTestDrag(gone, "crate")
  expect(said(), ["drag initial", "drag active"])
  gone.tap("hide"); expect(gone.texts, ["hide"]); expect(said(), ["drag ending(cancel)", "drag ended(cancel)"])
  f?.drop(); expect(said(), [], "once")
}

private struct Fruits: View {
  let picked: [String], none: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(["apple", "pear", "plum"], id: \.self) { word($0).draggable(containerItemID: $0) }
      word("shelf").shelf()
    }
    ._apxTestContainer(String.self) { ids in log.append("asked for \(ids.joined(separator: " "))"); return none ? [] : ids.map { ($0.uppercased(), $0) } }
    .dragContainerSelection(picked)
    .saysDrags()
    .atTheTop()
  }
}
private struct Spaces: View {
  @Namespace var near
  @Namespace var far
  let picksFar: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      word("near").draggable(containerItemID: "near", containerNamespace: near)
      word("far").draggable(containerItemID: "far", containerNamespace: far)
      word("any").draggable(containerItemID: "any")
      word("number").draggable(containerItemID: 5)
      word("own")._apxTestDraggable("own", id: 6, inContainer: true)
    }
    ._apxTestContainer(String.self, in: near) { ids in log.append("near \(ids)"); return ids.map { ($0, $0) } }
    ._apxTestContainer(String.self, in: far) { ids in log.append("far \(ids)"); return ids.map { ($0, $0) } }
    .dragContainerSelection(["far", "any", "near"], containerNamespace: picksFar ? far : near)
  }
}
func dragContainers() {
  var w = _ApxTestWindow(Fruits(picked: ["plum", "apple"], none: false)), d = _ApxTestDrag(w, "apple")
  expect(said(), ["asked for plum apple", "drag initial", "drag active"], "all that are selected, as the app has them")
  expect(lastDrag?.draggedItemIDs(for: String.self), ["plum", "apple"]); expect(lastDrag?.draggedItemIndex, 1)
  d?.move(to: CGPoint(x: 4, y: 5)); d?.drop()
  expect(said().filter { $0.hasPrefix("took") }, ["took PLUM APPLE"])
  d = _ApxTestDrag(w, "pear"); expect(said(), ["asked for pear", "drag initial", "drag active"], "one that is not selected goes alone"); d?.cancel(); _ = said()
  w = _ApxTestWindow(Fruits(picked: [], none: true))
  expect(_ApxTestDrag(w, "pear") == nil, true); expect(said(), ["asked for pear"], "no items, no drag")
  func asks(_ t: String, far: Bool) -> [String] { let d = _ApxTestDrag(_ApxTestWindow(Spaces(picksFar: far)), t); d?.cancel(); return said() + (d == nil ? ["no drag"] : []) }
  expect(asks("near", far: true), ["near [\"near\"]"], "the selection is another container's")
  expect(asks("near", far: false), ["near [\"far\", \"any\", \"near\"]"])
  expect(asks("far", far: true), ["far [\"far\", \"any\", \"near\"]"])
  expect(asks("any", far: true), ["near [\"any\"]"], "the nearest container")
  expect(asks("number", far: true), ["no drag"], "a container of other ids has it not")
  expect(asks("own", far: true), [], "nobody is asked for an item that brings itself")
}

func dragValues() {
  expect("\([.copy, .move] as DropOperation.Set)", "[copy, move]"); expect(([.copy, .forbidden] as DropOperation.Set).contains(.move), false)
  expect("\(DragSession.Phase.ended(.move)) \(DropSession.Phase.exiting)", "ended(move) exiting"); expect(DragSession.Phase.ending(.copy) == .ending(.move), false)
  expect(DropConfiguration(operation: .move).operation, .move)
  // Without a configuration, and with those that let nothing but a copy be made.
  func suggested(_ c: DragConfiguration?) -> DropOperation.Set? {
    let source = word("crate")._apxTestDraggable("crate", id: 7)
    let w = _ApxTestWindow(VStack(alignment: .leading, spacing: 0) { if let c { source.dragConfiguration(c) } else { source }; word("shelf").shelf().saysDrops() }.atTheTop())
    let d = _ApxTestDrag(w, "crate")
    d?.move(to: onShelf); d?.cancel(); _ = said()
    return lastDrop?.suggestedOperations
  }
  expect(suggested(nil), .copy); expect(suggested(DragConfiguration()), .copy); expect(suggested(DragConfiguration(allowMove: false)), .copy)
  expect(suggested(DragConfiguration(operationsWithinApp: .init(allowMove: true), operationsOutsideApp: .init(allowCopy: false))), [.copy, .move])
}

// MARK: Work in the background

/// The actions run on threads of their own.
private final class Jotted: @unchecked Sendable {
  private let lock = NSLock()
  private var lines: [String] = []
  func add(_ s: String) { lock.lock(); lines.append(s); lock.unlock() }
  var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
  func take() -> [String] { lock.lock(); defer { lines = []; lock.unlock() }; return lines.sorted() }
}
private let jotted = Jotted()
private struct Working: Scene {
  var body: some Scene {
    WindowGroup(id: "main") { word("window") }
      .backgroundTask(.appRefresh("news")) { jotted.add("news") }
      .backgroundTask(.urlSession) { jotted.add("any \($0)") }
      .backgroundTask(.urlSession(matching: { $0.hasPrefix("b") })) { n in jotted.add("b \(n)") }
      .backgroundTask(.urlSession("a1")) { jotted.add("a1") }
      .backgroundTask(.processingTask("long")) { do { try await Task.sleep(nanoseconds: 60_000_000_000); jotted.add("slept") } catch { jotted.add("cancelled") } }
  }
}
func backgroundTasks() {
  let s = _ApxTestScene(Working())
  expect(s.windows, 1, "the window is still found in it")
  expect(s.background("result"), "none")
  expect(s.background("refresh news"), "started"); expect(s.background("result"), "running"); expect(s.background("refresh news"), "error: another background task is running")
  wait(s.window, "the refresh") { s.background("result") == "done" }; expect(jotted.take(), ["news"])
  expect(s.background("processing news"), "error: no scene has a background task processing news", "the same name, but another kind")
  expect(s.background("urlsession b7"), "started"); wait(s.window, "the session") { s.background("result") == "done" }; expect(jotted.take(), ["any b7", "b b7"], "every action that matches")
  expect(s.background("urlsession a1"), "started"); wait(s.window, "the session") { s.background("result") == "done" }; expect(jotted.take(), ["a1", "any a1"])
  expect(s.background("processing long 0.05"), "started"); wait(s.window, "the time is up") { s.background("result") == "expired" }
  wait(s.window, "the action is told") { !jotted.all.isEmpty }; expect(jotted.take(), ["cancelled"]); s.window.turn(); expect(s.background("result"), "expired", "that it returned then changes nothing")
  for bad in ["", "refresh", "sleep news", "refresh news soon", "refresh news -1", "refresh news 5 6"] { expect(s.background(bad).hasPrefix("error: background refresh|"), true, bad) }
}

let dragTests: [(String, () -> Void)] = [("drag sessions", dragSessions), ("drag ends", dragEnds), ("drag listeners", dragListeners), ("drag containers", dragContainers), ("drag values", dragValues), ("background tasks", backgroundTasks)]
