@_exported import UIKit
import Foundation

// The snapshots and the data sources of tables and collection views are Objective-C objects, whose identifiers are objects: a value of
// Swift is in a box there that is equal and has a hash as the value.

/// The sections and items that a table or a collection view shows.
public struct NSDiffableDataSourceSnapshot<SectionIdentifierType: Hashable, ItemIdentifierType: Hashable>: @unchecked Sendable {
  typealias Object = NSDiffableDataSourceSnapshotReference
  private var storage: SharedObject<Object>
  var object: Object { storage.object }

  public init() { storage = SharedObject(Object()) }
  init(copying object: Object) { storage = SharedObject(copying: object) }

  private static func sections(_ values: [Any]) -> [SectionIdentifierType] { values.map { $0 as! SectionIdentifierType } }
  private static func items(_ values: [Any]) -> [ItemIdentifierType] { values.map { $0 as! ItemIdentifierType } }

  public var numberOfItems: Int { object.numberOfItems }
  public var numberOfSections: Int { object.numberOfSections }
  public var sectionIdentifiers: [SectionIdentifierType] { Self.sections(object.sectionIdentifiers) }
  public var itemIdentifiers: [ItemIdentifierType] { Self.items(object.itemIdentifiers) }
  public var reloadedSectionIdentifiers: [SectionIdentifierType] { Self.sections(object.reloadedSectionIdentifiers) }
  public var reloadedItemIdentifiers: [ItemIdentifierType] { Self.items(object.reloadedItemIdentifiers) }
  public var reconfiguredItemIdentifiers: [ItemIdentifierType] { Self.items(object.reconfiguredItemIdentifiers) }

  public func numberOfItems(inSection identifier: SectionIdentifierType) -> Int {
    object.numberOfItems(inSection: identifier as AnyObject)
  }
  public func itemIdentifiers(inSection identifier: SectionIdentifierType) -> [ItemIdentifierType] {
    Self.items(object.itemIdentifiersInSection(withIdentifier: identifier as AnyObject))
  }
  public func sectionIdentifier(containingItem identifier: ItemIdentifierType) -> SectionIdentifierType? {
    guard indexOfItem(identifier) != nil else { return nil }
    return (object.sectionIdentifier(forSectionContainingItemIdentifier: identifier as AnyObject) as! SectionIdentifierType)
  }
  public func indexOfItem(_ identifier: ItemIdentifierType) -> Int? {
    let index = object.index(ofItemIdentifier: identifier as AnyObject)
    return index == NSNotFound ? nil : index
  }
  public func indexOfSection(_ identifier: SectionIdentifierType) -> Int? {
    let index = object.index(ofSectionIdentifier: identifier as AnyObject)
    return index == NSNotFound ? nil : index
  }

