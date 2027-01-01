// The public model types used by the @Model code that Xcode puts in an application.
// The runner imports these symbols at run time. There is no macro plug-in in this module.
import Foundation

public final class Schema: @unchecked Sendable {
    public struct Version: Hashable, Codable, Comparable, CustomStringConvertible, Sendable {
        public let major, minor, patch: Int
        public init(_ major: Int, _ minor: Int, _ patch: Int) {
            self.major = major
            self.minor = minor
            self.patch = patch
        }
        public static func < (a: Self, b: Self) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }
        public var description: String { "\(major).\(minor).\(patch)" }
    }

    public struct PropertyMetadata {
        public let name: String
        public let keypath: AnyKeyPath
        public let defaultValue: Any?
        public let metadata: (any SchemaProperty)?
        public init(name: String, keypath: AnyKeyPath, defaultValue: Any? = nil, metadata: (any SchemaProperty)? = nil) {
            self.name = name
            self.keypath = keypath
            self.defaultValue = defaultValue
            self.metadata = metadata
        }
    }

    public class Attribute: SchemaProperty, CustomDebugStringConvertible, @unchecked Sendable {
        public struct Option: Hashable, Codable, CustomDebugStringConvertible, Sendable {
            private let flag: Int
            public static let unique = Self(flag: 1)
            // About where and how a store keeps the value, which nothing shows.
            public static let externalStorage = Self(flag: 2)
            public static let allowsCloudEncryption = Self(flag: 3)
            public static let preserveValueOnDeletion = Self(flag: 4)
            public static var spotlight: Self {
                unavailable("Attribute.Option.spotlight: nothing is indexed")
                return Self(flag: 5)
            }
            public static var ephemeral: Self {
                unavailable("Attribute.Option.ephemeral: the value is saved")
                return Self(flag: 6)
            }
            private static let names = ["unique", "externalStorage", "allowsCloudEncryption", "preserveValueOnDeletion", "spotlight", "ephemeral"]
            public var debugDescription: String { Self.names[flag - 1] }
            // UNDOCUMENTED: what is written. Here the option's name.
            public func encode(to encoder: any Encoder) throws {
                var c = encoder.singleValueContainer()
                try c.encode(debugDescription)
            }
            public init(from decoder: any Decoder) throws {
                let c = try decoder.singleValueContainer(), name = try c.decode(String.self)
                guard let at = Self.names.firstIndex(of: name) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "no option \(name)") }
                self.init(flag: at + 1)
            }
            private init(flag: Int) { self.flag = flag }
        }
        public let options: [Option]
        public let originalName, hashModifier: String?
        public init(_ options: Option..., originalName: String? = nil, hashModifier: String? = nil) {
            self.options = options
            self.originalName = originalName
            self.hashModifier = hashModifier
        }
        public static func == (a: Attribute, b: Attribute) -> Bool {
            a.options == b.options && a.originalName == b.originalName && a.hashModifier == b.hashModifier
        }
        public func hash(into h: inout Hasher) { h.combine(options); h.combine(originalName); h.combine(hashModifier) }
        public var debugDescription: String { Schema.described("Attribute", ["options: \(options)"], originalName, hashModifier) }
        private enum Keys: CodingKey { case options, originalName, hashModifier }
        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(options, forKey: .options)
            try c.encodeIfPresent(originalName, forKey: .originalName)
            try c.encodeIfPresent(hashModifier, forKey: .hashModifier)
        }
        public required init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            options = try c.decode([Option].self, forKey: .options)
            originalName = try c.decodeIfPresent(String.self, forKey: .originalName)
            hashModifier = try c.decodeIfPresent(String.self, forKey: .hashModifier)
        }
    }

    public final class Relationship: SchemaProperty, CustomDebugStringConvertible, @unchecked Sendable {
        // UNDOCUMENTED: what the raw values are. Here the names.
        public enum DeleteRule: String, Codable { case cascade, deny, noAction, nullify }
        public struct Option: Hashable, Codable, CustomDebugStringConvertible {
            public static var unique: Self {
                unavailable("Relationship.Option.unique: nothing looks for two of the same")
                return Self(name: "unique")
            }
            private let name: String
            public var debugDescription: String { name }
        }
        public let options: [Option]
        public let deleteRule: DeleteRule
        public let inverseKeyPath: AnyKeyPath?
        public let minimumModelCount, maximumModelCount: Int?
        public let originalName, hashModifier: String?
        public init(_ options: Option..., deleteRule: DeleteRule = .nullify, minimumModelCount: Int? = nil,
                    maximumModelCount: Int? = nil, originalName: String? = nil, inverse: AnyKeyPath? = nil,
                    hashModifier: String? = nil) {
            self.options = options
            self.deleteRule = deleteRule
            self.inverseKeyPath = inverse
            self.minimumModelCount = minimumModelCount
            self.maximumModelCount = maximumModelCount
            self.originalName = originalName
            self.hashModifier = hashModifier
        }
        public static func == (a: Relationship, b: Relationship) -> Bool {
            a.options == b.options && a.deleteRule == b.deleteRule && a.inverseKeyPath == b.inverseKeyPath && a.minimumModelCount == b.minimumModelCount
                && a.maximumModelCount == b.maximumModelCount && a.originalName == b.originalName && a.hashModifier == b.hashModifier
        }
        public func hash(into h: inout Hasher) { h.combine(deleteRule); h.combine(inverseKeyPath); h.combine(originalName); h.combine(hashModifier) }
        public var debugDescription: String {
            let counts = [minimumModelCount.map { "minimumModelCount: \($0)" }, maximumModelCount.map { "maximumModelCount: \($0)" }, inverseName.map { "inverse: \($0)" }]
            return Schema.described("Relationship", ["options: \(options)", "deleteRule: \(deleteRule)"] + counts.compactMap { $0 }, originalName, hashModifier)
        }
        /// The inverse as something to write down: the model that it starts from, and the name of the property.
        private var inverse: (model: any PersistentModel.Type, name: String)? {
            guard let path = inverseKeyPath, let model = type(of: path).rootType as? any PersistentModel.Type,
                  let property = model.schemaMetadata.first(where: { $0.keypath == path }) else { return nil }
            return (model, property.name)
        }
        public var inverseName: String? { inverse?.name }
        private enum Keys: CodingKey { case options, deleteRule, minimumModelCount, maximumModelCount, originalName, hashModifier, inverseModel, inverseName }
        public func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(options, forKey: .options)
            try c.encode(deleteRule, forKey: .deleteRule)
            try c.encodeIfPresent(minimumModelCount, forKey: .minimumModelCount)
            try c.encodeIfPresent(maximumModelCount, forKey: .maximumModelCount)
            try c.encodeIfPresent(originalName, forKey: .originalName)
            try c.encodeIfPresent(hashModifier, forKey: .hashModifier)
            if let path = inverseKeyPath {
                guard let inverse else {
                    throw EncodingError.invalidValue(path, .init(codingPath: c.codingPath, debugDescription: "the inverse is no property of a model"))
                }
                try c.encode(Schema.nameOf(inverse.model, c.codingPath), forKey: .inverseModel)
                try c.encode(inverse.name, forKey: .inverseName)
            }
        }
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            options = try c.decode([Option].self, forKey: .options)
            deleteRule = try c.decode(DeleteRule.self, forKey: .deleteRule)
            minimumModelCount = try c.decodeIfPresent(Int.self, forKey: .minimumModelCount)
            maximumModelCount = try c.decodeIfPresent(Int.self, forKey: .maximumModelCount)
            originalName = try c.decodeIfPresent(String.self, forKey: .originalName)
            hashModifier = try c.decodeIfPresent(String.self, forKey: .hashModifier)
            if let model = try c.decodeIfPresent(String.self, forKey: .inverseModel) {
                let name = try c.decode(String.self, forKey: .inverseName)
                guard let property = try Schema.modelNamed(model, c.codingPath).schemaMetadata.first(where: { $0.name == name }) else {
                    throw DecodingError.dataCorruptedError(forKey: .inverseName, in: c, debugDescription: "no property \(name)")
                }
                inverseKeyPath = property.keypath
            } else { inverseKeyPath = nil }
        }
    }

    static func described(_ kind: String, _ parts: [String], _ originalName: String?, _ hashModifier: String?) -> String {
        let more = [originalName.map { "originalName: \($0)" }, hashModifier.map { "hashModifier: \($0)" }].compactMap { $0 }
        return "Schema.\(kind)(\((parts + more).joined(separator: ", ")))"
    }
    // A model as a text from which a program with the same model finds it again.
    static func nameOf(_ model: any PersistentModel.Type, _ path: [any CodingKey]) throws -> String {
        guard let name = _mangledTypeName(model) else {
            throw EncodingError.invalidValue(model, .init(codingPath: path, debugDescription: "the model \(model) has no name that can be written"))
        }
        return name
    }
    static func modelNamed(_ name: String, _ path: [any CodingKey]) throws -> any PersistentModel.Type {
        guard let model = _typeByName(name) as? any PersistentModel.Type else {
            throw DecodingError.dataCorrupted(.init(codingPath: path, debugDescription: "this program has no model \(name)"))
        }
        return model
    }

    public let version: Version
    let types: [any PersistentModel.Type]
    // How the type of a property goes into a store's description of itself: the same in each run and in each version of a
    // schema whose models carry the same names.
    static func describe(_ type: Any.Type) -> String {
        if let target = type as? any PersistentModel.Type { return "relationship " + String(describing: target) }
        if let wrapper = type as? RelationshipTarget.Type { return "optional relationship " + String(describing: wrapper.target) }
        if let collection = type as? any RelationshipCollection.Type { return "relationships " + String(describing: collection.elementModel) }
        return plain(String(reflecting: type))
    }
    // A private or local type's name has the address of its context in it, which differs from run to run.
    static func plain(_ name: String) -> String {
        var rest = Substring(name), result = ""
        while let start = rest.range(of: "(unknown context at "), let end = rest[start.upperBound...].firstIndex(of: ")") {
            result += rest[..<start.lowerBound] + "(local)"
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }
    static func isOptional(_ type: Any.Type) -> Bool { type is ExpressibleByNilLiteral.Type }

    public convenience init(versionedSchema: any VersionedSchema.Type) {
        self.init(versionedSchema.models, version: versionedSchema.versionIdentifier)
    }
    public convenience init(_ types: any PersistentModel.Type..., version: Version = Version(1, 0, 0)) {
        self.init(types, version: version)
    }
    public init(_ types: [any PersistentModel.Type], version: Version = Version(1, 0, 0)) {
        // A root type also registers its related models. Visit each metatype once:
        // an inverse points back to an entity we have already inspected.
        var discovered: [any PersistentModel.Type] = []
        var seen = Set<ObjectIdentifier>()
        func discover(_ type: any PersistentModel.Type) {
            guard seen.insert(ObjectIdentifier(type)).inserted else { return }
            discovered.append(type)
            for property in type.schemaMetadata {
                let value = Swift.type(of: property.keypath).valueType
                if let target = value as? any PersistentModel.Type { discover(target) }
                if let wrapper = value as? RelationshipTarget.Type { discover(wrapper.target) }
                if let collection = value as? any RelationshipCollection.Type { discover(collection.elementModel) }
            }
        }
        for type in types { discover(type) }
        self.types = discovered
        self.version = version
    }
}

