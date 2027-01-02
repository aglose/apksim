import Dispatch
import Foundation

public struct FetchDescriptor<T: PersistentModel>: Equatable, @unchecked Sendable {
    public var predicate: Predicate<T>?
    public var sortBy: [SortDescriptor<T>]
    public var fetchLimit: Int?
    public var fetchOffset: Int?
    public var includePendingChanges = true
    // Both are about how much is read at a time. Here all of a store is in memory.
    public var propertiesToFetch: [PartialKeyPath<T>] = []
    public var relationshipKeyPathsForPrefetching: [PartialKeyPath<T>] = []
    public init(predicate: Predicate<T>? = nil, sortBy: [SortDescriptor<T>] = []) {
        self.predicate = predicate
        self.sortBy = sortBy
    }
    /// Predicates are the same when they are written the same and hold the same values.
    public static func == (a: Self, b: Self) -> Bool {
        a.predicate.map { String(reflecting: $0) } == b.predicate.map { String(reflecting: $0) } && a.sortBy == b.sortBy && a.fetchLimit == b.fetchLimit
            && a.fetchOffset == b.fetchOffset && a.includePendingChanges == b.includePendingChanges && a.propertiesToFetch == b.propertiesToFetch
            && a.relationshipKeyPathsForPrefetching == b.relationshipKeyPathsForPrefetching
    }
}

public class ModelContext: Equatable {
    public static func == (a: ModelContext, b: ModelContext) -> Bool { a === b }
    public static let willSave = Notification.Name("SwiftData.ModelContext.willSave")
    public static let didSave = Notification.Name("SwiftData.ModelContext.didSave")
    // For the SwiftUI overlay. Re-fetch on this signal to include pending edits.
    public static let _apxModelsDidChange = Notification.Name("SwiftData.ModelContext.apxModelsDidChange")
    public enum NotificationKey: String {
        case insertedIdentifiers, updatedIdentifiers, deletedIdentifiers
    }

    private let store: ModelStore
    private let retainedContainer: ModelContainer?
    private weak var mainContainer: ModelContainer?
    public var container: ModelContainer {
        if let owner = retainedContainer ?? mainContainer { return owner }
        // A caller can keep only the main context. Restore a handle to the same store.
        let owner = ModelContainer(store: store, current: self)
        mainContainer = owner
        return owner
    }
    public var autosaveEnabled = false
    private var scheduled = false
    private var revision: Int
    private var snapshot: [PersistentIdentifier: Row]
    private var objects: [PersistentIdentifier: any PersistentModel] = [:]
    var dirty: Set<PersistentIdentifier> = []
    var deleted: Set<PersistentIdentifier> = []

    public init(_ container: ModelContainer) {
        store = container.store
        retainedContainer = container
        (revision, snapshot) = store.snapshot()
    }
    init(main: ModelContainer) {
        store = main.store
        retainedContainer = nil
        mainContainer = main
        autosaveEnabled = true
        (revision, snapshot) = store.snapshot()
        store.main = self
    }
    func hasSnapshot(_ id: PersistentIdentifier) -> Bool { snapshot[id] != nil }
    public var hasChanges: Bool { !dirty.isEmpty || !deleted.isEmpty }
    public var insertedModelsArray: [any PersistentModel] {
        dirty.compactMap { snapshot[$0] == nil && !deleted.contains($0) ? objects[$0] : nil }
    }
    public var changedModelsArray: [any PersistentModel] {
        dirty.compactMap { snapshot[$0] != nil && !deleted.contains($0) ? objects[$0] : nil }
    }
    public var deletedModelsArray: [any PersistentModel] { deleted.compactMap { objects[$0] } }

    private func materialize<Model: PersistentModel>(_ type: Model.Type, row: Row) -> any PersistentModel {
        let data = ObjectData<Model>(for: type)
        data.storage.row = row
        let model = type.init(backingData: data)
        data.storage.context = self
        return model
    }

    func lookup(_ id: PersistentIdentifier) -> (any PersistentModel)? {
        if deleted.contains(id) { return nil }
        if let object = objects[id] { return object }
        guard let row = snapshot[id], let type = store.types[id.entityName] else { return nil }
        let object = materialize(type, row: row)
        objects[id] = object
        return object
    }

    public func registeredModel<T: PersistentModel>(for id: PersistentIdentifier) -> T? { objects[id] as? T }

    public func model(for id: PersistentIdentifier) -> any PersistentModel {
        guard let object = lookup(id) else { invalid("model for an unknown identifier") }
        return object
    }

