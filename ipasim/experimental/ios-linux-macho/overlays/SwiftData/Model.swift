import Foundation
import Observation

@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)
func unavailable(_ reason: String) {
    gap("SwiftData: " + reason)
}

func invalid(_ reason: String) -> Never {
    unavailable(reason)
    fatalError(reason)
}

public protocol PersistentModel: AnyObject, Observable, Hashable, Identifiable {
    associatedtype Root: PersistentModel = Self
    static var schemaMetadata: [Schema.PropertyMetadata] { get }
    var persistentBackingData: any BackingData<Self> { get set }
    init(backingData: any BackingData<Self>)
}

public protocol BackingData<Model> {
    associatedtype Model: PersistentModel
    init(for modelType: Model.Type)
    var metadata: Any { get }
    var persistentModelID: PersistentIdentifier? { get set }

    func getValue<Value: Decodable>(forKey: KeyPath<Model, Value>) -> Value
    func setValue<Value: Encodable>(forKey: KeyPath<Model, Value>, to: Value)
    func getValue<Value: PersistentModel>(forKey: KeyPath<Model, Value>) -> Value
    func setValue<Value: PersistentModel>(forKey: KeyPath<Model, Value>, to: Value)
    func getValue<Value: PersistentModel>(forKey: KeyPath<Model, Value?>) -> Value?
    func setValue<Value: PersistentModel>(forKey: KeyPath<Model, Value?>, to: Value?)
    func getValue<Value: RelationshipCollection, OtherModel>(forKey: KeyPath<Model, Value>) -> Value
        where OtherModel == Value.PersistentElement
    func setValue<Value: RelationshipCollection, OtherModel>(forKey: KeyPath<Model, Value>, to: Value)
        where OtherModel == Value.PersistentElement
}

extension PersistentModel {
    public static func createBackingData<P: PersistentModel>() -> some BackingData<P> {
        ObjectData<P>(for: P.self)
    }

    var storage: Storage {
        guard let data = persistentBackingData as? ObjectData<Self> else { invalid("custom backing data") }
        return data.storage
    }

    public var persistentModelID: PersistentIdentifier {
        guard let id = persistentBackingData.persistentModelID else { invalid("a model without an identifier") }
        return id
    }
    public var id: PersistentIdentifier { persistentModelID }
    public var modelContext: ModelContext? { storage.context }
    public var hasChanges: Bool { modelContext?.dirty.contains(persistentModelID) == true || isDeleted }
    public var isDeleted: Bool { modelContext?.deleted.contains(persistentModelID) == true }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.persistentModelID == rhs.persistentModelID }
    public func hash(into hasher: inout Hasher) { hasher.combine(persistentModelID) }

    public func getValue<Value: Decodable>(forKey key: KeyPath<Self, Value>) -> Value {
        persistentBackingData.getValue(forKey: key)
    }
    public func setValue<Value: Encodable>(forKey key: KeyPath<Self, Value>, to value: Value) {
        persistentBackingData.setValue(forKey: key, to: value)
    }
    public func getValue<Value: PersistentModel>(forKey key: KeyPath<Self, Value>) -> Value {
        persistentBackingData.getValue(forKey: key)
    }
    public func setValue<Value: PersistentModel>(forKey key: KeyPath<Self, Value>, to value: Value) {
        persistentBackingData.setValue(forKey: key, to: value)
    }
    public func getValue<Value: PersistentModel>(forKey key: KeyPath<Self, Value?>) -> Value? {
        persistentBackingData.getValue(forKey: key)
    }
    public func setValue<Value: PersistentModel>(forKey key: KeyPath<Self, Value?>, to value: Value?) {
        persistentBackingData.setValue(forKey: key, to: value)
    }
    public func getValue<Value: RelationshipCollection, OtherModel>(forKey key: KeyPath<Self, Value>) -> Value
        where OtherModel == Value.PersistentElement {
        persistentBackingData.getValue(forKey: key)
    }
    public func setValue<Value: RelationshipCollection, OtherModel>(forKey key: KeyPath<Self, Value>, to value: Value)
        where OtherModel == Value.PersistentElement {
        persistentBackingData.setValue(forKey: key, to: value)
    }
}

// Store the values by schema name. A key path is meaningful only for the life of this process.
// A detached graph owns its related objects. Once inserted, the context owns each object once,
// and relationships are just identifiers, including both sides of a cycle.
struct Row: Codable, Equatable {
    var id: PersistentIdentifier
    var attributes: [String: Data] = [:]
    var links: [String: [PersistentIdentifier]] = [:]
}

final class Storage {
    weak var context: ModelContext?
    var row: Row
    var pending: [String: [any PersistentModel]] = [:]
    var encodingErrors: [String: Error] = [:]
    var decoded: [String: Any] = [:]  // attributes that were read or set since the row came