  public mutating func appendItems(_ identifiers: [ItemIdentifierType], toSection sectionIdentifier: SectionIdentifierType? = nil) {
    if let sectionIdentifier {
      storage.own().appendItems(withIdentifiers: objects(identifiers), intoSectionWithIdentifier: sectionIdentifier as AnyObject)
    } else {
      storage.own().appendItems(withIdentifiers: objects(identifiers))
    }
  }
  public mutating func insertItems(_ identifiers: [ItemIdentifierType], beforeItem beforeIdentifier: ItemIdentifierType) {
    storage.own().insertItems(withIdentifiers: objects(identifiers), beforeItemWithIdentifier: beforeIdentifier as AnyObject)
  }
  public mutating func insertItems(_ identifiers: [ItemIdentifierType], afterItem afterIdentifier: ItemIdentifierType) {
    storage.own().insertItems(withIdentifiers: objects(identifiers), afterItemWithIdentifier: afterIdentifier as AnyObject)
  }
  public mutating func deleteItems(_ identifiers: [ItemIdentifierType]) {
    storage.own().deleteItems(withIdentifiers: objects(identifiers))
  }
  public mutating func deleteAllItems() { storage.own().deleteAllItems() }
  public mutating func moveItem(_ identifier: ItemIdentifierType, beforeItem toIdentifier: ItemIdentifierType) {
    storage.own().moveItem(withIdentifier: identifier as AnyObject, beforeItemWithIdentifier: toIdentifier as AnyObject)
  }
  public mutating func moveItem(_ identifier: ItemIdentifierType, afterItem toIdentifier: ItemIdentifierType) {
    storage.own().moveItem(withIdentifier: identifier as AnyObject, afterItemWithIdentifier: toIdentifier as AnyObject)
  }
  public mutating func reloadItems(_ identifiers: [ItemIdentifierType]) {
    storage.own().reloadItems(withIdentifiers: objects(identifiers))
  }
  public mutating func reconfigureItems(_ identifiers: [ItemIdentifierType]) {
    storage.own().reconfigureItems(withIdentifiers: objects(identifiers))
  }
  public mutating func appendSections(_ identifiers: [SectionIdentifierType]) {
    storage.own().appendSections(withIdentifiers: objects(identifiers))
  }
  public mutating func insertSections(_ identifiers: [SectionIdentifierType], beforeSection toIdentifier: SectionIdentifierType) {
    storage.own().insertSections(withIdentifiers: objects(identifiers), beforeSectionWithIdentifier: toIdentifier as AnyObject)
  }
  public mutating func insertSections(_ identifiers: [SectionIdentifierType], afterSection toIdentifier: SectionIdentifierType) {
    storage.own().insertSections(withIdentifiers: objects(identifiers), afterSectionWithIdentifier: toIdentifier as AnyObject)
  }
  public mutating func deleteSections(_ identifiers: [SectionIdentifierType]) {
    storage.own().deleteSections(withIdentifiers: objects(identifiers))
  }
  public mutating func moveSection(_ identifier: SectionIdentifierType, beforeSection toIdentifier: SectionIdentifierType) {
    storage.own().moveSection(withIdentifier: identifier as AnyObject, beforeSectionWithIdentifier: toIdentifier as AnyObject)
  }
  public mutating func moveSection(_ identifier: SectionIdentifierType, afterSection toIdentifier: SectionIdentifierType) {
    storage.own().moveSection(withIdentifier: identifier as AnyObject, afterSectionWithIdentifier: toIdentifier as AnyObject)
  }
  public mutating func reloadSections(_ identifiers: [SectionIdentifierType]) {
    storage.own().reloadSections(withIdentifiers: objects(identifiers))
  }
}

/// The object as Objective-C code gets it, as a delegate of NSFetchedResultsController does.
extension NSDiffableDataSourceSnapshot: _ObjectiveCBridgeable {
  public typealias _ObjectiveCType = NSDiffableDataSourceSnapshotReference
  public func _bridgeToObjectiveC() -> NSDiffableDataSourceSnapshotReference { object.copy() as! NSDiffableDataSourceSnapshotReference }
  public static func _forceBridgeFromObjectiveC(_ source: NSDiffableDataSourceSnapshotReference, result: inout Self?) {
    result = Self(copying: source)
  }
  public static func _conditionallyBridgeFromObjectiveC(_ source: NSDiffableDataSourceSnapshotReference, result: inout Self?) -> Bool {
    guard source.sectionIdentifiers.allSatisfy({ $0 is SectionIdentifierType }), source.itemIdentifiers.allSatisfy({ $0 is ItemIdentifierType })
    else { return false }
    result = Self(copying: source)
    return true
  }
  public static func _unconditionallyBridgeFromObjectiveC(_ source: NSDiffableDataSourceSnapshotReference?) -> Self {
    source.map { Self(copying: $0) } ?? Self()
  }
}

private func objects<T: Hashable>(_ values: [T]) -> [AnyObject] { values.map { $0 as AnyObject } }

