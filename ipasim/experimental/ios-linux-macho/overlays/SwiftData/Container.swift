import Foundation

/// What describes a store. ModelConfiguration is the only one that a container opens here: `DataStore`, with which apps bring stores of their own, is not there.
public protocol DataStoreConfiguration: Hashable {
    var name: String { get }
    var schema: Schema? { get }
}
public struct ModelConfiguration: DataStoreConfiguration, Identifiable, CustomDebugStringConvertible, Sendable {
    /// UNDOCUMENTED: what tells two of them apart.
    public static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.url == b.url && a.schema === b.schema && a.isStoredInMemoryOnly == b.isStoredInMemoryOnly && a.allowsSave == b.allowsSave
    }
    public func hash(into h: inout Hasher) { h.combine(name); h.combine(url) }
    public var id: String { name }
    public var debugDescription: String {
        "ModelConfiguration(name: \(name), url: \(url), isStoredInMemoryOnly: \(isStoredInMemoryOnly), allowsSave: \(allowsSave), schema: \(schema.map { "\($0)" } ?? "nil"))"
    }

    public struct CloudKitDatabase: Sendable {
        public static let automatic = Self()
        public static let none = Self()
        public static func `private`(_ privateDBName: String) -> Self {
            unavailable("iCloud: the store \(privateDBName) stays on this machine")
            return Self()
        }
    }
    public struct GroupContainer: Sendable {
        var group: String?
        public static let automatic = Self()
        public static let none = Self()
        public static func identifier(_ groupName: String) -> Self { Self(group: groupName) }
    }

    public let name: String
    public let schema: Schema?
    public let url: URL
    public let isStoredInMemoryOnly, allowsSave: Bool

    public init(isStoredInMemoryOnly: Bool = false) {
        self.init(nil, isStoredInMemoryOnly: isStoredInMemoryOnly)
    }

    public init(_ name: String? = nil, schema: Schema? = nil, isStoredInMemoryOnly: Bool = false, allowsSave: Bool = true,
                groupContainer: GroupContainer = .automatic, cloudKitDatabase: CloudKitDatabase = .automatic) {
        self.name = name ?? "default"
        self.schema = schema
        self.isStoredInMemoryOnly = isStoredInMemoryOnly
        self.allowsSave = allowsSave
        let shared = groupContainer.group.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        url = (shared ?? URL(fileURLWithPath: NSHomeDirectory())).appendingPathComponent("Library/Application Support")
            .appendingPathComponent((name ?? "default") + ".apx-swiftdata")
    }

    public init(_ name: String? = nil, schema: Schema? = nil, url: URL, allowsSave: Bool = true,
                cloudKitDatabase: CloudKitDatabase = .automatic) {
        self.name = name ?? url.deletingPathExtension().lastPathComponent
        self.schema = schema
        self.url = url
        self.isStoredInMemoryOnly = false
        self.allowsSave = allowsSave
    }
}

public struct SwiftDataError: Error, Hashable {
    let kind: String
    // The only one that this module throws.
    public static let loadIssueModelContainer = SwiftDataError(kind: "loadIssueModelContainer")
}

enum StoreError: Error {
    case unsupportedConfiguration, invalidStore, invalidSchema, conflict, readOnly, invalidRelationship, duplicateAttribute, migration
}

private struct Archive: Codable {
    let format: String
    let version: Schema.Version
    var entities: [String: [String: String]]
    let rows: [Row]
}

// Keep model objects local to their context. Only value snapshots cross contexts.
// Disk stores use the runner's own versioned format. Never rewrite a foreign or newer file.
public class ModelContainer: Equatable, @unchecked Sendable {
    public static func == (a: ModelContainer, b: ModelContainer) -> Bool { a === b }
    let store: ModelStore
    public var schema: Schema { store.schema }
    public var configurations: Set<ModelConfiguration> { [store.configuration] }

