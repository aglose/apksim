// What the Swift sides of ObjectiveC, Dispatch, CoreGraphics, os, Foundation and UIKit do that needs no touch.
import Accessibility
import UIKit
import UniformTypeIdentifiers
import os

@MainActor var passed = 0
@MainActor var failed = 0
@MainActor func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
  if got == want { passed += 1 } else { failed += 1; Swift.print("FAIL Assertions.swift:\(line): got \(got), not \(want)") }
}

final class AssertionsController: UIViewController {
  private let label = UILabel()
  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    view.stack(label)
    setvbuf(stdout, nil, _IOLBF, 0)  // check.py reads what is printed while the app runs
    Task { @MainActor in
      objects()
      geometry()
      observing()
      bridged()
      unavailable()
      errors()
      values()
      await queues()
      await isolation()
      await views()
      if #available(iOS 18.0, *) { await metrics() }
      await announcements()
      pointers(self)
      arrangements(self)
      if #available(iOS 17.0, *) { traits(self) }
      label.text = "\(passed) passed, \(failed) failed"
      Swift.print(label.text!)
    }
  }
}

// ---- ObjectiveC ----
class Level: NSObject {
  @objc dynamic var value = 0
  var name = "level"
  func doubled(_ by: Int) -> Int { value * 2 + by }  // through the class's own table of methods
  func title() -> String { name + "!" }
}
final class SubLevel: Level { override func doubled(_ by: Int) -> Int { super.doubled(by) * 10 } }
class Boxed<T>: NSObject {
  @objc dynamic var value = 0
  var item: T
  init(_ item: T) { self.item = item }
  func get() -> T { item }
}
@objc protocol Greeting { func greet(_ name: String) -> String; @objc optional func leave() -> String }
final class Polite: NSObject, Greeting { func greet(_ name: String) -> String { "Good day, \(name)" } }
@inline(never) func hide<T>(_ x: T) -> T { x }

