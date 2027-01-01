import Foundation
import Dispatch
import Darwin

public struct NWTXTRecord: Equatable, CustomDebugStringConvertible, Sendable {
    public enum Entry: Hashable, CustomDebugStringConvertible, Sendable {
        case none, empty, string(String), data(Data)
        public var debugDescription: String {
            switch self {
            case .none: return "none"
            case .empty: return "empty"
            case .string(let value): return String(reflecting: value)
            case .data(let value): return "<\(value.count) bytes>"
            }
        }
        public init(_ data: Data?) {
            guard let data else { self = .none; return }
            if data.isEmpty { self = .empty }
            else if let text = String(data: data, encoding: .utf8) { self = .string(text) }
            else { self = .data(data) }
        }
        public var data: Data? {
            switch self {
            case .none: return nil
            case .empty: return Data()
            case .string(let value): return Data(value.utf8)
            case .data(let value): return value
            }
        }
    }

    // RFC 6763 §6. Case-insensitive printable ASCII keys, with no '='.
    // A key alone, a key followed by '=' and an absent key are distinct.
    private var fields: [String: (key: String, entry: Entry)] = [:]
    public var entries: [String: Entry] { Dictionary(uniqueKeysWithValues: fields.values.map { ($0.key, $0.entry) }) }
    public var dataDictionary: [String: Data] { entries.compactMapValues(\.data) }
    public var dictionary: [String: String] { dataDictionary.compactMapValues { String(data: $0, encoding: .utf8) } }
    public var debugDescription: String {
        fields.sorted { $0.key < $1.key }.map { _, field in
            guard let data = field.entry.data else { return field.key }
            return field.key + "=" + (String(data: data, encoding: .utf8) ?? "<\(data.count) bytes>")
        }.joined(separator: " ")
    }
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.fields.mapValues { $0.entry.data } == rhs.fields.mapValues { $0.entry.data }
    }
    public init(_ values: [String: String] = [:]) { self.init(values.mapValues(Entry.string)) }
    public init(_ values: [String: Data]) { self.init(values.mapValues(Entry.data)) }
    public init(_ values: [String: Entry]) {
        for key in values.keys.sorted() { setEntry(values[key]!, for: key) }
    }
    public func getEntry(for key: String) -> Entry? { fields[key.lowercased()]?.entry }
    @discardableResult public mutating func removeEntry(key: String) -> Bool {
        fields.removeValue(forKey: key.lowercased()) != nil
    }
    @discardableResult public mutating func setEntry(_ entry: Entry, for key: String) -> Bool {
        guard !key.isEmpty, key.utf8.count <= 255,
              key.utf8.allSatisfy({ (32...126).contains($0) && $0 != 61 }) else { return false }
        if let bytes = entry.data, bytes.count >= 255 - key.utf8.count { return false }
        let id = key.lowercased()
        fields[id] = (fields[id]?.key ?? key, entry)
        return true
    }
    public subscript(key: String) -> String? {
        get { getEntry(for: key)?.data.flatMap { String(data: $0, encoding: .utf8) } }
        set {
            if let newValue { setEntry(.string(newValue), for: key) }
            else { removeEntry(key: key) }
        }
    }
    public var data: Data {
        if fields.isEmpty { return Data([0]) }
        var result = Data()
        for (_, field) in fields.sorted(by: { $0.key < $1.key }) {
            var chunk = Data(field.key.utf8)
            if let value = field.entry.data { chunk.append(61); chunk.append(value) }
            result.append(UInt8(chunk.count))
            result.append(chunk)
        }
        return result
    }
    public init(_ data: Data) {
        var rest = data[...]
        while let count = rest.popFirst() {
            guard rest.count >= Int(count) else { break }
            let field = rest.prefix(Int(count))
            rest = rest.dropFirst(Int(count))
            let keyBytes = field.prefix { $0 != 61 }
            guard let key = String(data: keyBytes, encoding: .ascii), getEntry(for: key) == nil else { continue }
            if field.count == keyBytes.count { setEntry(.none, for: key); continue }
            let value = Data(field.dropFirst(keyBytes.count + 1))
            // UNDOCUMENTED: the wire has no type tag. Prefer text for valid UTF-8.
            setEntry(Entry(value), for: key)
        }
    }
}

