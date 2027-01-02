// The fields of a type, by offset, once for each type: with them properties are attached and values compared.
// Used on the main thread only.
import Foundation
@_spi(SwiftUI) import Observation

struct _ApxFieldInfo { var name: UnsafePointer<CChar>?, free: (@convention(c) (UnsafePointer<CChar>?) -> Void)?, strong = false, isVar = false }
// The functions of the standard library behind Mirror.
@_silgen_name("swift_reflectionMirror_recursiveCount") func _apxFieldCount(_: Any.Type) -> Int
@_silgen_name("swift_reflectionMirror_recursiveChildMetadata") func _apxFieldType(_: Any.Type, index: Int, fieldMetadata: UnsafeMutablePointer<_ApxFieldInfo>) -> Any.Type
@_silgen_name("swift_reflectionMirror_recursiveChildOffset") func _apxFieldOffset(_: Any.Type, index: Int) -> Int

typealias _ApxField = (offset: Int, type: Any.Type, isStrong: Bool)
nonisolated(unsafe) private var fieldsOf: [ObjectIdentifier: [_ApxField]] = [:]
/// Of a struct or a tuple; other types have none.
func _apxFields(_ t: Any.Type) -> [_ApxField] {
  if let f = fieldsOf[ObjectIdentifier(t)] { return f }
  var r: [_ApxField] = []
  let kind = unsafeBitCast(t, to: UnsafePointer<Int>.self).pointee
  if kind == 0x200 || kind == 0x301 {
    for i in 0 ..< _apxFieldCount(t) {
      var m = _ApxFieldInfo()
      let f = _apxFieldType(t, index: i, fieldMetadata: &m)
      m.free?(m.name)
      r.append((_apxFieldOffset(t, index: i), f, m.strong))
    }
  }
  fieldsOf[ObjectIdentifier(t)] = r
  return r
}

nonisolated(unsafe) private var propertiesOf: [ObjectIdentifier: [(Int, any DynamicProperty.Type)]] = [:]
/// Attaches the dynamic properties among the fields of `v` to the node; its slots are the offsets, from `base` on.
func _apxAttachProperties<T>(of v: inout T, _ owner: _ApxNode, _ base: Int = 0) {
  let id = ObjectIdentifier(T.self), list: [(Int, any DynamicProperty.Type)]
  if let l = propertiesOf[id] { list = l } else {
    list = _apxFields(T.self).compactMap { f in (f.type as? any DynamicProperty.Type).map { (f.offset, $0) } }
    propertiesOf[id] = list
  }
  if list.isEmpty { return }
  func one<P: DynamicProperty>(_: P.Type, _ p: UnsafeMutableRawPointer, _ slot: Int) { p.assumingMemoryBound(to: P.self).pointee._apxAttach(owner, slot) }
  withUnsafeMutableBytes(of: &v) { b in for (at, t) in list { one(t, b.baseAddress! + at, base + at) } }
}

/// A type that knows better than its bytes when two values are the same.
protocol _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool }

