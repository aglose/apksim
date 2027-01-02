// @FetchRequest and @SectionedFetchRequest: what Core Data has for a request, kept up to date with the context of the environment.
import CoreData
import Foundation
import UIKit

extension EnvironmentValues {
  private enum Context {}
  /// One without a store, until the app sets its own: it finds nothing, and says so.
  nonisolated(unsafe) private static let empty = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
  public var managedObjectContext: NSManagedObjectContext {
    get { self[_ApxKey(Context.self, EnvironmentValues.empty)] }
    set { self[_ApxKey(Context.self, EnvironmentValues.empty)] = newValue }
  }
}

/// What the property was given, without asking the class for its entity: the model may not be loaded yet.
struct _ApxFetchForm<Result: NSFetchRequestResult> {
  var given: NSFetchRequest<Result>?, entity: NSEntityDescription?, sort: [NSSortDescriptor], predicate: NSPredicate?, transaction: Transaction
  init(_ r: NSFetchRequest<Result>, _ t: Transaction) { given = r; sort = r.sortDescriptors ?? []; predicate = r.predicate; transaction = t }
  init(_ e: NSEntityDescription?, _ s: [NSSortDescriptor], _ p: NSPredicate?, _ a: Animation?) { entity = e; sort = s; predicate = p; transaction = Transaction(animation: a) }
  /// A view is made anew with each body around it, mostly with the same request.
  func same(_ o: _ApxFetchForm) -> Bool {
    if entity !== o.entity || sort != o.sort || !_apxSamePredicate(predicate, o.predicate) { return false }
    if given === o.given { return true }
    guard let a = given, let b = o.given else { return false }
    return a.entityName == b.entityName && a.fetchLimit == b.fetchLimit && a.fetchOffset == b.fetchOffset && a.fetchBatchSize == b.fetchBatchSize
      && a.resultType == b.resultType && a.returnsObjectsAsFaults == b.returnsObjectsAsFaults
  }
  func request(in c: NSManagedObjectContext) -> NSFetchRequest<Result>? {
    if let given { return (given.copy() as! NSFetchRequest<Result>) }
    let r = NSFetchRequest<Result>()
    if let entity { r.entity = entity; return r }
    guard let kind = Result.self as? NSManagedObject.Type else { return nil }
    var top = c
    while let p = top.parent { top = p }
    let name = NSStringFromClass(kind)
    guard let e = top.persistentStoreCoordinator?.managedObjectModel.entities.first(where: { $0.managedObjectClassName == name }) else { return nil }
    r.entity = e; return r
  }
}
func _apxSamePredicate(_ a: NSPredicate?, _ b: NSPredicate?) -> Bool { a === b || (a != nil && b != nil && (a!.isEqual(b) || a!.predicateFormat == b!.predicateFormat)) }

/// The results at one place in the tree. They are fetched in the turn after a change, once, before the body that shows them.
final class _ApxFetch<Result: NSFetchRequestResult> {
  private(set) var form: _ApxFetchForm<Result>, results: [Result] = [], number = 0
  /// What the view may change while it is there. It lasts until the parent gives another request.
  var sort: [NSSortDescriptor] { didSet { if sort != oldValue { again() } } }
  var predicate: NSPredicate? { didSet { if !_apxSamePredicate(predicate, oldValue) { again() } } }
  private var context: NSManagedObjectContext?, observer: NSObjectProtocol?, isStale = true
  weak var node: _ApxNode?

  init(_ f: _ApxFetchForm<Result>) { form = f; sort = f.sort; predicate = f.predicate }
  deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

  func attach(_ f: _ApxFetchForm<Result>, _ c: NSManagedObjectContext, _ n: _ApxNode) {
    node = n
    if !f.same(form) { form = f; node = nil; sort = f.sort; predicate = f.predicate; node = n; isStale = true } else { form.transaction = f.transaction }
    if c !== context {
      if let observer { NotificationCenter.default.removeObserver(observer) }
      context = c; isStale = true
      observer = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextObjectsDidChange, object: c, queue: nil) { [weak self] _ in
        if _apxIsMain() { self?.changed() } else { _apxOnMain { self?.changed() } }
      }
    }
    if isStale { fetch(c) }
  }
  private func changed() { isStale = true; node?.invalidate(form.transaction) }
  /// UNDOCUMENTED: another order or predicate is shown with the animation of the request, unless the code that sets it has its own.
  private func again() {
    isStale = true
    let t = Transaction.current
    node?.invalidate(t.animation != nil || t.disablesAnimations ? t : form.transaction)
  }
  private func fetch(_ c: NSManagedObjectContext) {
    isStale = false; number += 1; results = []
    guard let r = form.request(in: c) else { _apxGap("a FetchRequest<\(Result.self)> whose managedObjectContext has no such entity"); return }
    r.sortDescriptors = sort; r.predicate = predicate
    var problem: Error?
    c.performAndWait { do { results = try c.fetch(r) } catch { problem = error } }
    if let problem { _apxGap("a FetchRequest<\(Result.self)> that fails: \(problem.localizedDescription)") }
  }
}

