// @Query: Xcode's macro writes `var _notes: Query<Note, [Note]>` for it, whose value `notes` reads.
import Combine
import Foundation
import SwiftData
import SwiftUI

/// The models at one place in the tree, fetched before the body that shows them, when something changed since.
private final class Fetched<Element: PersistentModel>: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    private(set) var models: [Element] = [], error: (any Error)?
    private var context: ModelContext?, given: AnyObject?, transaction = SwiftUI.Transaction(), isStale = true, isFetching = false
    private var observers: [NSObjectProtocol] = []

    deinit { detach() }
    private func detach() { for o in observers { NotificationCenter.default.removeObserver(o) }; observers = [] }

    func update(_ q: Given<Element>, _ c: ModelContext) {
        transaction = q.transaction
        if c !== context {
            detach()
            context = c; isStale = true
            let center = NotificationCenter.default
            observers = [center.addObserver(forName: ModelContext._apxModelsDidChange, object: c, queue: nil) { [weak self] _ in self?.changed() },
                         // What another context of the store saved, on whatever thread. UNDOCUMENTED: that it is there in the next turn.
                         center.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [weak self] n in if n.object as? ModelContext !== c { self?.changed() } }]
        }
        if q !== given { given = q; isStale = true }      // the parent made the view again: the request may hold other values
        if !isStale { return }
        isStale = false; isFetching = true; error = nil
        do { models = try c.fetch(q.descriptor) } catch { models = []; self.error = error; gap("a query of \(Element.self) that fails: \(error)") }
        isFetching = false
    }
    private func changed() {
        if !Thread.isMainThread { DispatchQueue.main.async { self.changed() }; return }
        if isStale || isFetching { return }               // several changes are one refresh, before the next frame
        isStale = true
        withTransaction(transaction) { objectWillChange.send() }
    }
}
private final class Given<Element: PersistentModel> {
    let descriptor: FetchDescriptor<Element>, transaction: SwiftUI.Transaction
    init(_ d: FetchDescriptor<Element>, _ t: SwiftUI.Transaction?) { descriptor = d; transaction = t ?? SwiftUI.Transaction() }
}

@MainActor @preconcurrency public struct Query<Element: PersistentModel, Result> {
    @Environment(\.modelContext) private var context
    @StateObject private var fetched = Fetched<Element>()
    private let given: Given<Element>, result: ([Element]) -> Result, section: ((Element) -> String)?

    private init(_ d: FetchDescriptor<Element>, _ t: SwiftUI.Transaction?, by s: ((Element) -> String)? = nil, _ r: @escaping ([Element]) -> Result) {
        given = Given(d, t); section = s; result = r
    }
    public var wrappedValue: Result { result(fetched.models) }
    public var modelContext: ModelContext { context }
    public var fetchError: (any Error)? { fetched.error }
    /// Empty for a query without `sectionBy`, as documented.
    public var sections: SectionedResults<Element, String> { if let section { return SectionedResults(_apx: fetched.models, by: section) }; return SectionedResults(_apx: []) { _ in "" } }
}
extension Query: @preconcurrency DynamicProperty {
    public mutating func update() { fetched.update(given, context) }
}

private func order<E, V: Comparable>(_ k: KeyPath<E, V>, _ o: SortOrder) -> [SortDescriptor<E>] { [SortDescriptor(k, order: o)] }
private func order<E, V: Comparable>(_ k: KeyPath<E, V?>, _ o: SortOrder) -> [SortDescriptor<E>] { [SortDescriptor(k, order: o)] }

extension Query {
    public init(_ descriptor: FetchDescriptor<Element>, animation: Animation) where Result == [Element] { self.init(descriptor, Transaction(animation: animation)) { $0 } }
    public init(_ descriptor: FetchDescriptor<Element>, transaction: SwiftUI.Transaction? = nil) where Result == [Element] { self.init(descriptor, transaction) { $0 } }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [SortDescriptor<Element>] = [], animation: Animation) where Result == [Element] {
        self.init(FetchDescriptor(predicate: filter, sortBy: descriptors), Transaction(animation: animation)) { $0 }
    }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [SortDescriptor<Element>] = [], transaction: SwiftUI.Transaction? = nil) where Result == [Element] {
        self.init(FetchDescriptor(predicate: filter, sortBy: descriptors), transaction) { $0 }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value>, order o: SortOrder = .forward, animation: Animation) where Result == [Element] {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), Transaction(animation: animation)) { $0 }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value?>, order o: SortOrder = .forward, animation: Animation) where Result == [Element] {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), Transaction(animation: animation)) { $0 }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value>, order o: SortOrder = .forward, transaction: SwiftUI.Transaction? = nil) where Result == [Element] {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), transaction) { $0 }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value?>, order o: SortOrder = .forward, transaction: SwiftUI.Transaction? = nil) where Result == [Element] {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), transaction) { $0 }
    }
}