/// Two schemas are the same when they have the same version and the same models.
extension Schema: Hashable, CustomDebugStringConvertible, Codable {
    private var models: Set<ObjectIdentifier> { Set(types.map { ObjectIdentifier($0) }) }
    public static func == (a: Schema, b: Schema) -> Bool { a.version == b.version && a.models == b.models }
    public func hash(into h: inout Hasher) { h.combine(version); h.combine(models) }
    public var debugDescription: String { "Schema(version: \(version), models: \(types.map { String(describing: $0) }.sorted()))" }
    private enum Keys: CodingKey { case version, models }
    // UNDOCUMENTED: what is written. Here the models by their names in the program: only one that has them can read it.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(version, forKey: .version)
        try c.encode(types.map { try Self.nameOf($0, c.codingPath) }, forKey: .models)
    }
    public convenience init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(try c.decode([String].self, forKey: .models).map { try Self.modelNamed($0, c.codingPath) }, version: try c.decode(Version.self, forKey: .version))
    }
}

public protocol SchemaProperty: Codable, Hashable {}
public protocol VersionedSchema {
    static var models: [any PersistentModel.Type] { get }
    static var versionIdentifier: Schema.Version { get }
}
public protocol SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { get }
    static var stages: [MigrationStage] { get }
}
public enum MigrationStage: @unchecked Sendable {
    case lightweight(fromVersion: any VersionedSchema.Type, toVersion: any VersionedSchema.Type)
    case custom(fromVersion: any VersionedSchema.Type, toVersion: any VersionedSchema.Type,
                willMigrate: ((ModelContext) throws -> Void)?, didMigrate: ((ModelContext) throws -> Void)?)
}