/// The items of one section as an outline.
public struct NSDiffableDataSourceSectionSnapshot<ItemIdentifierType: Hashable>: @unchecked Sendable {
  typealias Object = __NSDiffableDataSourceSectionSnapshot<AnyObject>
  private var storage: SharedObject<Object>
  var object: Object { storage.object }

  public init() { storage = SharedObject(Object()) }
  init(copying object: Object) { storage = SharedObject(copying: object) }

  private static func items(_ values: [Any]) -> [ItemIdentifierType] { values.map { $0 as! ItemIdentifierType } }

  public var items: [ItemIdentifierType] { Self.items(object.items) }
  public var rootItems: [ItemIdentifierType] { Self.items(object.rootItems) }
  public var visibleItems: [ItemIdentifierType] { Self.items(object.visibleItems) }

  public mutating func append(_ items: [ItemIdentifierType], to parent: ItemIdentifierType? = nil) {
    storage.own().appendItems(objects(items), intoParentItem: parent.map { $0 as AnyObject })
  }
  public mutating func insert(_ items: [ItemIdentifierType], before item: ItemIdentifierType) {
    storage.own().insertItems(objects(items), beforeItem: item as AnyObject)
  }
  public mutating func insert(_ items: [ItemIdentifierType], after item: ItemIdentifierType) {
    storage.own().insertItems(objects(items), afterItem: item as AnyObject)
  }
  public mutating func insert(_ snapshot: Self, before item: ItemIdentifierType) {
    storage.own().insert(snapshot.object, beforeItem: item as AnyObject)
  }
  public mutating func insert(_ snapshot: Self, after item: ItemIdentifierType) {
    _ = storage.own().insert(snapshot.object, afterItem: item as AnyObject)
  }
  public mutating func delete(_ items: [ItemIdentifierType]) { storage.own().deleteItems(objects(items)) }
  public mutating func deleteAll() { storage.own().deleteAllItems() }
  public mutating func replace(childrenOf parent: ItemIdentifierType, using snapshot: Self) {
    storage.own().replaceChildren(ofParentItem: parent as AnyObject, with: snapshot.object)
  }
  public mutating func expand(_ items: [ItemIdentifierType]) { storage.own().expandItems(objects(items)) }
  public mutating func collapse(_ items: [ItemIdentifierType]) { storage.own().collapseItems(objects(items)) }

  public func isExpanded(_ item: ItemIdentifierType) -> Bool { object.isExpanded(item as AnyObject) }
  public func isVisible(_ item: ItemIdentifierType) -> Bool { object.isVisible(item as AnyObject) }
  public func contains(_ item: ItemIdentifierType) -> Bool { object.containsItem(item as AnyObject) }
  public func index(of item: ItemIdentifierType) -> Int? {
    let index = object.index(ofItem: item as AnyObject)
    return index == NSNotFound ? nil : index
  }
  public func level(of item: ItemIdentifierType) -> Int { object.level(ofItem: item as AnyObject) }
  public func parent(of child: ItemIdentifierType) -> ItemIdentifierType? {
    guard contains(child), level(of: child) > 0 else { return nil }
    return (object.parent(ofChildItem: child as AnyObject) as! ItemIdentifierType)
  }
  public func snapshot(of parent: ItemIdentifierType, includingParent: Bool = false) -> Self {
    Self(copying: object.snapshot(ofParentItem: parent as AnyObject, includingParentItem: includingParent))
  }
  public func visualDescription() -> String { object.visualDescription() }
}

public struct NSDiffableDataSourceSectionTransaction<SectionIdentifierType: Hashable, ItemIdentifierType: Hashable>: @unchecked Sendable {
  public let sectionIdentifier: SectionIdentifierType
  public let initialSnapshot: NSDiffableDataSourceSectionSnapshot<ItemIdentifierType>
  public let finalSnapshot: NSDiffableDataSourceSectionSnapshot<ItemIdentifierType>
  public let difference: CollectionDifference<ItemIdentifierType>

