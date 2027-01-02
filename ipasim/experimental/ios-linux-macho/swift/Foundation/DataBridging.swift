// Data and NSData, one as the other: no bytes are copied either way but the few that Data holds in itself.

extension __DataStorage {
    /// The bytes of an object that nobody changes: copied before the first change.
    convenience init(holding reference: NSData) {
        self.init(bytes: UnsafeMutableRawPointer(mutating: reference.bytes), length: reference.length, copy: false,
                  deallocator: { _, _ in _fixLifetime(reference) }, offset: 0)
        _capacity = 0
    }

    // What code compiled for systems before iOS 17 calls.
    @usableFromInline func replaceBytes(in range: NSRange, with bytes: UnsafeRawPointer?, length: Int) {
        replaceBytes(in: range.location ..< range.location + range.length, with: bytes, length: length)
    }
}

extension Data._Representation {
    /// Calls with an object that has the bytes for as long as the call lasts.
    func withInteriorPointerReference<T>(_ work: (NSData) throws -> T) rethrows -> T {
        try withUnsafeBytes { try work(NSData(bytesNoCopy: UnsafeMutableRawPointer(mutating: $0.baseAddress ?? UnsafeRawPointer(bitPattern: 0xBAD0)!), length: $0.count, freeWhenDone: false)) }
    }
}

/// The bytes of a Data as an object.
internal final class __NSSwiftData: NSData {
    private var backing: __DataStorage!
    private var range: Range<Int> = 0 ..< 0

    convenience init(backing: __DataStorage, range: Range<Int>) {
        self.init()
        self.backing = backing
        self.range = range
    }
    override var length: Int { range.count }
    override var bytes: UnsafeRawPointer { backing?.bytes.map { $0 + range.lowerBound } ?? UnsafeRawPointer(bitPattern: 0xBAD0)! }
    // Bytes that whoever made the storage keeps are read only as long as that lives.
    override func copy(with zone: NSZone? = nil) -> Any { backing?._copyWillRetain ?? true ? self : NSData(bytes: bytes, length: length) }
    override func mutableCopy(with zone: NSZone? = nil) -> Any { NSMutableData(bytes: bytes, length: length) }
    override var classForCoder: AnyClass { NSData.self }
}

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
extension Data: ReferenceConvertible {
    public typealias ReferenceType = NSData

    /// Adopts an object; what is changed later is a copy.
    public init(referencing reference: __shared NSData) {
        let data = reference.copy() as! NSData
        self.init()
        guard data.length > 0 else { return }
        _representation = _Representation(__DataStorage(holding: data), count: data.length)
    }

    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSData {
        switch _representation {
        case .empty: return NSData()
        case .inline(let inline): return inline.withUnsafeBytes { NSData(bytes: $0.baseAddress, length: $0.count) }
        case .slice(let slice): return __NSSwiftData(backing: slice.storage, range: slice.range)
        case .large(let slice): return __NSSwiftData(backing: slice.storage, range: slice.range)
        }
    }
    public static func _forceBridgeFromObjectiveC(_ input: NSData, result: inout Data?) { result = Data(referencing: input) }
    public static func _conditionallyBridgeFromObjectiveC(_ input: NSData, result: inout Data?) -> Bool {
        result = Data(referencing: input)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSData?) -> Data { source.map { Data(referencing: $0) } ?? Data() }
}

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
extension NSData: _HasCustomAnyHashableRepresentation {
    @nonobjc public func _toCustomAnyHashable() -> AnyHashable? { AnyHashable(self as Data) }
}