@MainActor func objects() {
  let selector = #selector(getter: UIView.isHidden)
  let round = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 50))
  round.cornerConfiguration = .corners(radius: 12.0)
  expect(round.effectiveRadius(corner: .topLeft), 12)
  expect(round.cornerConfiguration == .corners(radius: .fixed(12)), true)
  round.cornerConfiguration = .capsule()
  expect(round.effectiveRadius(corner: .allCorners), 25)
  round.cornerConfiguration = .uniformBottomRadius(5, topLeftRadius: .containerConcentric(minimum: 3))
  expect([.topLeft, .topRight, .bottomLeft, .bottomRight].map { round.effectiveRadius(corner: $0) }, [3, 0, 5, 5])
  expect("\(selector)", "isHidden")
  expect(selector == Selector(("isHidden")), true)
  expect(Set([Level(), Level()]).count, 2)
  let greeting: any Greeting = Polite()
  expect(greeting.greet("Ada"), "Good day, Ada")
  expect(greeting.leave?(), nil)
  expect((greeting as AnyObject).responds(to: #selector(Greeting.greet(_:))), true)
  var stop: ObjCBool = false
  (["a", "b", "c"] as NSArray).enumerateObjects { _, i, s in if i == 1 { s.pointee = true } }
  stop = true
  expect(stop.boolValue, true)
  expect(NSStringFromClass(SubLevel.self), "CheckSwiftUIKit.SubLevel")
  expect(NSClassFromString("CheckSwiftUIKit.SubLevel") == SubLevel.self, true)
  autoreleasepool { expect((NSString("x") as String) + "y", "xy") }
  for _ in 0..<50 { logger.debug("many") }  // each use takes and leaves a reference to the log
  expect(logger.logObject.isEnabled(type: .error), true)
  expect(OSLog.disabled.isEnabled(type: .fault), false)
  expect(Logger(.disabled).logObject === OSLog.disabled, true)
}

/// The object is of another class while it is observed: Swift must find its own methods and fields all the same.
@MainActor func observing() {
  let level: Level = hide(SubLevel())
  var seen: [Int] = []
  let token = level.observe(\.value, options: [.old, .new]) { _, change in seen.append((change.oldValue ?? -1) * 100 + (change.newValue ?? -1)) }
  level.value = 3
  level.value = 4
  expect(seen, [3, 304])
  expect(level.doubled(1), 90)
  expect(level.title(), "level!")
  expect(type(of: level) == SubLevel.self, true)
  expect("\(type(of: level))", "SubLevel")
  expect(level is SubLevel, true)
  token.invalidate()
  level.value = 5
  expect(seen.count, 2)
  expect(level.doubled(0), 100)

  let boxed = hide(Boxed("text"))
  let other = boxed.observe(\.value) { _, _ in seen.append(-7) }
  boxed.value = 1
  expect(seen.last, -7)
  expect(boxed.get(), "text")
  boxed.item = "new"
  expect(boxed.item, "new")
  other.invalidate()

  final class Pane: UIScrollView { var moves = 0; func note() { moves += 1 } }
  let pane = hide(Pane(frame: CGRect(x: 0, y: 0, width: 10, height: 10)))
  let offset = pane.observe(\.contentOffset, options: .new) { pane, change in pane.note(); expect(change.newValue?.y, 12) }
  pane.contentOffset = CGPoint(x: 0, y: 12)
  expect(pane.moves, 1)
  offset.invalidate()
}

/// The values that stand for UIKit's objects, as Objective-C code gives and takes them.
@MainActor func bridged() {
  expect([Int64(INT32_MIN), INT64_MIN, INT64_MAX, Int64(UINT32_MAX)], [Int64(Int32.min), .min, .max, Int64(UInt32.max)])
  expect(SIZE_MAX, .max)
  expect((NSDictionary() as Any as? [String: Any])?.count, 0)
  expect((NSDictionary() as! [String: Int]).count, 0)
  let empties = try? JSONSerialization.jsonObject(with: Data(#"{"a":{},"b":[]}"#.utf8)) as? [String: Any]
  expect((empties?["a"] as? [String: Any])?.isEmpty, true)
  expect((empties?["b"] as? [Any])?.isEmpty, true)
  for set in [CharacterSet(charactersIn: "abc").inverted, .illegalCharacters, .letters] { expect(CharacterSet(bitmapRepresentation: set.bitmapRepresentation) == set, true) }
  class Payload: NSData, @unchecked Sendable {
    init?(text: String) { super.init(base64Encoded: text, options: []) }
    required init?(coder: NSCoder) { super.init(coder: coder) }
  }
  expect(Payload(text: "\n\n!") == nil, true)
  var snapshot = NSDiffableDataSourceSnapshot<String, Int>()
  snapshot.appendSections(["one", "two"])
  snapshot.appendItems([1, 2], toSection: "one")
  let reference = snapshot as NSDiffableDataSourceSnapshotReference
  snapshot.appendItems([3], toSection: "two")
  expect(reference.numberOfItems, 2)
  expect((reference as NSDiffableDataSourceSnapshot<String, Int>).itemIdentifiers(inSection: "one"), [1, 2])
  expect((hide(reference) as AnyObject as? NSDiffableDataSourceSnapshot<String, Int>)?.sectionIdentifiers, ["one", "two"])
  expect(hide(reference) as AnyObject as? NSDiffableDataSourceSnapshot<Int, Int> == nil, true)

  var state = UICellConfigurationState(traitCollection: .current)
  var fill = UIBackgroundConfiguration.listPlainCell()
  let resting = fill.backgroundColor
  state.isSelected = true
  expect(fill.updated(for: state).backgroundColor, .systemGray4)
  state.isSelected = false
  expect(fill.updated(for: state).backgroundColor, resting)
  fill.backgroundColor = .red
  state.isHighlighted = true
  expect(fill.updated(for: state).backgroundColor, .red)
}

/// A screen without content, and what Xcode writes for an asset catalog.
@MainActor func unavailable() {
  final class Results: UIViewController {
    var sought: String??
    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) { sought = .some(state.searchText) }
  }
  let screen = Results()
  screen.view.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
  var empty = UIContentUnavailableConfiguration.empty()
  let before = empty
  empty.image = UIImage(systemName: "star")
  empty.text = "Nothing here"
  empty.secondaryText = "Add something first."
  empty.textProperties.numberOfLines = 2
  empty.button.title = "Add"
  var added = 0
  empty.buttonProperties.primaryAction = UIAction { _ in added += 1 }
  expect(before.text, nil)
  expect(empty.textProperties.numberOfLines, 2)
  expect(empty == before, false)
  screen.contentUnavailableConfiguration = empty
  screen.view.layoutIfNeeded()
  let shown = screen.view.subviews.compactMap { $0 as? UIContentUnavailableView }
  expect(shown.count, 1)
  expect(shown.first?.bounds.size, CGSize(width: 300, height: 600))
  func all<T: UIView>(_ type: T.Type, in view: UIView) -> [T] { (view is T ? [view as! T] : []) + view.subviews.flatMap { all(type, in: $0) } }
  let labels = all(UILabel.self, in: screen.view).compactMap(\.text)
  expect(labels, ["Nothing here", "Add something first.", "Add"])
  let first = all(UILabel.self, in: screen.view)[0]
  expect(abs(first.convert(CGPoint(x: first.bounds.midX, y: 0), to: screen.view).x - 150) < 1, true)
  all(UIButton.self, in: screen.view).first?.sendActions(for: .primaryActionTriggered)
  expect(added, 1)
  expect((screen.contentUnavailableConfiguration as? UIContentUnavailableConfiguration)?.text, "Nothing here")
  var state = screen.contentUnavailableConfigurationState
  state.searchText = "abc"
  expect(UIContentUnavailableConfiguration.search().updated(for: state).text, "No Results for “abc”")
  screen.updateContentUnavailableConfiguration(using: state)
  expect(screen.sought, .some("abc"))
  screen.contentUnavailableConfiguration = nil
  expect(all(UIContentUnavailableView.self, in: screen.view).count, 0)

  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Assets.bundle")
  try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let dot = UIGraphicsImageRenderer(size: CGSize(width: 5, height: 7)).image { UIColor.red.setFill(); $0.fill($0.format.bounds) }
  try! dot.pngData()!.write(to: folder.appendingPathComponent("dot@\(Int(dot.scale))x.png"))
  let resource = ImageResource(name: "dot", bundle: Bundle(path: folder.path)!)
  expect(UIImage(resource: resource).size, CGSize(width: 5, height: 7))
  expect(resource == ImageResource(name: "other", bundle: .main), false)

  var refused: Error?
  UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest()) { refused = $0 }
  expect((refused as NSError?)?.domain, "UISceneErrorDomain")
}

@MainActor func errors() {
  enum Login: Error { case wrong, locked(minutes: Int) }
  struct Shown: LocalizedError { var errorDescription: String? { "Shown to you" }; var recoverySuggestion: String? { "Try" } }
  expect((Login.locked(minutes: 3) as Error).localizedDescription.hasPrefix("The operation couldn’t be completed. ("), true)
  expect((Shown() as Error).localizedDescription, "Shown to you")
  let bridged = Shown() as NSError
  expect(bridged.localizedDescription, "Shown to you")
  expect(bridged.localizedRecoverySuggestion, "Try")
  expect((Login.wrong as NSError).localizedFailureReason, nil)
  expect((Login.wrong as NSError).code, 1)  // cases with values are counted first
  expect(bridged as Error is Shown, true)
  do { _ = try Data(contentsOf: URL(fileURLWithPath: "/no/such")) } catch let e as CocoaError {
    expect(e.code, .fileReadNoSuchFile)
    expect(e.localizedDescription.isEmpty, false)
  } catch { expect("\(error)", "a CocoaError") }
  do { _ = try FileManager.default.contentsOfDirectory(atPath: "/no/such") } catch { expect((error as NSError).domain, NSCocoaErrorDomain) }
  do { try hide { throw URLError(.timedOut) }() } catch { expect((error as? URLError)?.code, .timedOut) }
  expect((POSIXError(.ENOENT) as NSError).domain, NSPOSIXErrorDomain)
}

// ---- CoreGraphics, UIKit's values ----
@MainActor func geometry() {
  let r = CGRect(x: 1, y: 2, width: 30, height: 40)
  expect(r.insetBy(dx: 5, dy: 5), CGRect(x: 6, y: 7, width: 20, height: 30))
  expect(r.maxX + CGFloat(2) * r.width / 3, 51)
  expect("\(r)", "(1.0, 2.0, 30.0, 40.0)")
  expect(r.applying(CGAffineTransform(translationX: 1, y: 1).scaledBy(x: 2, y: 2)).origin, CGPoint(x: 3, y: 5))
  expect(CGFloat(0.1 + 0.2).rounded(.up), 1)
  expect([CGPoint.zero, CGPoint(x: 1, y: 1)].contains(.zero), true)
  expect(UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4) == UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4), true)
  let (slice, rest) = r.divided(atDistance: 10, from: .minYEdge)
  expect(slice.height + rest.height, 40)
  let decoded = try? JSONDecoder().decode(CGRect.self, from: JSONEncoder().encode(r))
  expect(decoded, r)
  let path = CGMutablePath()
  path.move(to: .zero)
  path.addLine(to: CGPoint(x: 10, y: 20))
  expect(path.boundingBox.size, CGSize(width: 10, height: 20))
  let picture = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
    UIColor.red.setFill()
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
  }
  expect(picture.size, CGSize(width: 8, height: 8))
  expect(picture.pngData()?.isEmpty, false)
}