private typealias Same = (UnsafeRawPointer, UnsafeRawPointer) -> Bool
private typealias Leaf = (offset: Int, size: Int, equal: Same?)
nonisolated(unsafe) private var leavesOf: [ObjectIdentifier: [Leaf]] = [:]
/// What `Any` holds: its own bytes may be the address of a box, a new one for each value.
private func sameInside(_ a: Any, _ b: Any) -> Bool {
  func one<T>(_ a: T) -> Bool { (b as? T).map { _apxSame(a, $0) } ?? false }
  return type(of: a) == type(of: b) && _openExistential(a, do: one)
}
@_silgen_name("swift_EnumCaseName") private func caseName<T>(_: T) -> UnsafePointer<CChar>?
/// The same case with the same payload. Without the names of the cases (an app can be built so) nothing tells them apart.
private func sameCase<E>(_ a: E, _ b: E) -> Bool {
  guard !(E.self is any CustomReflectable.Type), let x = caseName(a), let y = caseName(b), x.pointee != 0, strcmp(x, y) == 0 else { return false }
  switch (Mirror(reflecting: a).children.first?.value, Mirror(reflecting: b).children.first?.value) {
  case (nil, nil): return true
  case (let p?, let q?): return sameInside(p, q)
  default: return false
  }
}
/// Of the kit's objects those whose `isEqual` compares all there is, and which do not change.
private func sameObject(_ a: AnyObject, _ b: AnyObject) -> Bool {
  if a === b { return true }
#if canImport(UIKit)
  guard let x = a as? NSObject, let y = b as? NSObject else { return false }
  switch x {
  case is NSMutableString, is NSMutableData, is NSMutableAttributedString: return false
  case is NSString, is NSNumber, is NSDate, is NSURL, is NSData, is NSAttributedString, is UIColor, is UIFont, is UIImage: return x.isEqual(y)
  default: return false
  }
#else
  return false
#endif
}
/// Is `==` of this type about all that it holds? Said of those of Swift, Foundation and this module, where nothing of the app's is in them. An
/// app's own may leave something out (often all but an `id`), and a type made of others asks theirs.
private func isExact(_ t: Any.Type) -> Bool {
  if t is AnyKeyPath.Type { return true }                    // by its text, and the indices in it, which are as good as always numbers or strings
  if t is AnyObject.Type { return false }
  if t is any SIMD.Type { return true }
  let name = _typeName(t, qualified: true)
  if [".URLRequest", ".Notification", ".AttributedString"].contains(where: name.hasSuffix) { return false }          // hold properties, a user's info, attributes
  return !name.contains("<") && ["Swift.", "Foundation.", "FoundationEssentials.", "FoundationInternationalization.", "SwiftUI."].contains { name.hasPrefix($0) }
}
private func leaves(_ t: Any.Type) -> [Leaf] {
  if let l = leavesOf[ObjectIdentifier(t)] { return l }
  func size<X>(_: X.Type) -> Int { MemoryLayout<X>.size }
  func with<X>(_ f: @escaping (X, X) -> Bool) -> Same { { f($0.assumingMemoryBound(to: X.self).pointee, $1.assumingMemoryBound(to: X.self).pointee) } }
  func equal<E: Equatable>(_: E.Type) -> Same { with { (a: E, b: E) in a == b } }
  func same<E: _ApxComparable>(_: E.Type) -> Same { with(E.same) }
  func cases<E>(_: E.Type) -> Same { with { (a: E, b: E) in sameCase(a, b) } }
  let n = _openExistential(t, do: size), kind = unsafeBitCast(t, to: UnsafePointer<Int>.self).pointee, l: [Leaf]
  if t == Any.self { l = [(0, n, with(sameInside))] }
  else if let c = t as? any _ApxComparable.Type { l = [(0, n, same(c))] }
  else if let e = t as? any Equatable.Type, isExact(t) { l = [(0, n, equal(e))] }
  else if t is AnyObject.Type { l = [(0, n, with { (a: AnyObject, b: AnyObject) in sameObject(a, b) })] }
  else if kind == 0x201 { l = [(0, n, _openExistential(t, do: cases))] }
  else {
    let f = _typeName(t, qualified: true).hasPrefix("Swift.") ? [] : _apxFields(t)          // those are made of what has no type at run time
    // A `weak` or `unowned` field holds no object that could be read, but the same bits for the same one.
    l = f.isEmpty ? [(0, n, nil)] : f.flatMap { f in f.isStrong ? leaves(f.type).map { (f.offset + $0.offset, $0.size, $0.equal) } : [(f.offset, 8, nil)] }
  }
  leavesOf[ObjectIdentifier(t)] = l
  return l
}
private func same(_ a: UnsafeRawPointer, _ b: UnsafeRawPointer, _ l: [Leaf]) -> Bool {
  l.allSatisfy { l in
    if l.size == 0 { return true }
    let p = a + l.offset, q = b + l.offset
    return memcmp(p, q, l.size) == 0 || (l.equal?(p, q) ?? false)
  }
}
private func same<T>(_ a: T, _ b: T, _ l: [Leaf]) -> Bool {
  withUnsafeBytes(of: a) { x in withUnsafeBytes(of: b) { y in
    guard let p = x.baseAddress, let q = y.baseAddress else { return true }             // nothing is in it
    return same(p, q, l)
  } }
}
/// Never wrongly true; may be false for equal values. Field by field, as the bytes between fields are garbage; closures: the same bits; objects:
/// the same one. `==` of an app's type is not asked: it may leave out a member that something on the screen shows.
public func _apxSame<T>(_ a: T, _ b: T) -> Bool { same(a, b, leaves(T.self)) }