  init(_ object: __NSDiffableDataSourceSectionTransaction<AnyObject, AnyObject>) {
    sectionIdentifier = object.sectionIdentifier as! SectionIdentifierType
    initialSnapshot = NSDiffableDataSourceSectionSnapshot(copying: object.initialSnapshot)
    finalSnapshot = NSDiffableDataSourceSectionSnapshot(copying: object.finalSnapshot)
    difference = finalSnapshot.items.difference(from: initialSnapshot.items).inferringMoves()
  }
}

public struct NSDiffableDataSourceTransaction<SectionIdentifierType: Hashable, ItemIdentifierType: Hashable>: @unchecked Sendable {
  public let initialSnapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>
  public let finalSnapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>
  public let difference: CollectionDifference<ItemIdentifierType>
  public let sectionTransactions: [NSDiffableDataSourceSectionTransaction<SectionIdentifierType, ItemIdentifierType>]

  init(_ object: __NSDiffableDataSourceTransaction<AnyObject, AnyObject>) {
    initialSnapshot = NSDiffableDataSourceSnapshot(copying: object.initialSnapshot)
    finalSnapshot = NSDiffableDataSourceSnapshot(copying: object.finalSnapshot)
    difference = finalSnapshot.itemIdentifiers.difference(from: initialSnapshot.itemIdentifiers).inferringMoves()
    sectionTransactions = object.sectionTransactions.map { NSDiffableDataSourceSectionTransaction($0) }
  }
}

// ---- Tables ----

@MainActor @preconcurrency
open class UITableViewDiffableDataSource<SectionIdentifierType: Hashable, ItemIdentifierType: Hashable>: NSObject, UITableViewDataSource {
  public typealias CellProvider =
    (_ tableView: UITableView, _ indexPath: IndexPath, _ itemIdentifier: ItemIdentifierType) -> UITableViewCell?
  private typealias Object = __UITableViewDiffableDataSource<AnyObject, AnyObject>
  private let object: Object

  public init(tableView: UITableView, cellProvider: @escaping CellProvider) {
    object = Object(tableView: tableView) { cellProvider($0, $1, $2 as! ItemIdentifierType) }
    super.init()
    // The table asks this object, whose methods a subclass may override; the other one keeps the data for it.
    object.perform(Selector(("_apxSetFront:")), with: self)
    tableView.dataSource = self
  }

  open var defaultRowAnimation: UITableView.RowAnimation {
    get { object.defaultRowAnimation }
    set { object.defaultRowAnimation = newValue }
  }

  public func apply(
    _ snapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>, animatingDifferences: Bool = true,
    completion: (() -> Void)? = nil
  ) {
    object.applySnapshot(snapshot.object, animatingDifferences: animatingDifferences, completion: completion)
  }
  public func apply(
    _ snapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>, animatingDifferences: Bool = true
  ) async {
    await withCheckedContinuation { done in
      apply(snapshot, animatingDifferences: animatingDifferences) { done.resume() }
    }
  }
  public func applySnapshotUsingReloadData(
    _ snapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>, completion: (() -> Void)? = nil
  ) {
    object.applySnapshot(usingReloadData: snapshot.object, completion: completion)
  }
  public func applySnapshotUsingReloadData(
    _ snapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>
  ) async {
    await withCheckedContinuation { done in applySnapshotUsingReloadData(snapshot) { done.resume() } }
  }
  public func snapshot() -> NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> {
    NSDiffableDataSourceSnapshot(copying: object.snapshot())
  }
  public func itemIdentifier(for indexPath: IndexPath) -> ItemIdentifierType? {
    object.itemIdentifier(for: indexPath).map { $0 as! ItemIdentifierType }
  }
  public func indexPath(for itemIdentifier: ItemIdentifierType) -> IndexPath? {
    object.indexPath(forItemIdentifier: itemIdentifier as AnyObject)
  }
  public func sectionIdentifier(for index: Int) -> SectionIdentifierType? {
    let sections = object.snapshot().sectionIdentifiers
    return sections.indices.contains(index) ? (sections[index] as! SectionIdentifierType) : nil
  }
  public func index(for sectionIdentifier: SectionIdentifierType) -> Int? {
    let index = object.index(forSectionIdentifier: sectionIdentifier as AnyObject)
    return index == NSNotFound ? nil : index
  }