// MARK: In sections (iOS 27)

extension Query where Result == SectionedResults<Element, String> {
    fileprivate init(_ d: FetchDescriptor<Element>, _ t: SwiftUI.Transaction?, _ s: @escaping (Element) -> String) { self.init(d, t, by: s) { SectionedResults(_apx: $0, by: s) } }
}
extension Query {
    public init(_ descriptor: FetchDescriptor<Element>, animation: Animation, sectionBy sectionKeyPath: KeyPath<Element, String>) where Result == SectionedResults<Element, String> {
        self.init(descriptor, Transaction(animation: animation)) { $0[keyPath: sectionKeyPath] }
    }
    public init(_ descriptor: FetchDescriptor<Element>, animation: Animation, sectionBy sectionKeyPath: KeyPath<Element, String?>) where Result == SectionedResults<Element, String> {
        self.init(descriptor, Transaction(animation: animation)) { $0[keyPath: sectionKeyPath] ?? "" }
    }
    public init(_ descriptor: FetchDescriptor<Element>, transaction: SwiftUI.Transaction? = nil, sectionBy sectionKeyPath: KeyPath<Element, String>) where Result == SectionedResults<Element, String> {
        self.init(descriptor, transaction) { $0[keyPath: sectionKeyPath] }
    }
    public init(_ descriptor: FetchDescriptor<Element>, transaction: SwiftUI.Transaction? = nil, sectionBy sectionKeyPath: KeyPath<Element, String?>) where Result == SectionedResults<Element, String> {
        self.init(descriptor, transaction) { $0[keyPath: sectionKeyPath] ?? "" }
    }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [SortDescriptor<Element>] = [], animation: Animation, sectionBy sectionKeyPath: KeyPath<Element, String>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: descriptors), Transaction(animation: animation)) { $0[keyPath: sectionKeyPath] }
    }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [SortDescriptor<Element>] = [], animation: Animation, sectionBy sectionKeyPath: KeyPath<Element, String?>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: descriptors), Transaction(animation: animation)) { $0[keyPath: sectionKeyPath] ?? "" }
    }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [SortDescriptor<Element>] = [], transaction: SwiftUI.Transaction? = nil, sectionBy sectionKeyPath: KeyPath<Element, String>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: descriptors), transaction) { $0[keyPath: sectionKeyPath] }
    }
    public init(filter: Predicate<Element>? = nil, sort descriptors: [SortDescriptor<Element>] = [], transaction: SwiftUI.Transaction? = nil, sectionBy sectionKeyPath: KeyPath<Element, String?>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: descriptors), transaction) { $0[keyPath: sectionKeyPath] ?? "" }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value>, order o: SortOrder = .forward, animation: Animation, sectionBy sectionKeyPath: KeyPath<Element, String>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), Transaction(animation: animation)) { $0[keyPath: sectionKeyPath] }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value>, order o: SortOrder = .forward, animation: Animation, sectionBy sectionKeyPath: KeyPath<Element, String?>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), Transaction(animation: animation)) { $0[keyPath: sectionKeyPath] ?? "" }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value>, order o: SortOrder = .forward, transaction: SwiftUI.Transaction? = nil, sectionBy sectionKeyPath: KeyPath<Element, String>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), transaction) { $0[keyPath: sectionKeyPath] }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value>, order o: SortOrder = .forward, transaction: SwiftUI.Transaction? = nil, sectionBy sectionKeyPath: KeyPath<Element, String?>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), transaction) { $0[keyPath: sectionKeyPath] ?? "" }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value?>, order o: SortOrder = .forward, animation: Animation, sectionBy sectionKeyPath: KeyPath<Element, String>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), Transaction(animation: animation)) { $0[keyPath: sectionKeyPath] }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value?>, order o: SortOrder = .forward, animation: Animation, sectionBy sectionKeyPath: KeyPath<Element, String?>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), Transaction(animation: animation)) { $0[keyPath: sectionKeyPath] ?? "" }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value?>, order o: SortOrder = .forward, transaction: SwiftUI.Transaction? = nil, sectionBy sectionKeyPath: KeyPath<Element, String>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), transaction) { $0[keyPath: sectionKeyPath] }
    }
    public init<Value: Comparable>(filter: Predicate<Element>? = nil, sort keyPath: KeyPath<Element, Value?>, order o: SortOrder = .forward, transaction: SwiftUI.Transaction? = nil, sectionBy sectionKeyPath: KeyPath<Element, String?>) where Result == SectionedResults<Element, String> {
        self.init(FetchDescriptor(predicate: filter, sortBy: order(keyPath, o)), transaction) { $0[keyPath: sectionKeyPath] ?? "" }
    }
}