@MainActor func values() {
  let text = NSMutableAttributedString(string: "Swift", attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.label])
  text.addAttribute(.kern, value: 2, range: NSRange(location: 0, length: 2))
  expect(text.attribute(.kern, at: 1, effectiveRange: nil) as? Int, 2)
  var styled = AttributedString("Swift")
  styled.font = UIFont.systemFont(ofSize: 12)
  styled.foregroundColor = UIColor.red
  styled.underlineStyle = .single
  styled[styled.range(of: "if")!].uiKit.kern = 2
  let drawn = NSAttributedString(styled)
  expect(drawn.attribute(.font, at: 0, effectiveRange: nil) as? UIFont, UIFont.systemFont(ofSize: 12))
  expect(drawn.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 1)
  expect(drawn.attribute(.kern, at: 2, effectiveRange: nil) as? CGFloat, 2)
  expect(drawn.attribute(.kern, at: 4, effectiveRange: nil) == nil, true)
  expect(AttributedString(drawn), styled)
  expect((try? AttributedString(drawn, including: \.uiKit))?.runs.count, 3)
  expect((try? AttributedString(drawn, including: \.foundation))?.runs.count, 1)
  expect(AttributeContainer([.foregroundColor: UIColor.blue]).foregroundColor as UIColor?, UIColor.blue)
  let range = Range(NSRange(location: 1, length: 2), in: "a😀b")!
  expect("a😀b"[range], "😀")
  expect(UTType(filenameExtension: "png"), .png)
  expect(UTType.png.conforms(to: .image), true)
  expect(UTType.jpeg.preferredMIMEType, "image/jpeg")
  let defaults = UserDefaults.standard
  defaults.set(["a": [1, 2]], forKey: "nested")
  expect(defaults.dictionary(forKey: "nested") as? [String: [Int]], ["a": [1, 2]])
  expect(IndexPath(row: 2, section: 1).section, 1)
  var rows = IndexSet([1, 2, 3, 7])
  expect(rows.rangeView.map { $0.lowerBound * 10 + $0.count }, [13, 71])
  rows.insert(integersIn: 5..<7)
  expect(Array(rows), [1, 2, 3, 5, 6, 7])
  expect(rows.rangeView(of: 2...5).map(\.count), [2, 1])
  expect(rows.integerGreaterThan(3), 5)
  expect(rows.contains(4), false)
  expect((rows as NSIndexSet).count, 6)
  let names = NSSet(array: ["b", "a", "c"]) as! Set<String>  // goes on as the NSSet that it is
  expect(names.sorted(), ["a", "b", "c"])
  let views = hide(NSSet(array: [UIView(), UIView()])) as! Set<UIView>
  expect(views.first != nil, true)
  expect(Array(views).count, 2)
  expect(views.contains(views.first!), true)
  let table = hide(NSDictionary(dictionary: ["k": 1, "l": 2])) as! [String: Int]
  expect(table.values.sorted(), [1, 2])
  expect(table.filter { $0.key == "l" }.first?.value, 2)
  let info: [AnyHashable: Any] = Notification(name: .init("n"), object: nil, userInfo: ["k": CGSize(width: 1, height: 2)]).userInfo!
  expect(info["k"] as? CGSize, CGSize(width: 1, height: 2))
  let archived = try! NSKeyedArchiver.archivedData(withRootObject: ["x": UIColor.red] as NSDictionary, requiringSecureCoding: false)
  expect(archived.isEmpty, false)
  var content = UIListContentConfiguration.cell()
  let same = content
  content.text = "changed"  // a value: the copy keeps what it had
  expect(same.text, nil)
  expect(content == same, false)
  let configuration = UIButton.Configuration.tinted()
  var changed = configuration
  changed.title = "T"
  expect(configuration.title, nil)
  expect(changed.title, "T")
  let lock = OSAllocatedUnfairLock(initialState: 0)
  DispatchQueue.concurrentPerform(iterations: 50) { _ in lock.withLock { $0 += 1 } }
  expect(lock.withLock { $0 }, 50)
}