  // ---- What the table asks ----

  @objc open func numberOfSections(in tableView: UITableView) -> Int { object.numberOfSections(in: tableView) }
  @objc open func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
    object.tableView(tableView, numberOfRowsInSection: section)
  }
  @objc open func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    object.tableView(tableView, cellForRowAt: indexPath)
  }
  @objc open func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { nil }
  @objc open func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { nil }
  @objc open func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool { false }
  @objc open func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool { false }
  @objc open func sectionIndexTitles(for tableView: UITableView) -> [String]? { nil }
  @objc open func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int { 0 }
  @objc open func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {}
  @objc open func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {}
}

// ---- Collection views ----

@MainActor @preconcurrency
open class UICollectionViewDiffableDataSource<SectionIdentifierType: Hashable, ItemIdentifierType: Hashable>: NSObject,
  UICollectionViewDataSource
{
  public typealias CellProvider =
    (_ collectionView: UICollectionView, _ indexPath: IndexPath, _ itemIdentifier: ItemIdentifierType) -> UICollectionViewCell?
  public typealias SupplementaryViewProvider =
    (_ collectionView: UICollectionView, _ elementKind: String, _ indexPath: IndexPath) -> UICollectionReusableView?
  private typealias Object = __UICollectionViewDiffableDataSource<AnyObject, AnyObject>
  private let object: Object

  public init(collectionView: UICollectionView, cellProvider: @escaping CellProvider) {
    object = Object(collectionView: collectionView) { cellProvider($0, $1, $2 as! ItemIdentifierType) }
    super.init()
    object.perform(Selector(("_apxSetFront:")), with: self)
    collectionView.dataSource = self
  }

  public var supplementaryViewProvider: SupplementaryViewProvider? {
    get { object.supplementaryViewProvider }
    set { object.supplementaryViewProvider = newValue }
  }

  /// Whether and how the user may move the items.
  public struct ReorderingHandlers {
    public var canReorderItem: ((ItemIdentifierType) -> Bool)?
    public var willReorder: ((NSDiffableDataSourceTransaction<SectionIdentifierType, ItemIdentifierType>) -> Void)?
    public var didReorder: ((NSDiffableDataSourceTransaction<SectionIdentifierType, ItemIdentifierType>) -> Void)?
    public init() {}
  }
  public var reorderingHandlers = ReorderingHandlers() {
    didSet {
      let handlers = __UICollectionViewDiffableDataSourceReorderingHandlers<AnyObject, AnyObject>()
      handlers.canReorderItemHandler = reorderingHandlers.canReorderItem.map { can in { can($0 as! ItemIdentifierType) } }
      handlers.willReorderHandler = reorderingHandlers.willReorder.map { will in { will(NSDiffableDataSourceTransaction($0)) } }
      handlers.didReorderHandler = reorderingHandlers.didReorder.map { did in { did(NSDiffableDataSourceTransaction($0)) } }
      object.reorderingHandlers = handlers
    }
  }

  /// What happens when the user opens and closes an item of an outline.
  public struct SectionSnapshotHandlers<Item: Hashable> {
    public var shouldExpandItem: ((Item) -> Bool)?
    public var willExpandItem: ((Item) -> Void)?
    public var shouldCollapseItem: ((Item) -> Bool)?
    public var willCollapseItem: ((Item) -> Void)?
    public var snapshotForExpandingParent:
      ((_ parent: Item, _ currentChildSnapshot: NSDiffableDataSourceSectionSnapshot<Item>) -> NSDiffableDataSourceSectionSnapshot<Item>)?
    public init() {}
  }
  public var sectionSnapshotHandlers = SectionSnapshotHandlers<ItemIdentifierType>() {
    didSet {
      let from = sectionSnapshotHandlers
      let handlers = __UICollectionViewDiffableDataSourceSectionSnapshotHandlers<AnyObject>()
      handlers.shouldExpandItemHandler = from.shouldExpandItem.map { should in { should($0 as! ItemIdentifierType) } }
      handlers.willExpandItemHandler = from.willExpandItem.map { will in { will($0 as! ItemIdentifierType) } }
      handlers.shouldCollapseItemHandler = from.shouldCollapseItem.map { should in { should($0 as! ItemIdentifierType) } }
      handlers.willCollapseItemHandler = from.willCollapseItem.map { will in { will($0 as! ItemIdentifierType) } }
      handlers.snapshotForExpandingParentItemHandler = from.snapshotForExpandingParent.map { snapshot in
        { snapshot($0 as! ItemIdentifierType, NSDiffableDataSourceSectionSnapshot(copying: $1)).object }
      }
      object.sectionSnapshotHandlers = handlers
    }
  }

  public func apply(
    _ snapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>, animatingDifferences: Bool = true,
    completion: (() -> Void)? = nil
  ) {
    object.applySnapshot(snapshot.object, animatingDifferences: animatingDifferences, completion: completion)
  }
  public func apply(
    _ snapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>, animatingDifferences: Bool = true
  ) async {
    await withCheckedContinuation { done in
      apply(snapshot, animatingDifferences: animatingDifferences) { done.resume() }
    }
  }
  public func applySnapshotUsingReloadData(
    _ snapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>, completion: (() -> Void)? = nil
  ) {
    object.applySnapshot(usingReloadData: snapshot.object, completion: completion)
  }
  public func applySnapshotUsingReloadData(
    _ snapshot: NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType>
  ) async {
    await withCheckedContinuation { done in applySnapshotUsingReloadData(snapshot) { done.resume() } }
  }
  public func apply(
    _ snapshot: NSDiffableDataSourceSectionSnapshot<ItemIdentifierType>, to section: SectionIdentifierType,
    animatingDifferences: Bool = true, completion: (() -> Void)? = nil
  ) {
    object.applySnapshot(
      snapshot.object, toSection: section as AnyObject, animatingDifferences: animatingDifferences, completion: completion)
  }
  public func apply(
    _ snapshot: NSDiffableDataSourceSectionSnapshot<ItemIdentifierType>, to section: SectionIdentifierType,
    animatingDifferences: Bool = true
  ) async {
    await withCheckedContinuation { done in
      apply(snapshot, to: section, animatingDifferences: animatingDifferences) { done.resume() }
    }
  }
  public func snapshot() -> NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> {
    NSDiffableDataSourceSnapshot(copying: object.snapshot())
  }
  public func snapshot(for section: SectionIdentifierType) -> NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> {
    NSDiffableDataSourceSectionSnapshot(copying: object.snapshot(forSection: section as AnyObject))
  }
  public func itemIdentifier(for indexPath: IndexPath) -> ItemIdentifierType? {
    object.itemIdentifier(for: indexPath).map { $0 as! ItemIdentifierType }
  }
  public func indexPath(for itemIdentifier: ItemIdentifierType) -> IndexPath? {
    object.indexPath(forItemIdentifier: itemIdentifier as AnyObject)
  }
  public func sectionIdentifier(for index: Int) -> SectionIdentifierType? {
    let sections = object.snapshot().sectionIdentifiers
    return sections.indices.contains(index) ? (sections[index] as! SectionIdentifierType) : nil
  }
  public func index(for sectionIdentifier: SectionIdentifierType) -> Int? {
    let index = object.index(forSectionIdentifier: sectionIdentifier as AnyObject)
    return index == NSNotFound ? nil : index
  }

  // ---- What the collection view asks ----

  @objc open func numberOfSections(in collectionView: UICollectionView) -> Int { object.numberOfSections(in: collectionView) }
  @objc open func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
    object.collectionView(collectionView, numberOfItemsInSection: section)
  }
  @objc open func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
    object.collectionView(collectionView, cellForItemAt: indexPath)
  }
  @objc open func collectionView(
    _ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath
  ) -> UICollectionReusableView {
    guard let view = object.supplementaryViewProvider?(collectionView, kind, indexPath) else {
      fatalError("the data source has no supplementary view of kind \(kind) for \(indexPath)")
    }
    return view
  }
  @objc open func collectionView(_ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool {
    object.collectionView(collectionView, canMoveItemAt: indexPath)
  }
  @objc open func collectionView(
    _ collectionView: UICollectionView, moveItemAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath
  ) {
    object.collectionView(collectionView, moveItemAt: sourceIndexPath, to: destinationIndexPath)
  }
  @objc open func indexTitles(for collectionView: UICollectionView) -> [String]? { nil }
  @objc open func collectionView(_ collectionView: UICollectionView, indexPathForIndexTitle title: String, at index: Int) -> IndexPath {
    IndexPath(item: 0, section: 0)
  }
}