    // Keep the main context alive even with autosave off. A context retained by a caller
    // outlives this wrapper through its store, without a context -> container -> context cycle.
    private var current: ModelContext?
    @MainActor public var mainContext: ModelContext {
        if let current { return current }
        let context = ModelContext(main: self)
        current = context
        return context
    }

    init(store: ModelStore, current: ModelContext) {
        self.store = store
        self.current = current
    }

    public convenience init(for types: any PersistentModel.Type..., migrationPlan: (any SchemaMigrationPlan.Type)? = nil,
                            configurations: ModelConfiguration...) throws {
        try self.init(for: Schema(types), migrationPlan: migrationPlan, configurations: configurations)
    }

    public convenience init(for schema: Schema, migrationPlan: (any SchemaMigrationPlan.Type)? = nil,
                            configurations: ModelConfiguration...) throws {
        try self.init(for: schema, migrationPlan: migrationPlan, configurations: configurations)
    }

    public init(for schema: Schema, migrationPlan: (any SchemaMigrationPlan.Type)? = nil,
                configurations: [ModelConfiguration]) throws {
        store = try Self.open(schema, configurations, migrationPlan)
    }
    /// For stores of any kind, of which one kind is here.
    public init(for schema: Schema, configurations: [any DataStoreConfiguration]) throws {
        store = try Self.open(schema, configurations, nil)
    }
    private static func open(_ schema: Schema, _ all: [any DataStoreConfiguration], _ plan: (any SchemaMigrationPlan.Type)?) throws -> ModelStore {
        guard all.count < 2 else {
            unavailable("multiple configurations")
            throw StoreError.unsupportedConfiguration
        }
        guard let configuration = (all.first ?? ModelConfiguration()) as? ModelConfiguration else {
            unavailable("a store of the app's own")
            throw StoreError.unsupportedConfiguration
        }
        do { return try ModelStore(schema, configuration: configuration, plan: plan) } catch let error as StoreError {
            unavailable("the store cannot be opened (\(error))")
            throw SwiftDataError.loadIssueModelContainer
        }
    }

    init(step store: ModelStore) { self.store = store }

    public func deleteAllData() { erase() }
    public func erase() {
        do { try store.erase() } catch { unavailable("the data could not be deleted: \(error)") }
    }
}

private struct Inverse {
    let name: String, isMany: Bool
}
private typealias Rows = [PersistentIdentifier: Row]

private func encoded(_ value: Any?) -> Data? {
    guard let value = value as? any Encodable else { return nil }
    return try? JSONEncoder().encode(value)
}
private func isMany(_ property: Schema.PropertyMetadata) -> Bool {
    type(of: property.keypath).valueType is any RelationshipCollection.Type
}

final class ModelStore {
    let schema: Schema
    let types: [String: any PersistentModel.Type]
    let configuration: ModelConfiguration
    private let entities: [String: [String: String]]
    private let inverses: [String: [String: Inverse]]
    private var rows: Rows = [:]
    private var stamp: Stamp?  // of the file that `rows` came from
    private var revision = 0
    weak var main: ModelContext?  // of the container that has one; used on the main thread
    private let lock = NSLock()
    private static let diskLock = NSRecursiveLock()  // a migration opens stores of its own
    private static let format = "apksim.swiftdata.1"

    // A save replaces the file, so another one has another inode.
    private struct Stamp: Equatable {
        let inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int
        init?(_ url: URL) {
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            inode = UInt64(info.st_ino)
            size = Int64(info.st_size)
            seconds = Int(info.st_mtimespec.tv_sec)
            nanoseconds = Int(info.st_mtimespec.tv_nsec)
        }
    }

    private init(_ schema: Schema, configuration: ModelConfiguration, rows: Rows) throws {
        self.schema = schema
        self.configuration = configuration
        self.rows = rows
        var byName: [String: any PersistentModel.Type] = [:]
        var entities: [String: [String: String]] = [:]
        for type in schema.types {
            let name = String(describing: type)
            guard byName[name] == nil else { throw StoreError.invalidSchema }
            byName[name] = type
            var attributes: [String: String] = [:]
            for p in type.schemaMetadata {
                guard attributes[p.name] == nil else { throw StoreError.invalidSchema }
                attributes[p.name] = Schema.describe(Swift.type(of: p.keypath).valueType)
            }
            entities[name] = attributes
        }
        self.types = byName
        self.entities = entities
        inverses = Self.pairs(byName)
    }