// ---- Dispatch ----
@MainActor func queues() async {
  let serial = DispatchQueue(label: "serial"), both = DispatchQueue(label: "both", qos: .utility, attributes: .concurrent)
  expect(serial.label, "serial")
  expect(serial.sync { 6 * 7 }, 42)
  expect(both.sync(flags: .barrier) { "barrier" }, "barrier")
  nonisolated(unsafe) var order: [Int] = []
  for i in 0..<5 { serial.async { order.append(i) } }
  serial.sync {}
  expect(order, [0, 1, 2, 3, 4])
  expect((DispatchQueue.main as Any) is DispatchQueue, true)
  expect((serial as AnyObject) is DispatchObject, true)
  await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
    DispatchQueue.main.async { expect(Thread.isMainThread, true); done.resume() }
  }
  let group = DispatchGroup()
  nonisolated(unsafe) var sum = 0
  for i in 1...10 { serial.async(group: group) { sum += i } }
  await withCheckedContinuation { done in group.notify(queue: .main) { done.resume() } }
  expect(sum, 55)
  let cancelled = DispatchWorkItem { sum = -1 }
  cancelled.cancel()
  serial.async(execute: cancelled)
  serial.sync {}
  expect(sum, 55)
  expect(cancelled.isCancelled, true)
  let timer = DispatchSource.makeTimerSource(queue: .main)
  nonisolated(unsafe) var ticks = 0
  await withCheckedContinuation { done in
    timer.schedule(deadline: .now() + .milliseconds(5), repeating: .milliseconds(5))
    timer.setEventHandler { ticks += 1; if ticks == 3 { timer.cancel(); done.resume() } }
    timer.resume()
  }
  expect(ticks, 3)
  let start = DispatchTime.now()
  await withCheckedContinuation { done in serial.asyncAfter(deadline: start + 0.03) { done.resume() } }
  expect(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds >= 30_000_000, true)
  let gate = DispatchSemaphore(value: 0)
  expect(gate.wait(timeout: .now() + 0.01), .timedOut)
  gate.signal()
  expect(gate.wait(timeout: .now()), .success)
  let key = DispatchSpecificKey<String>()
  serial.setSpecific(key: key, value: "here")
  expect(serial.sync { DispatchQueue.getSpecific(key: key) }, "here")
  var data = DispatchData.empty
  [UInt8]([1, 2, 3]).withUnsafeBytes { data.append($0) }
  expect(Array(data), [1, 2, 3])
}