public final class NWBrowser: CustomDebugStringConvertible, @unchecked Sendable {
    public var debugDescription: String { "NWBrowser(\(descriptor), state: \(state))" }
    public enum Descriptor: Sendable {
        case bonjour(type: String, domain: String?)
        case bonjourWithTXTRecord(type: String, domain: String?)
    }
    public enum State: Equatable, Sendable { case setup, ready, waiting(NWError), failed(NWError), cancelled }
    public struct Result: Hashable, Sendable {
        public enum Metadata: Equatable, CustomDebugStringConvertible, Sendable {
            case none, bonjour(NWTXTRecord)
            public var debugDescription: String { if case .bonjour(let record) = self { return "\(record)" } else { return "none" } }
        }
        public func hash(into h: inout Hasher) { h.combine(endpoint) }
        public enum Change: Hashable, Sendable {
            public struct Flags: OptionSet, Hashable, Sendable {
                public let rawValue: UInt64
                public init(rawValue: UInt64) { self.rawValue = rawValue }
                public static let identical = Flags([]), interfaceAdded = Flags(rawValue: 1), interfaceRemoved = Flags(rawValue: 2)
                public static let metadataChanged = Flags(rawValue: 4)  // UNDOCUMENTED: the numbers
            }
            case identical, added(Result), removed(Result), changed(old: Result, new: Result, flags: Flags)
            public init(between old: Result?, _ new: Result?) {
                switch (old, new) {
                case (nil, nil): self = .identical
                case (nil, let value?): self = .added(value)
                case (let value?, nil): self = .removed(value)
                case (let old?, let new?):
                    guard old != new else { self = .identical; return }
                    var flags: Flags = []
                    if old.metadata != new.metadata { flags.insert(.metadataChanged) }
                    if !Set(new.interfaces).isSubset(of: old.interfaces) { flags.insert(.interfaceAdded) }
                    if !Set(old.interfaces).isSubset(of: new.interfaces) { flags.insert(.interfaceRemoved) }
                    self = .changed(old: old, new: new, flags: flags)
                }
            }
        }
        public let endpoint: NWEndpoint
        public let metadata: Metadata
        public let interfaces: [NWInterface]
    }
    public let descriptor: Descriptor
    public let parameters: NWParameters
    @_ApxNetworkLocked public var stateUpdateHandler: ((State) -> Void)? = nil
    @_ApxNetworkLocked public var browseResultsChangedHandler: ((Set<Result>, Set<Result.Change>) -> Void)? = nil
    @_ApxNetworkLocked public private(set) var state = State.setup
    private let io = DispatchQueue(label: "Network.browser")
    @_ApxNetworkLocked public private(set) var queue: DispatchQueue? = nil
    private var watch: BonjourWatch?
    @_ApxNetworkLocked public private(set) var browseResults: Set<Result> = []
    public init(for descriptor: Descriptor, using parameters: NWParameters) {
        self.descriptor = descriptor
        self.parameters = parameters.copy()
    }
    private func update(_ value: State) {
        state = value
        if let handler = stateUpdateHandler { queue?.async { handler(value) } }
    }
    public func start(queue: DispatchQueue) {
        io.async {
            guard self.state == .setup else { return }
            self.queue = queue
            guard self.parameters.allows(.loopback) else { return self.update(.waiting(.posix(.ENETUNREACH))) }
            let type: String
            switch self.descriptor {
            case .bonjour(let t, _), .bonjourWithTXTRecord(let t, _): type = bonjourType(t)
            }
            localNetworkAsk(type) { [weak self] error in
                self?.io.async {
                    guard let self, self.state == .setup else { return }
                    // The user may still allow it, so it is not over.
                    if error == -65570 { return self.update(.waiting(.dns(error))) }
                    if error != 0 { return self.update(.failed(.dns(error))) }
                    self.update(.ready)
                    self.watch = BonjourWatch(self.io) { [weak self] in self?.look(type) }
                }
            }
        }
    }
    private func look(_ type: String) {
        guard state == .ready else { return }
        var withRecord = false
        if case .bonjourWithTXTRecord = descriptor { withRecord = true }
        let old = Dictionary(uniqueKeysWithValues: browseResults.map { ($0.endpoint, $0) })
        let new = Dictionary(bonjourServices(type).map {
            ($0.endpoint, Result(endpoint: $0.endpoint, metadata: withRecord ? .bonjour(NWTXTRecord($0.record)) : .none, interfaces: [NWInterface.loopback]))
        }, uniquingKeysWith: { a, _ in a })
        var changes: Set<Result.Change> = []
        for (endpoint, r) in new where old[endpoint] != r {
            changes.insert(.init(between: old[endpoint], r))
        }
        for (endpoint, r) in old where new[endpoint] == nil { changes.insert(.removed(r)) }
        guard !changes.isEmpty else { return }
        let all = Set(new.values)
        browseResults = all
        if let handler = browseResultsChangedHandler { queue?.async { handler(all, changes) } }
    }
    public func cancel() {
        io.async {
            guard self.state != .cancelled else { return }
            self.watch = nil
            self.update(.cancelled)
            self.stateUpdateHandler = nil
            self.browseResultsChangedHandler = nil
        }
    }
}