public struct PersistentIdentifier: Codable, Hashable, Comparable, Identifiable, Sendable {
    public struct ID: Hashable, Sendable { let entityName: String, key: UUID }
    public var id: ID { ID(entityName: entityName, key: key) }
    public static func < (a: Self, b: Self) -> Bool {  // by kind, then in the order in which they were made
        a.entityName == b.entityName ? inOrder(a, b) : a.entityName < b.entityName
    }

    public let entityName: String
    let key: UUID

    init(_ type: any PersistentModel.Type) {
        entityName = String(describing: type)
        key = Self.newKey()
    }

    // Keys sort in the order the models were made, which is the order of a fetch that asks for none.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var last: UInt64 = 0
    private static func newKey() -> UUID {
        lock.lock()
        last = max(UInt64(Date().timeIntervalSince1970 * 1_000_000), last + 1)
        let time = last
        lock.unlock()
        var bytes = UUID().uuid
        withUnsafeMutableBytes(of: &bytes) { $0.storeBytes(of: time.bigEndian, as: UInt64.self) }
        return UUID(uuid: bytes)
    }
    static func inOrder(_ a: Self, _ b: Self) -> Bool { a.key.uuidString < b.key.uuidString }
}

public protocol RelationshipCollection {
    associatedtype PersistentElement: PersistentModel
}

extension Array: RelationshipCollection where Element: PersistentModel {
    public typealias PersistentElement = Element
}

extension Optional: RelationshipCollection where Wrapped: Sequence, Wrapped.Element: PersistentModel {
    public typealias PersistentElement = Wrapped.Element
}

extension RelationshipCollection {
    static var elementModel: any PersistentModel.Type { PersistentElement.self }
}

protocol RelationshipTarget {
    static var target: any PersistentModel.Type { get }
}
extension Optional: RelationshipTarget where Wrapped: PersistentModel {
    static var target: any PersistentModel.Type { Wrapped.self }
}