    public func insert<T: PersistentModel>(_ model: T) { register(model) }

    private func register(_ model: any PersistentModel) {
        let storage = model.storage
        let id = storage.row.id
        guard store.types[id.entityName] == type(of: model) else { invalid("unregistered model \(id.entityName)") }
        if let context = storage.context {
            guard context === self else { invalid("models from different contexts") }
            if deleted.remove(id) != nil { changed(id) }
            return
        }
        guard objects[id] == nil else { invalid("duplicate model identifier") }
        objects[id] = model
        storage.context = self
        let pending = storage.pending
        storage.pending.removeAll()
        for property in type(of: model).schemaMetadata {
            if let targets = pending[property.name] { connect(storage, property, targets) }
        }
        changed(id)
    }

    // Update the other end without calling the generated property's setter recursively.
    func connect(_ owner: Storage, _ property: Schema.PropertyMetadata, _ targets: [any PersistentModel]) {
        for target in targets { register(target) }
        let old = owner.row.links[property.name] ?? []
        let next = targets.map { $0.persistentModelID }
        owner.row.links[property.name] = next
        for id in Set(old).symmetricDifference(Set(next)) {
            guard let target = lookup(id) else { continue }
            guard let inverse = store.inverse(of: property, in: owner.row.id.entityName) else { continue }
            let sourceID = owner.row.id
            let other = target.storage
            var back = other.row.links[inverse.name] ?? []
            back.removeAll { $0 == sourceID }
            if next.contains(id) {
                if !inverse.isMany {
                    for prior in back {
                        lookup(prior)?.storage.row.links[property.name]?.removeAll { $0 == id }
                        changed(prior)
                    }
                    back.removeAll()
                }
                back.append(sourceID)
            }
            other.row.links[inverse.name] = back
            changed(id)
        }
        changed(owner.row.id)
    }

    public func delete<T: PersistentModel>(_ model: T) {
        guard model.modelContext === self else { invalid("deleting a model outside its context") }
        remove(model)
        // Nullify references from survivors, even for an implicit relationship without metadata.
        let ids = store.hasRelationships ? Set(snapshot.keys).union(objects.keys).subtracting(deleted) : []
        for id in ids {
            let links = objects[id]?.storage.row.links ?? snapshot[id]?.links ?? [:]
            for (field, values) in links where !deleted.isDisjoint(with: values) {
                guard let model = lookup(id) else { continue }
                model.storage.row.links[field] = values.filter { !deleted.contains($0) }
                changed(id)
            }
        }
        changed(model.persistentModelID)
    }

    private func remove(_ model: any PersistentModel) {
        guard deleted.insert(model.persistentModelID).inserted else { return }
        for property in type(of: model).schemaMetadata {
            guard let relationship = property.metadata as? Schema.Relationship else { continue }
            switch relationship.deleteRule {
            case .cascade:
                for target in model.storage.related(property.name) { remove(target) }
            case .noAction: unavailable("noAction deletion uses nullification")
            case .deny, .nullify: break
            }
        }
    }

    func changed(_ id: PersistentIdentifier) {
        dirty.insert(id)
        NotificationCenter.default.post(name: Self._apxModelsDidChange, object: self)
        if autosaveEnabled && !scheduled {
            scheduled = true
            DispatchQueue.main.async { [self] in
                scheduled = false
                guard autosaveEnabled && hasChanges else { return }
                do { try save(winning: true) } catch { unavailable("autosave failed: \(error)") }
            }
        }
    }