// ---- Registrations ----

extension UICollectionView {
  /// A class or nib of cells, and what to do with one for an item.
  public struct CellRegistration<Cell: UICollectionViewCell, Item> {
    public typealias Handler = (_ cell: Cell, _ indexPath: IndexPath, _ itemIdentifier: Item) -> Void
    let object: __UICollectionViewCellRegistration

    @MainActor @preconcurrency public init(handler: @escaping Handler) {
      object = __UICollectionViewCellRegistration(cellClass: Cell.self) { Self.run(handler, $0, $1, $2) }
    }
    @MainActor @preconcurrency public init(cellNib: UINib, handler: @escaping Handler) {
      object = __UICollectionViewCellRegistration(cellNib: cellNib) { Self.run(handler, $0, $1, $2) }
    }
    @MainActor private static func run(_ handler: Handler, _ cell: UICollectionViewCell, _ path: IndexPath, _ item: Any) {
      if let box = item as? ItemBox { handler(cell as! Cell, path, box.item as! Item) }
    }
  }
  fileprivate final class ItemBox: NSObject {
    let item: Any
    init(_ item: Any) { self.item = item }
  }

  @nonobjc public func dequeueConfiguredReusableCell<Cell: UICollectionViewCell, Item>(
    using registration: CellRegistration<Cell, Item>, for indexPath: IndexPath, item: Item?
  ) -> Cell {
    // Without an item the cell comes as it is: its handler takes one.
    guard let item else {
      return __dequeueConfiguredReusableCell(with: registration.object, for: indexPath, item: 0) as! Cell
    }
    return __dequeueConfiguredReusableCell(with: registration.object, for: indexPath, item: ItemBox(item)) as! Cell
  }

  public struct SupplementaryRegistration<Supplementary: UICollectionReusableView> {
    public typealias Handler = (_ supplementaryView: Supplementary, _ elementKind: String, _ indexPath: IndexPath) -> Void
    let object: __UICollectionViewSupplementaryRegistration

    @MainActor @preconcurrency public init(elementKind: String, handler: @escaping Handler) {
      object = __UICollectionViewSupplementaryRegistration(supplementaryClass: Supplementary.self, elementKind: elementKind) {
        handler($0 as! Supplementary, $1, $2)
      }
    }
    @MainActor @preconcurrency public init(supplementaryNib: UINib, elementKind: String, handler: @escaping Handler) {
      object = __UICollectionViewSupplementaryRegistration(supplementaryNib: supplementaryNib, elementKind: elementKind) {
        handler($0 as! Supplementary, $1, $2)
      }
    }
  }

  @nonobjc public func dequeueConfiguredReusableSupplementary<Supplementary: UICollectionReusableView>(
    using registration: SupplementaryRegistration<Supplementary>, for indexPath: IndexPath
  ) -> Supplementary {
    __dequeueConfiguredReusableSupplementaryView(with: registration.object, for: indexPath) as! Supplementary
  }
}