// ---- Actors ----
@MainActor final class Model { var items: [Int] = [] ; nonisolated init() {} }
actor Store { private var n = 0; func next() -> Int { n += 1; return n } }

@MainActor func isolation() async {
  let model = Model(), store = Store()
  await Task.detached {
    let n = await store.next()
    let off = pthread_main_np() == 0
    await MainActor.run { expect(off, true); expect(Thread.isMainThread, true); model.items.append(n) }
  }.value
  expect(model.items, [1])
  let stream = AsyncStream<Int> { c in
    DispatchQueue.global().async { for i in 0..<3 { c.yield(i) }; c.finish() }
  }
  var got: [Int] = []
  for await i in stream { got.append(i) }
  expect(got, [0, 1, 2])
  let name = Notification.Name("CheckNote")
  async let first = { () async -> String? in
    for await note in NotificationCenter.default.notifications(named: name) { return note.userInfo?["v"] as? String }
    return nil
  }()
  try? await Task.sleep(nanoseconds: 20_000_000)
  NotificationCenter.default.post(name: name, object: nil, userInfo: ["v": "sent"])
  let sent = await first
  expect(sent, "sent")
}

// ---- Views ----
@MainActor func views() async {
  let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
  await withCheckedContinuation { done in
    UIView.animate(withDuration: 0.05, animations: { view.alpha = 0.5 }, completion: { _ in done.resume() })
  }
  expect(view.alpha, 0.5)
  expect(view.traitCollection.userInterfaceStyle == .dark, false)
  let color = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
  expect(color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)) == UIColor.white, true)
  let control = UISegmentedControl(items: ["a", "b"])
  var chosen = -1
  control.addAction(UIAction { chosen = ($0.sender as! UISegmentedControl).selectedSegmentIndex }, for: .valueChanged)
  control.selectedSegmentIndex = 1
  control.sendActions(for: .valueChanged)
  expect(chosen, 1)
  let menu = UIMenu(title: "M", options: .displayInline, children: [UIAction(title: "x", state: .on) { _ in }, UIMenu(title: "Sub")])
  expect(menu.children.map(\.title), ["x", "Sub"])
  expect((menu.children[0] as? UIAction)?.state, .on)
  let picker = UIDatePicker()
  picker.date = Date(timeIntervalSince1970: 86_400)
  expect(picker.date.timeIntervalSince1970, 86_400)
}