    func replace(_ row: Row) {
        guard row != self.row || !encodingErrors.isEmpty else { return }
        self.row = row
        encodingErrors.removeAll()
        decoded.removeAll()
    }

    init(_ type: any PersistentModel.Type) { row = Row(id: PersistentIdentifier(type)) }

    func related(_ name: String) -> [any PersistentModel] {
        if let pending = pending[name] { return pending }
        guard let context else { return [] }
        return (row.links[name] ?? []).compactMap { context.lookup($0) }
    }

    func relate(_ property: Schema.PropertyMetadata, _ models: [any PersistentModel]) {
        if let context {
            context.connect(self, property, models)
        } else {
            pending[property.name] = models
        }
    }
}

final class ObjectData<Model: PersistentModel>: BackingData {
    let storage: Storage
    let properties: [Schema.PropertyMetadata]
    init(for modelType: Model.Type) {
        storage = Storage(modelType)
        properties = modelType.schemaMetadata
    }

    var metadata: Any { properties }
    var persistentModelID: PersistentIdentifier? {
        get { storage.row.id }
        set {
            guard let id = newValue, storage.context == nil else { invalid("changing a registered identifier") }
            storage.row.id = id
        }
    }

    private func property(_ key: AnyKeyPath) -> Schema.PropertyMetadata {
        guard let property = properties.first(where: { $0.keypath == key }) else { invalid("unknown property in \(Model.self)") }
        return property
    }

    func getValue<Value: Decodable>(forKey key: KeyPath<Model, Value>) -> Value {
        let p = property(key)
        // Not `as?` on the subscript itself, which finds nil in a missing key when Value is optional.
        if let known = storage.decoded[p.name], let value = known as? Value { return value }
        if let bytes = storage.row.attributes[p.name] {
            do {
                let value = try JSONDecoder().decode(Value.self, from: bytes)
                storage.decoded[p.name] = value
                return value
            } catch { invalid("cannot decode \(Model.self).\(p.name): \(error)") }
        }
        if p.defaultValue == nil, let empty = Value.self as? ExpressibleByNilLiteral.Type { return empty.init(nilLiteral: ()) as! Value }
        guard let value = p.defaultValue as? Value else { invalid("missing value for \(Model.self).\(p.name)") }
        return value
    }

    func setValue<Value: Encodable>(forKey key: KeyPath<Model, Value>, to value: Value) {
        let name = property(key).name
        do {
            storage.row.attributes[name] = try JSONEncoder().encode(value)
            storage.encodingErrors[name] = nil
            storage.decoded[name] = value
        } catch {
            storage.encodingErrors[name] = error
            unavailable("cannot encode \(Model.self).\(name): \(error)")
        }
        storage.context?.changed(storage.row.id)
    }

    func getValue<Value: PersistentModel>(forKey key: KeyPath<Model, Value>) -> Value {
        let p = property(key)
        guard let model = storage.related(p.name).first as? Value else { invalid("missing relationship \(p.name)") }
        return model
    }
    func setValue<Value: PersistentModel>(forKey key: KeyPath<Model, Value>, to value: Value) {
        storage.relate(property(key), [value])
    }
    func getValue<Value: PersistentModel>(forKey key: KeyPath<Model, Value?>) -> Value? {
        storage.related(property(key).name).first as? Value
    }
    func setValue<Value: PersistentModel>(forKey key: KeyPath<Model, Value?>, to value: Value?) {
        storage.relate(property(key), value.map { [$0] } ?? [])
    }
    func getValue<Value: RelationshipCollection, OtherModel>(forKey key: KeyPath<Model, Value>) -> Value
        where OtherModel == Value.PersistentElement {
        let name = property(key).name
        // An unset optional collection stays nil until the first save. Once
        // materialized, the absence of links reads as an empty collection.
        if storage.pending[name] == nil, storage.row.links[name] == nil,
           storage.context?.hasSnapshot(storage.row.id) != true,
           let empty = Optional<[OtherModel]>.none as Any as? Value {
            return empty
        }
        guard let models = storage.related(name) as? [OtherModel], let value = models as? Value else {
            invalid("relationship collection \(Value.self)")
        }
        return value
    }
    func setValue<Value: RelationshipCollection, OtherModel>(forKey key: KeyPath<Model, Value>, to value: Value)
        where OtherModel == Value.PersistentElement {
        guard let models = value as? [OtherModel]? else { invalid("relationship collection \(Value.self)") }
        let field = property(key)
        if models == nil, storage.pending[field.name] == nil, storage.row.links[field.name] == nil { return }
        storage.relate(field, models ?? [])
    }
}