    public func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] {
        guard store.types[String(describing: T.self)] == T.self else { throw StoreError.invalidSchema }
        refresh()
        if !descriptor.includePendingChanges && hasChanges {
            let reader = ModelContext(container)
            return try reader.fetch(descriptor).compactMap { lookup($0.persistentModelID) as? T }
        }
        var result = Set(snapshot.keys).union(objects.keys).subtracting(deleted)
            .filter { $0.entityName == String(describing: T.self) }.sorted(by: PersistentIdentifier.inOrder).compactMap { lookup($0) as? T }
        if let predicate = descriptor.predicate { result = try result.filter { try predicate.evaluate($0) } }
        if !descriptor.sortBy.isEmpty { result.sort(using: descriptor.sortBy) }
        return Array(result.dropFirst(max(0, descriptor.fetchOffset ?? 0)).prefix(max(0, descriptor.fetchLimit ?? Int.max)))
    }

    public func fetchCount<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> Int {
        try fetch(descriptor).count
    }
    public func fetchIdentifiers<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [PersistentIdentifier] {
        try fetch(descriptor).map { $0.persistentModelID }
    }

    public func delete<T: PersistentModel>(model: T.Type, where predicate: Predicate<T>? = nil, includeSubclasses: Bool = true) throws {
        for object in try fetch(FetchDescriptor<T>(predicate: predicate)) where !object.isDeleted { delete(object) }
    }
    public func enumerate<T: PersistentModel>(_ fetch: FetchDescriptor<T>, batchSize: Int = 5000, allowEscapingMutations: Bool = false,
                                              block: (T) throws -> Void) throws {
        for object in try self.fetch(fetch) { try block(object) }
    }

    public func processPendingChanges() {}  // each change tells the other end at once
    public var undoManager: UndoManager? {
        didSet { if undoManager != nil { unavailable("a context does not register its changes with the undo manager") } }
    }

    public func save() throws { try save(winning: false) }
    // `winning`: nobody hears of a conflict with another context, which would keep this one from saving anything from then on. UNDOCUMENTED
    // is what wins; here the later one, as in Core Data's merge policy for properties.
    private func save(winning: Bool) throws {
        guard hasChanges else { return }
        NotificationCenter.default.post(name: Self.willSave, object: self)
        var edits: [PersistentIdentifier: Row] = [:]
        for id in dirty.subtracting(deleted) {
            guard let storage = objects[id]?.storage else { throw StoreError.invalidStore }
            if let error = storage.encodingErrors.values.first { throw error }
            edits[id] = storage.row
        }
        for id in deleted {
            if let model = objects[id] {
                for property in type(of: model).schemaMetadata
                    where (property.metadata as? Schema.Relationship)?.deleteRule == .deny {
                    guard model.storage.related(property.name).isEmpty else { throw StoreError.invalidRelationship }
                }
            }
        }
        let known = Set(snapshot.keys)
        let (latest, replaced) = try store.commit(edits, deleting: deleted, basedOn: snapshot, winning: winning)
        let saved = Set(dirty.subtracting(deleted).map { replaced[$0] ?? $0 }).filter { latest.1[$0] != nil }, gone = deleted.intersection(known)
        let changes: [AnyHashable: Any] = [
            NotificationKey.insertedIdentifiers.rawValue: saved.subtracting(known).subtracting(replaced.values),
            NotificationKey.updatedIdentifiers.rawValue: saved.intersection(known).union(replaced.values),
            NotificationKey.deletedIdentifiers.rawValue: gone
        ]
        apply(latest, replaced: replaced)
        NotificationCenter.default.post(name: Self.didSave, object: self, userInfo: changes)
        // The main context has it in the next turn, so that what a screen shows is not old until something fetches.
        DispatchQueue.main.async { [store, own = ObjectIdentifier(self)] in if let main = store.main, ObjectIdentifier(main) != own { main.refresh() } }
    }

    // Refresh already registered objects in place, including rows that another context
    // changed or removed while our own edits were pending.
    private func apply(_ latest: (Int, [PersistentIdentifier: Row]), replaced: [PersistentIdentifier: PersistentIdentifier] = [:]) {
        (revision, snapshot) = latest
        // A new model that repeated a unique value was saved into the one that had it, and stands for that from now on.
        for (id, kept) in replaced where objects[kept] == nil {
            objects[kept] = objects.removeValue(forKey: id)
        }
        for (id, object) in objects {
            if let row = snapshot[id] {
                object.storage.replace(row)
            } else {
                object.storage.context = nil
                objects.removeValue(forKey: id)
            }
        }
        dirty.removeAll()
        deleted.removeAll()
    }

    // Takes in what others saved, but for the rows that are changed here: those stay on what they were read as, so that a
    // conflict is still found when they are saved.
    private func refresh() {
        let (latest, rows) = store.snapshot()
        guard latest != revision else { return }
        guard hasChanges else { return rollback() }
        let edited = dirty.union(deleted)
        var next = rows
        for id in edited { next[id] = snapshot[id] }
        (revision, snapshot) = (latest, next)
        for (id, object) in objects where !edited.contains(id) {
            if let row = next[id] { object.storage.replace(row) } else {
                object.storage.context = nil
                objects.removeValue(forKey: id)
            }
        }
    }

    public func rollback() {
        apply(store.snapshot())
        NotificationCenter.default.post(name: Self._apxModelsDidChange, object: self)
    }

    public func transaction(block: () throws -> Void) throws {
        do {
            try block()
            try save()
        } catch {
            rollback()
            throw error
        }
    }
}