// ---- Services of the apps on this machine: runtime/bonjour.c, which NSNetService uses too ----
@_silgen_name("ApxLocalNetworkAsk") private func localAsk(_ type: UnsafePointer<CChar>?, _ done: @escaping @convention(block) (Int32) -> Void)
@_silgen_name("apx_bonjour_list") private func bonjourList(_ type: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?
@_silgen_name("apx_bonjour_watch") private func bonjourWatch() -> Int32

func localNetworkAsk(_ type: String?, _ done: @escaping (Int32) -> Void) {
    if let type { localAsk(type, done) } else { localAsk(nil, done) }
}
func bonjourType(_ type: String) -> String { type.trimmingCharacters(in: ["."]).lowercased() }
struct BonjourService {
    let name: String, type: String, record: Data, port: UInt16
    var endpoint: NWEndpoint { .service(name: name, type: type, domain: "local.", interface: nil) }
}
func bonjourServices(_ type: String) -> [BonjourService] {
    guard let text = bonjourList(type) else { return [] }
    defer { free(text) }
    func bytes(_ hex: Substring) -> Data {
        let digits = hex.utf8.map { $0 < 58 ? $0 - 48 : $0 - 87 }
        return Data(stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] })
    }
    return String(cString: text).split(separator: "\n").compactMap {
        let f = $0.split(separator: "\t", omittingEmptySubsequences: false)
        guard f.count == 4, f.prefix(3).allSatisfy({ $0.utf8.count.isMultiple(of: 2) }), let port = UInt16(f[3]) else { return nil }
        return BonjourService(name: String(decoding: bytes(f[0]), as: UTF8.self), type: String(decoding: bytes(f[1]), as: UTF8.self), record: bytes(f[2]), port: port)
    }
}
@_silgen_name("ApxLocalNetworkCanBrowse") private func canBrowse(_ type: UnsafePointer<CChar>) -> Int32
extension NWEndpoint {
    // UNDOCUMENTED: this enum holds the service identity, so read the current
    // advertisement. Do not disclose records after revocation or across domains.
    public var txtRecord: NWTXTRecord? {
        guard case .service(_, let type, let domain, let scope) = self,
              scope == nil || scope == .loopback,
              domain.isEmpty || bonjourType(domain) == "local",
              !type.utf8.contains(0), canBrowse(bonjourType(type)) != 0,
              let service = bonjourRecord(of: self), !service.record.isEmpty else { return nil }
        return NWTXTRecord(service.record)
    }
}

/// Where the app of a service listens.
func bonjourRecord(of endpoint: NWEndpoint) -> BonjourService? {
    guard case .service(let name, let type, _, _) = endpoint else { return nil }
    return bonjourServices(bonjourType(type)).first { $0.name == name }
}
func bonjourPlace(of endpoint: NWEndpoint) -> NWEndpoint? {
    guard let s = bonjourRecord(of: endpoint) else { return nil }
    return .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: s.port)!)
}
final class BonjourWatch {
    private let source: DispatchSourceRead?
    init(_ queue: DispatchQueue, _ look: @escaping () -> Void) {
        let fd = bonjourWatch()
        source = fd < 0 ? nil : DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source?.setEventHandler {
            var bytes = [UInt8](repeating: 0, count: 4096)
            while read(fd, &bytes, bytes.count) > 0 {}
            queue.asyncAfter(deadline: .now() + .milliseconds(100), execute: look)  // see bonjour.h
        }
        source?.setCancelHandler { close(fd) }
        source?.resume()
        look()
    }
    deinit { source?.cancel() }
}