@propertyWrapper public struct FetchRequest<Result: NSFetchRequestResult>: DynamicProperty {
  private var form: _ApxFetchForm<Result>, box: _ApxFetch<Result>?
  public struct Configuration {
    public var nsSortDescriptors: [NSSortDescriptor]
    public var nsPredicate: NSPredicate?
  }
  public init(fetchRequest: NSFetchRequest<Result>, animation: Animation? = nil) { form = _ApxFetchForm(fetchRequest, Transaction(animation: animation)) }
  public init(fetchRequest: NSFetchRequest<Result>, transaction: Transaction) { form = _ApxFetchForm(fetchRequest, transaction) }
  public init(entity: NSEntityDescription, sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil, animation: Animation? = nil) { form = _ApxFetchForm(entity, sortDescriptors, predicate, animation) }

  public var wrappedValue: FetchedResults<Result> { FetchedResults(form, box) }
  public var projectedValue: Binding<Configuration> {
    let r = wrappedValue
    return Binding(get: { Configuration(nsSortDescriptors: r.nsSortDescriptors, nsPredicate: r.nsPredicate) },
                   set: { v, t in withTransaction(t) { r.nsSortDescriptors = v.nsSortDescriptors; r.nsPredicate = v.nsPredicate } })
  }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    let b = o.slots[slot] as? _ApxFetch<Result> ?? _ApxFetch(form)
    o.slots[slot] = b; box = b
    b.attach(form, o.context.environment.managedObjectContext, o)
  }
}
extension FetchRequest where Result: NSManagedObject {
  @_disfavoredOverload public init(sortDescriptors: [SortDescriptor<Result>], predicate: NSPredicate? = nil, animation: Animation? = nil) { form = _ApxFetchForm(nil, sortDescriptors.map { NSSortDescriptor($0) }, predicate, animation) }
  public init(sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil, animation: Animation? = nil) { form = _ApxFetchForm(nil, sortDescriptors, predicate, animation) }
}
extension FetchRequest.Configuration where Result: NSManagedObject {
  public var sortDescriptors: [SortDescriptor<Result>] { get { _apxSort(nsSortDescriptors) } set { nsSortDescriptors = newValue.map { NSSortDescriptor($0) } } }
}
func _apxSort<R: NSManagedObject>(_ d: [NSSortDescriptor]) -> [SortDescriptor<R>] {
  d.compactMap { let s = SortDescriptor<R>($0, comparing: R.self); if s == nil { _apxGap("an order that a SortDescriptor cannot say: \($0)") }; return s }
}

public struct FetchedResults<Result: NSFetchRequestResult>: RandomAccessCollection {
  let form: _ApxFetchForm<Result>, box: _ApxFetch<Result>?, results: [Result], number: Int
  init(_ f: _ApxFetchForm<Result>, _ b: _ApxFetch<Result>?) { form = f; box = b; results = b?.results ?? []; number = b?.number ?? 0 }
  public var nsPredicate: NSPredicate? { get { box?.predicate ?? form.predicate } nonmutating set { box?.predicate = newValue } }
  public var nsSortDescriptors: [NSSortDescriptor] { get { box?.sort ?? form.sort } nonmutating set { box?.sort = newValue } }
  public var startIndex: Int { 0 }
  public var endIndex: Int { results.count }
  public subscript(position: Int) -> Result { results[position] }
}
extension FetchedResults where Result: NSManagedObject {
  public var sortDescriptors: [SortDescriptor<Result>] { get { _apxSort(nsSortDescriptors) } nonmutating set { nsSortDescriptors = newValue.map { NSSortDescriptor($0) } } }
}
/// The same objects may have other values after a change, so two results are the same when no fetch lies between them.
extension FetchedResults: _ApxComparable {
  static func same(_ a: Self, _ b: Self) -> Bool { a.box != nil && a.box === b.box && a.number == b.number }
}

// MARK: In sections