// ---- Traits ----
private struct Flavor: Equatable { var name: String }
@available(iOS 17.0, *) private struct FlavorTrait: UITraitDefinition {
  static let defaultValue = Flavor(name: "plain")
  static let affectsColorAppearance = true
}
@available(iOS 17.0, *) private struct DenseTrait: UITraitDefinition { static let defaultValue = false }
@available(iOS 17.0, *) private struct WidthTrait: UITraitDefinition { static let defaultValue: CGFloat? = nil }
private enum Mood: String { case calm, loud }
@available(iOS 17.0, *) private struct MoodTrait: UITraitDefinition { static let defaultValue = Mood.calm }
@available(iOS 17.0, *) extension UIMutableTraits {
  fileprivate var flavor: Flavor { get { self[FlavorTrait.self] } set { self[FlavorTrait.self] = newValue } }
}
private final class Listener: UIView {
  var heard = 0
  @objc func changed() { heard += 1 }
  @objc func changed(_ view: UIView, before: UITraitCollection) { heard += view === self ? 10 : 0 }
}
@available(iOS 17.0, *) @MainActor func traits(_ controller: UIViewController) {
  let none = UITraitCollection()
  expect(none[FlavorTrait.self], Flavor(name: "plain"))
  let some = none.modifyingTraits {
    $0.flavor = Flavor(name: "mint")
    $0[DenseTrait.self] = true
    $0[WidthTrait.self] = 12
    $0[MoodTrait.self] = .loud
    $0.userInterfaceStyle = .dark
    $0.typesettingLanguage = Locale.Language(identifier: "th")
  }
  expect(some[FlavorTrait.self].name, "mint")
  expect(some[DenseTrait.self], true)
  expect(some[WidthTrait.self], 12)
  expect(some.replacing(WidthTrait.self, value: nil)[WidthTrait.self], nil)
  expect(some[MoodTrait.self], .loud)
  expect(some.userInterfaceStyle, .dark)
  expect(some[UITraitUserInterfaceStyle.self], .dark)
  expect(some.typesettingLanguage?.languageCode?.identifier, "th")
  expect(some == none.modifyingTraits { $0[DenseTrait.self] = true }, false)
  expect(UITraitCollection(FlavorTrait.self, value: Flavor(name: "a")) == UITraitCollection { $0.flavor = Flavor(name: "a") }, true)
  expect(UITraitCollection(FlavorTrait.self, value: Flavor(name: "a")).hasDifferentColorAppearance(comparedTo: none), true)
  expect(UITraitCollection(DenseTrait.self, value: true).hasDifferentColorAppearance(comparedTo: none), false)
  let changed = UITraitCollection { $0.flavor = Flavor(name: "a"); $0.userInterfaceStyle = .dark }.changedTraits(from: none)
  expect(Set(changed.map { ObjectIdentifier($0) }), [ObjectIdentifier(FlavorTrait.self), ObjectIdentifier(UITraitUserInterfaceStyle.self)])
  expect(FlavorTrait.name, "FlavorTrait")
  expect(UITraitCollection.systemTraitsAffectingColorAppearance.contains { $0 == UITraitUserInterfaceStyle.self }, true)

  let view = Listener()
  controller.view.addSubview(view)
  var flavors: [String] = [], styles = 0, pages = 0
  let one = view.registerForTraitChanges([FlavorTrait.self]) { (v: Listener, before: UITraitCollection) in
    flavors.append("\(before[FlavorTrait.self].name)>\(v.traitCollection[FlavorTrait.self].name)")
  }
  view.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (_: Listener, _) in styles += 1 }
  view.registerForTraitChanges([FlavorTrait.self], action: #selector(Listener.changed as (Listener) -> () -> Void))
  view.registerForTraitChanges([FlavorTrait.self, DenseTrait.self], target: view, action: #selector(Listener.changed(_:before:)))
  controller.registerForTraitChanges([DenseTrait.self]) { (_: UIViewController, _) in pages += 1 }
  controller.traitOverrides[FlavorTrait.self] = Flavor(name: "lime")
  controller.traitOverrides[DenseTrait.self] = true
  expect(flavors, ["plain>lime"])
  expect([view.heard, styles, pages], [21, 0, 1])
  expect(controller.traitOverrides.contains(DenseTrait.self), true)
  controller.traitOverrides.remove(DenseTrait.self)
  expect(controller.traitOverrides.contains(DenseTrait.self), false)
  expect(view.traitCollection[DenseTrait.self], false)
  view.unregisterForTraitChanges(one)
  view.traitOverrides.flavor = Flavor(name: "own")
  expect(flavors.count, 1)
  expect(controller.view.traitCollection[FlavorTrait.self].name, "lime")
  controller.view.window?.windowScene?.traitOverrides.userInterfaceStyle = .dark
  expect([styles, view.traitCollection.userInterfaceStyle.rawValue], [1, 2])
  controller.view.window?.windowScene?.traitOverrides.remove(UITraitUserInterfaceStyle.self)
  let observable: any UITraitChangeObservable = view
  observable.registerForTraitChanges([MoodTrait.self], action: #selector(Listener.changed as (Listener) -> () -> Void))
  let before = view.heard
  view.traitOverrides[MoodTrait.self] = .loud
  view.updateTraitsIfNeeded()
  expect(view.heard, before + 1)
  controller.traitOverrides.remove(FlavorTrait.self)
  view.removeFromSuperview()
}

@MainActor func announcements() async {
  guard #available(iOS 17.0, *) else { return }
  var said: [String] = []
  let seen = NotificationCenter.default.addObserver(forName: UIAccessibility.announcementDidFinishNotification, object: nil, queue: nil) {
    if let text = $0.userInfo?[UIAccessibility.announcementStringValueUserInfoKey] as? String { said.append(text) }
  }
  AccessibilityNotification.Announcement("one").post()
  var two = AttributedString("two")
  two.accessibilitySpeechAnnouncementPriority = .high
  two.accessibilitySpeechSpellsOutCharacters = true
  AccessibilityNotification.Announcement(two).post()
  let spoken = try? NSAttributedString(two, including: \.accessibility)
  expect(spoken?.attribute(.accessibilitySpeechAnnouncementPriority, at: 0, effectiveRange: nil) as? String, UIAccessibilityPriority.high.rawValue)
  expect(spoken?.attribute(.accessibilitySpeechSpellOut, at: 0, effectiveRange: nil) as? Bool, true)
  expect(spoken.flatMap { try? AttributedString($0, including: \.accessibility) }?.accessibilitySpeechAnnouncementPriority, .high)
  AccessibilityNotification.Announcement(NSAttributedString(string: "three")).post()
  AccessibilityNotification.PageScrolled("Page 2 of 3").post()
  AccessibilityNotification.LayoutChanged().post()
  try? await Task.sleep(nanoseconds: 100_000_000)
  NotificationCenter.default.removeObserver(seen)
  expect(said, ["one", "two", "three"])
}