    convenience init(_ schema: Schema, configuration: ModelConfiguration, plan: (any SchemaMigrationPlan.Type)?) throws {
        try self.init(schema, configuration: configuration, rows: [:])
        guard !configuration.isStoredInMemoryOnly else { return }
        guard configuration.url.isFileURL else { throw StoreError.unsupportedConfiguration }
        Self.diskLock.lock()
        defer { Self.diskLock.unlock() }
        stamp = Stamp(configuration.url)
        guard let archive = try read() else { return }
        rows = Dictionary(archive.rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard rows.count == archive.rows.count else { throw StoreError.invalidStore }
        if archive.entities != entities {
            rows = try migrate(rows, from: archive.entities, plan: plan)
            try validate(rows)
            if configuration.allowsSave { try write(rows) }  // else the file stays as it is, and is migrated each time
        } else { try validate(rows) }
    }

    // ---- The model ----

    // Which property is the other end of each relationship. What a model says with `inverse:` holds for both ends. Otherwise
    // two properties belong together when each is the only one left that leads from its model to the other.
    private static func pairs(_ types: [String: any PersistentModel.Type]) -> [String: [String: Inverse]] {
        struct End { let entity: String, target: String, property: Schema.PropertyMetadata }
        var ends: [End] = []
        for (name, type) in types.sorted(by: { $0.key < $1.key }) {
            for property in type.schemaMetadata {
                let value = Swift.type(of: property.keypath).valueType
                let target = value as? any PersistentModel.Type ?? (value as? RelationshipTarget.Type)?.target
                    ?? (value as? any RelationshipCollection.Type)?.elementModel
                if let target { ends.append(End(entity: name, target: String(describing: target), property: property)) }
            }
        }
        var found: [String: [String: Inverse]] = [:]
        func join(_ a: End, _ b: End) {
            found[a.entity, default: [:]][a.property.name] = Inverse(name: b.property.name, isMany: isMany(b.property))
            found[b.entity, default: [:]][b.property.name] = Inverse(name: a.property.name, isMany: isMany(a.property))
        }
        for end in ends {
            guard let path = (end.property.metadata as? Schema.Relationship)?.inverseKeyPath else { continue }
            if let other = ends.first(where: { $0.entity == end.target && $0.property.keypath == path }) { join(end, other) }
        }
        let open = ends.filter { found[$0.entity]?[$0.property.name] == nil }
        for end in open {
            let there = open.filter { $0.entity == end.target && $0.target == end.entity && !($0.entity == end.entity && $0.property.name == end.property.name) }
            let here = open.filter { $0.entity == end.entity && $0.target == end.target }
            if there.count == 1, here.count == (end.entity == end.target ? 2 : 1) { join(end, there[0]) }
        }
        return found
    }

    var hasRelationships: Bool { entities.values.contains { $0.values.contains { $0.contains("relationship") } } }
    func inverse(of property: Schema.PropertyMetadata, in entity: String) -> (name: String, isMany: Bool)? {
        inverses[entity]?[property.name].map { ($0.name, $0.isMany) }
    }

    // ---- The file ----

    private func read() throws -> Archive? {
        guard FileManager.default.fileExists(atPath: configuration.url.path) else { return nil }
        let data = try Data(contentsOf: configuration.url)
        if data.isEmpty { return nil }  // an empty file is an empty store, as it is for SQLite
        var archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.format == Self.format else { throw StoreError.invalidStore }
        // Stores of older builds have the addresses of local types in them.
        archive.entities = archive.entities.mapValues { $0.mapValues(Schema.plain) }
        return archive
    }

    private func write(_ rows: Rows) throws {
        let archive = Archive(format: Self.format, version: schema.version, entities: entities, rows: Array(rows.values))
        let url = configuration.url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(archive).write(to: url, options: .atomic)
        stamp = Stamp(url)
    }

    // Under both locks. Another container, or another process, may have saved since.
    private func catchUp() throws {
        guard !configuration.isStoredInMemoryOnly else { return }
        let now = Stamp(configuration.url)
        guard now != stamp else { return }
        guard let archive = try read(), archive.entities == entities else { throw StoreError.conflict }
        rows = Dictionary(archive.rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        try validate(rows)
        stamp = now
        revision += 1
    }

    func snapshot() -> (Int, [PersistentIdentifier: Row]) {
        lock.lock()
        Self.diskLock.lock()
        defer { Self.diskLock.unlock(); lock.unlock() }
        do { try catchUp() } catch { unavailable("a store that is open was replaced by something else: \(error)") }
        return (revision, rows)
    }

    func erase() throws {
        lock.lock()
        Self.diskLock.lock()
        defer { Self.diskLock.unlock(); lock.unlock() }
        if !configuration.isStoredInMemoryOnly { try write([:]) }
        rows = [:]
        revision += 1
    }

    // ---- Migration ----

    private func migrate(_ rows: Rows, from old: [String: [String: String]], plan: (any SchemaMigrationPlan.Type)?) throws -> Rows {
        guard let plan else { return try convert(rows, from: old) }
        let memory = ModelConfiguration(isStoredInMemoryOnly: true)
        let versions = try plan.schemas.map { try ModelStore(Schema(versionedSchema: $0), configuration: memory, rows: [:]) }
        guard let start = versions.firstIndex(where: { $0.entities == old }) else { return try convert(rows, from: old) }
        var rows = rows, at = plan.schemas[start].versionIdentifier, step = versions[start]
        func run(_ work: ((ModelContext) throws -> Void)?, on store: ModelStore) throws {
            guard let work else { return }
            let context = ModelContext(ModelContainer(step: store))
            try work(context)
            if context.hasChanges { try context.save() }
        }
        for stage in plan.stages {
            let from: any VersionedSchema.Type, to: any VersionedSchema.Type
            var before, after: ((ModelContext) throws -> Void)?
            switch stage {
            case let .lightweight(a, b): (from, to) = (a, b)
            case let .custom(a, b, will, did): (from, to, before, after) = (a, b, will, did)
            }
            guard from.versionIdentifier == at else { continue }
            step.rows = rows
            try run(before, on: step)
            let next = try ModelStore(Schema(versionedSchema: to), configuration: memory, rows: [:])
            next.rows = try next.convert(step.rows, from: step.entities)
            try run(after, on: next)
            (rows, at, step) = (next.rows, to.versionIdentifier, next)
        }
        return try convert(rows, from: step.entities)
    }

    // What needs no code of the app: models and properties that are gone, new ones that are optional or have a default,
    // new names that `originalName` tells, and properties that became optional or to-many.
    private func convert(_ rows: Rows, from old: [String: [String: String]]) throws -> Rows {
        var result: Rows = [:]
        var plans: [String: [(String, String?, Data?)]] = [:]  // the property, where it was, or what it starts with
        for (entity, type) in types {
            guard let before = old[entity] else { continue }
            plans[entity] = try type.schemaMetadata.map { p in
                let original = (p.metadata as? Schema.Attribute)?.originalName ?? (p.metadata as? Schema.Relationship)?.originalName
                let now = entities[entity]![p.name]!
                if let source = before[p.name] != nil ? p.name : original, let then = before[source] {
                    let target = now.split(separator: " ").last ?? ""
                    let related = now.contains("relationship") && (now == "relationships \(target)" || now.hasPrefix("optional"))
                    guard then == now || now == "Swift.Optional<\(then)>" || (now.contains("relationship") && !then.contains("relationship"))
                        || (related && then.contains("relationship") && !then.hasPrefix("relationships") && then.hasSuffix(" " + target)) else {
                        unavailable("migration of \(entity).\(p.name) from \(then) to \(now)")
                        throw StoreError.migration
                    }
                    return (p.name, source, nil)
                }
                let start = encoded(p.defaultValue)
                guard start != nil || Schema.isOptional(Swift.type(of: p.keypath).valueType) || isMany(p) else {
                    unavailable("migration: the new property \(entity).\(p.name) is not optional and has no default")
                    throw StoreError.migration
                }
                return (p.name, nil, now.contains("relationship") ? nil : start)
            }
        }
        for (id, row) in rows {
            guard let plan = plans[id.entityName] else { continue }
            var next = Row(id: id)
            for (name, source, start) in plan {
                next.attributes[name] = source.flatMap { row.attributes[$0] } ?? start
                next.links[name] = source.flatMap { row.links[$0] }?.filter { rows[$0] != nil && plans[$0.entityName] != nil }
            }
            result[id] = next
        }
        return result
    }

    // ---- Saving ----

    // The rows with the same value in a property that has to be unique. Any number of them may have none.
    private func duplicates(_ rows: Rows) -> (PersistentIdentifier, PersistentIdentifier, String)? {
        for (entity, type) in types {
            for property in type.schemaMetadata {
                guard let attribute = property.metadata as? Schema.Attribute, attribute.options.contains(.unique) else { continue }
                var seen: [Data: PersistentIdentifier] = [:]
                for (id, row) in rows where id.entityName == entity {
                    guard let data = row.attributes[property.name], data != Data("null".utf8) else { continue }
                    guard let other = seen.updateValue(id, forKey: data) else { continue }
                    return PersistentIdentifier.inOrder(id, other) ? (id, other, property.name) : (other, id, property.name)
                }
            }
        }
        return nil
    }

    private func validate(_ rows: Rows) throws {
        if let (id, _, key) = duplicates(rows) {
            unavailable("two saved models with the same unique value in \(id.entityName).\(key)")
            throw StoreError.duplicateAttribute
        }
        for (id, row) in rows {
            let name = id.entityName
            guard let type = types[name], let fields = entities[name],
                  row.attributes.keys.allSatisfy({ fields[$0] != nil && row.links[$0] == nil }),
                  row.links.keys.allSatisfy({ fields[$0] != nil }) else { throw StoreError.invalidStore }
            for property in type.schemaMetadata {
                let links = row.links[property.name] ?? []
                guard links.allSatisfy({ rows[$0] != nil }) else { throw StoreError.invalidRelationship }
                if let relation = property.metadata as? Schema.Relationship {
                    // The unbounded @Relationship in CheckSwiftDataModel passes 0 for both counts.
                    let maximum = relation.maximumModelCount ?? 0
                    if links.count < (relation.minimumModelCount ?? 0) || (maximum > 0 && links.count > maximum) {
                        throw StoreError.invalidRelationship
                    }
                }
            }
        }
    }

    // A row that others changed too: each property has the value of the side that changed it. Members that both sides gave to one
    // collection are all kept: the other end of each says the same. A property that both changed is a conflict, unless `mine` wins.
    private func merge(_ edit: Row, original: Row, current: Row, winning: Bool) throws -> Row {
        var result = edit
        for name in Set(edit.attributes.keys).union(current.attributes.keys) {
            let was = original.attributes[name], mine = edit.attributes[name], theirs = current.attributes[name]
            if theirs == was || theirs == mine { continue }
            if mine == was { result.attributes[name] = theirs } else if !winning { throw StoreError.conflict }
        }
        for property in types[edit.id.entityName]?.schemaMetadata ?? [] {
            let name = property.name
            let was = original.links[name] ?? [], mine = edit.links[name] ?? [], theirs = current.links[name] ?? []
            if theirs == was || theirs == mine { continue }
            if mine == was { result.links[name] = theirs; continue }
            guard isMany(property) else {
                guard winning else { throw StoreError.conflict }
                continue
            }
            result.links[name] = theirs.filter { !was.contains($0) || mine.contains($0) } + mine.filter { !was.contains($0) && !theirs.contains($0) }
        }
        return result
    }

    // The new model `id` goes into the one that has its unique value already, as documented for `.unique`. GUESS: an empty
    // relationship of the new one leaves the old one's.
    private func fold(_ id: PersistentIdentifier, into kept: PersistentIdentifier, _ rows: inout Rows) {
        guard let new = rows.removeValue(forKey: id), var row = rows[kept] else { return }
        row.attributes.merge(new.attributes) { $1 }
        for property in types[kept.entityName]?.schemaMetadata ?? [] {
            guard let links = new.links[property.name], !links.isEmpty else { continue }
            let old = row.links[property.name] ?? []
            row.links[property.name] = isMany(property) ? old + links.filter { !old.contains($0) } : links
            guard let inverse = inverses[kept.entityName]?[property.name] else { continue }
            for other in Set(old).subtracting(row.links[property.name]!) { rows[other]?.links[inverse.name]?.removeAll { $0 == kept } }
        }
        rows[kept] = row
        for (other, value) in rows {
            for (name, links) in value.links where links.contains(id) {
                var seen = Set<PersistentIdentifier>()
                rows[other]!.links[name] = links.map { $0 == id ? kept : $0 }.filter { seen.insert($0).inserted }
            }
        }
    }

    // Also tells which new models were saved as others. With `winning` there is no conflict with another context: what is changed or
    // deleted here stands, and what is deleted there stays deleted.
    func commit(_ edits: [PersistentIdentifier: Row], deleting: Set<PersistentIdentifier>, basedOn original: [PersistentIdentifier: Row], winning: Bool)
        throws -> ((Int, [PersistentIdentifier: Row]), [PersistentIdentifier: PersistentIdentifier]) {
        lock.lock()
        Self.diskLock.lock()
        defer { Self.diskLock.unlock(); lock.unlock() }
        guard configuration.allowsSave else { throw StoreError.readOnly }
        try catchUp()
        // Compare only the rows the caller will change, under the same lock as the write.
        // Replacing an old snapshot wholesale would erase another context's inserts.
        var next = rows
        for id in deleting {
            guard winning || rows[id]?.attributes == original[id]?.attributes || rows[id] == nil else { throw StoreError.conflict }
            next[id] = nil
        }
        for (id, row) in edits {
            guard let was = original[id] else { next[id] = row; continue }
            guard let current = rows[id] else {
                guard winning else { throw StoreError.conflict }
                continue
            }
            next[id] = current == was ? row : try merge(row, original: was, current: current, winning: winning)
        }
        // Where a link to one won over another's, the model that lost it does not list this one any more.
        for (id, row) in edits where winning && rows[id] != nil {
            for (name, links) in rows[id]!.links {
                guard let inverse = inverses[id.entityName]?[name] else { continue }
                for other in links where next[id]?.links[name]?.contains(other) != true && row.links[name] != nil {
                    next[other]?.links[inverse.name]?.removeAll { $0 == id }
                }
            }
        }
        // Others may have deleted what a changed row refers to, or added to what is deleted here.
        for (id, row) in next {
            for (name, links) in row.links where !links.allSatisfy({ next[$0] != nil }) {
                next[id]!.links[name] = links.filter { next[$0] != nil }
            }
        }
        var replaced: [PersistentIdentifier: PersistentIdentifier] = [:]
        while let (first, second, key) = duplicates(next) {
            // The one that is new goes into the other; of two new ones the later does.
            let id = rows[second] == nil ? second : first, kept = id == second ? first : second
            guard rows[id] == nil else {
                unavailable("two saved models with the same unique value in \(id.entityName).\(key)")
                throw StoreError.duplicateAttribute
            }
            fold(id, into: kept, &next)
            for (new, old) in replaced where old == id { replaced[new] = kept }
            replaced[id] = kept
        }
        try validate(next)
        if !configuration.isStoredInMemoryOnly { try write(next) }
        rows = next
        revision += 1
        return ((revision, rows), replaced)
    }
}