@propertyWrapper public struct SectionedFetchRequest<SectionIdentifier: Hashable, Result: NSFetchRequestResult>: DynamicProperty {
  private var form: _ApxFetchForm<Result>, section: KeyPath<Result, SectionIdentifier>, box: _ApxFetch<Result>?, path: Path?
  /// The key path that the view has now, and the one that the parent gave.
  final class Path {
    var given: KeyPath<Result, SectionIdentifier>, now: KeyPath<Result, SectionIdentifier>
    weak var node: _ApxNode?
    init(_ k: KeyPath<Result, SectionIdentifier>) { given = k; now = k }
  }
  public struct Configuration {
    public var sectionIdentifier: KeyPath<Result, SectionIdentifier>
    public var nsSortDescriptors: [NSSortDescriptor]
    public var nsPredicate: NSPredicate?
  }
  public init(fetchRequest: NSFetchRequest<Result>, sectionIdentifier: KeyPath<Result, SectionIdentifier>, animation: Animation? = nil) { form = _ApxFetchForm(fetchRequest, Transaction(animation: animation)); section = sectionIdentifier }
  public init(fetchRequest: NSFetchRequest<Result>, sectionIdentifier: KeyPath<Result, SectionIdentifier>, transaction: Transaction) { form = _ApxFetchForm(fetchRequest, transaction); section = sectionIdentifier }
  public init(entity: NSEntityDescription, sectionIdentifier: KeyPath<Result, SectionIdentifier>, sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil, animation: Animation? = nil) {
    form = _ApxFetchForm(entity, sortDescriptors, predicate, animation); section = sectionIdentifier
  }
  public var wrappedValue: SectionedFetchResults<SectionIdentifier, Result> { SectionedFetchResults(FetchedResults(form, box), path, path?.now ?? section) }
  public var projectedValue: Binding<Configuration> {
    let r = wrappedValue
    return Binding(get: { Configuration(sectionIdentifier: r.sectionIdentifier, nsSortDescriptors: r.nsSortDescriptors, nsPredicate: r.nsPredicate) },
                   set: { v, t in withTransaction(t) { r.sectionIdentifier = v.sectionIdentifier; r.nsSortDescriptors = v.nsSortDescriptors; r.nsPredicate = v.nsPredicate } })
  }
  public mutating func _apxAttach(_ o: _ApxNode, _ slot: Int) {
    let old = o.slots[slot] as? _ApxSectionedSlot, b = old?.fetch as? _ApxFetch<Result> ?? _ApxFetch(form), p = old?.path as? Path ?? Path(section)
    if p.given != section { p.given = section; p.now = section }
    p.node = o
    o.slots[slot] = _ApxSectionedSlot(b, p); box = b; path = p
    b.attach(form, o.context.environment.managedObjectContext, o)
  }
}
final class _ApxSectionedSlot { let fetch: AnyObject, path: AnyObject; init(_ f: AnyObject, _ p: AnyObject) { fetch = f; path = p } }
extension SectionedFetchRequest where Result: NSManagedObject {
  @_disfavoredOverload public init(sectionIdentifier: KeyPath<Result, SectionIdentifier>, sortDescriptors: [SortDescriptor<Result>], predicate: NSPredicate? = nil, animation: Animation? = nil) {
    form = _ApxFetchForm(nil, sortDescriptors.map { NSSortDescriptor($0) }, predicate, animation); section = sectionIdentifier
  }
  public init(sectionIdentifier: KeyPath<Result, SectionIdentifier>, sortDescriptors: [NSSortDescriptor], predicate: NSPredicate? = nil, animation: Animation? = nil) {
    form = _ApxFetchForm(nil, sortDescriptors, predicate, animation); section = sectionIdentifier
  }
}
extension SectionedFetchRequest.Configuration where Result: NSManagedObject {
  public var sortDescriptors: [SortDescriptor<Result>] { get { _apxSort(nsSortDescriptors) } set { nsSortDescriptors = newValue.map { NSSortDescriptor($0) } } }
}

/// Neighbours with the same identifier are one section: the first sort descriptor has to be by it, as the documentation asks.
public struct SectionedFetchResults<SectionIdentifier: Hashable, Result: NSFetchRequestResult>: RandomAccessCollection {
  public struct Section: Identifiable, RandomAccessCollection {
    public let id: SectionIdentifier
    let results: Slice<FetchedResults<Result>>
    public var startIndex: Int { 0 }
    public var endIndex: Int { results.count }
    public subscript(position: Int) -> Result { results[results.startIndex + position] }
  }
  private let all: FetchedResults<Result>, path: SectionedFetchRequest<SectionIdentifier, Result>.Path?, given: KeyPath<Result, SectionIdentifier>, sections: [Section]
  init(_ r: FetchedResults<Result>, _ p: SectionedFetchRequest<SectionIdentifier, Result>.Path?, _ k: KeyPath<Result, SectionIdentifier>) {
    all = r; path = p; given = k
    var out: [Section] = [], first = 0
    while first < r.count {
      let id = r[first][keyPath: k]
      var end = first + 1
      while end < r.count, r[end][keyPath: k] == id { end += 1 }
      out.append(Section(id: id, results: r[first ..< end])); first = end
    }
    sections = out
  }
  public var sectionIdentifier: KeyPath<Result, SectionIdentifier> {
    get { path?.now ?? given }
    nonmutating set { if let path, path.now != newValue { path.now = newValue; path.node?.invalidate() } }
  }
  public var nsPredicate: NSPredicate? { get { all.nsPredicate } nonmutating set { all.nsPredicate = newValue } }
  public var nsSortDescriptors: [NSSortDescriptor] { get { all.nsSortDescriptors } nonmutating set { all.nsSortDescriptors = newValue } }
  public var startIndex: Int { 0 }
  public var endIndex: Int { sections.count }
  public subscript(position: Int) -> Section { sections[position] }
}
extension SectionedFetchResults where Result: NSManagedObject {
  public var sortDescriptors: [SortDescriptor<Result>] { get { all.sortDescriptors } nonmutating set { all.sortDescriptors = newValue } }
}