// What holds values of the app's: each of them is compared so, in place of the `==` that asks theirs.
extension Optional: _ApxComparable {
  static func same(_ a: Self, _ b: Self) -> Bool {
    switch (a, b) { case (nil, nil): return true; case (let x?, let y?): return _apxSame(x, y); default: return false }
  }
}
private func sameList<C: Collection>(_ a: C, _ b: C) -> Bool {
  let l = leaves(C.Element.self)
  return a.count == b.count && zip(a, b).allSatisfy { same($0, $1, l) }
}
extension Array: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { sameList(a, b) } }
extension ArraySlice: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { a.startIndex == b.startIndex && sameList(a, b) } }
extension ContiguousArray: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { sameList(a, b) } }
extension Dictionary: _ApxComparable {
  static func same(_ a: Self, _ b: Self) -> Bool {
    a.count == b.count && a.allSatisfy { k, v in b.index(forKey: k).map { _apxSame(b[$0].key, k) && _apxSame(b[$0].value, v) } ?? false }
  }
}
extension Set: _ApxComparable {
  static func same(_ a: Self, _ b: Self) -> Bool { a.count == b.count && a.allSatisfy { x in b.firstIndex(of: x).map { _apxSame(b[$0], x) } ?? false } }
}
extension Range: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { _apxSame(a.lowerBound, b.lowerBound) && _apxSame(a.upperBound, b.upperBound) } }
extension ClosedRange: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { _apxSame(a.lowerBound, b.lowerBound) && _apxSame(a.upperBound, b.upperBound) } }
extension AnyHashable: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { sameInside(a.base, b.base) } }

/// Runs code of the app that gives views (a body, a row, a label), and has the node run again (`update`) when an @Observable object changes
/// that this code read. What a node calls outside of this is read once and never again.
func _apxTracking<R>(_ n: _ApxNode, _ f: () -> R) -> R {
  let run = n.slots[-1] as? _ApxRun ?? _ApxRun(n)
  n.slots[-1] = run
  return run.read(f)
}
/// One watch of a node, which begins anew with each `read` and ends with the object. `withObservationTracking` for everybody has no end but the
/// next change, and tells before it; so this takes what Observation has for SwiftUI (`@_spi(SwiftUI)`), which is part of the open library.
final class _ApxRun: @unchecked Sendable {
  private weak var node: _ApxNode?
  private var tracking: ObservationTracking?, isTold = false, isReading = false   // under the lock
  init(_ n: _ApxNode) { node = n }
  deinit { tracking?.cancel() }
  /// Read like a property of the app's, then said to be about to change: the way to get hold of the watch, which only its callbacks are given.
  /// One for each run, as the last watch would answer to its own.
  private final class Mark: Observable { let registrar = ObservationRegistrar(); var it: Bool { true } }

  func read<R>(_ f: () -> R) -> R {
    // The last watch goes on while the code runs: a write by another thread in this moment is told by it. Only for a property that this
    // code reads for the first time there is a moment, until the new watch is there, in which such a write goes unseen.
    _apxLock.lock(); let last = tracking; tracking = nil; isTold = false; isReading = true; _apxLock.unlock()
    let mark = Mark()
    let r = withObservationTracking({ mark.registrar.access(mark, keyPath: \.it); return f() },
                                    willSet: { [weak self] in self?.got($0) }, didSet: { [weak self] _ in self?.changed() })
    mark.registrar.willSet(mark, keyPath: \.it)
    _apxLock.lock(); isReading = false; _apxLock.unlock()
    last?.cancel()
    return r
  }
  private func got(_ t: ObservationTracking) { _apxLock.lock(); defer { _apxLock.unlock() }; if tracking == nil { tracking = t } }
  /// On the thread that wrote, after the write. What the code itself writes while it runs does not make it run again, or it would never end.
  private func changed() {
    _apxLock.lock()
    let tell = !isTold && !(isReading && _apxIsMain())
    if tell { isTold = true }
    _apxLock.unlock()
    if tell { node?.invalidate() }
  }
}

// MARK: Threads

/// For what any thread may read and write: state, listeners. Held for a copy at a time, never while code of an app runs.
final class _ApxLock {
  private let m = UnsafeMutablePointer<pthread_mutex_t>.allocate(capacity: 1)
  init() { pthread_mutex_init(m, nil) }
  func lock() { pthread_mutex_lock(m) }
  func unlock() { pthread_mutex_unlock(m) }
}
nonisolated(unsafe) let _apxLock = _ApxLock()

nonisolated(unsafe) private let transactionKey: pthread_key_t = { var k = pthread_key_t(); pthread_key_create(&k, nil); return k }()
var _apxThreadTransaction: _ApxTransactionBox? {
  get { pthread_getspecific(transactionKey).map { Unmanaged<_ApxTransactionBox>.fromOpaque($0).takeUnretainedValue() } }
  set {
    let old = pthread_getspecific(transactionKey)
    pthread_setspecific(transactionKey, newValue.map { Unmanaged.passRetained($0).toOpaque() })
    if let old { Unmanaged<_ApxTransactionBox>.fromOpaque(old).release() }
  }
}
