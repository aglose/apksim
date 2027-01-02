// Small pieces that swift-foundation's sources expect of the rest of Apple's framework.
internal import _ForSwiftFoundation

// The class stores at most seven ASCII bytes. Keep embedded NULs and
// preserve the identity of constant strings and custom NSString subclasses.
func apxShortString(_ source: NSString) -> String? {
    guard let bytes = ApxShortASCII(Unmanaged.passUnretained(source).toOpaque()) else { return nil }
    return withExtendedLifetime(source) {
        String(decoding: UnsafeBufferPointer(start: bytes, count: source.length), as: UTF8.self)
    }
}

enum PathOrURL {
    case path(String)
    case url(URL)

    var path: String {
        switch self {
        case .path(let p): return p
        case .url(let u): return u.path
        }
    }
    var isEmpty: Bool { path.isEmpty }
    func withFileSystemRepresentation<R>(_ body: (UnsafePointer<CChar>?) throws -> R) rethrows -> R { try path.withFileSystemRepresentation(body) }
    func withMutableFileSystemRepresentation<R>(_ body: (UnsafeMutablePointer<CChar>?) throws -> R) rethrows -> R {
        try path.withMutableFileSystemRepresentation(body)
    }
}

extension FileManager {
    static var MAX_PATH_SIZE: Int { 1026 }
}

// What Apple's libraries keep for apps built against old SDKs: not here.
extension Calendar { static var compatibility1: Bool { false }; static var compatibility2: Bool { false } }
extension Decimal { static var compatibility1: Bool { false } }
extension JSONEncoder { static var compatibility1: Bool { false } }
extension String { static var compatibility1: Bool { false } }
extension URL { static var compatibility1: Bool { false }; static var compatibility2: Bool { false } }

@available(macOS 10.10, iOS 8.0, watchOS 2.0, tvOS 9.0, *)
extension Date {
    public var description: String { (self as NSDate).description }
    /// The date as text, in the manner of the locale.
    public func description(with locale: Locale?) -> String { (self as NSDate).description(with: locale) }
}

@available(macOS 10.10, iOS 8.0, tvOS 9.0, watchOS 2.0, *)
extension UUID: ReferenceConvertible {
    public typealias ReferenceType = NSUUID

    @_semantics("convertToObjectiveC")
    public func _bridgeToObjectiveC() -> NSUUID {
        withUnsafeBytes(of: uuid) { NSUUID(uuidBytes: $0.bindMemory(to: UInt8.self).baseAddress!) }
    }
    public static func _forceBridgeFromObjectiveC(_ x: NSUUID, result: inout UUID?) { result = _unconditionallyBridgeFromObjectiveC(x) }
    public static func _conditionallyBridgeFromObjectiveC(_ x: NSUUID, result: inout UUID?) -> Bool {
        result = _unconditionallyBridgeFromObjectiveC(x)
        return true
    }
    @_effects(readonly)
    public static func _unconditionallyBridgeFromObjectiveC(_ source: NSUUID?) -> UUID {
        var bytes: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeMutableBytes(of: &bytes) { source!.getBytes($0.bindMemory(to: UInt8.self).baseAddress!) }
        return UUID(uuid: bytes)
    }
}

@available(macOS 10.10, iOS 8.0, tvOS 9.0, watchOS 2.0, *)
extension NSUUID: _HasCustomAnyHashableRepresentation {
    @nonobjc public func _toCustomAnyHashable() -> AnyHashable? { AnyHashable(self as UUID) }
}

// What remains of the overrides that only Apple's NSURL has.
extension _NSSwiftURL {
    var _netLocation: String? { url.netLocation.flatMap { $0.isEmpty ? nil : $0 } }
    func _relativePath(_ percentEncoded: Bool) -> String? { hasPath ? url.relativePath(percentEncoded: percentEncoded) : nil }
    /// What follows the path, or the scheme when there is no path.
    var _cfurlResourceSpecifier: String? {
        guard isDecomposable else { return relativeString.firstIndex(of: ":").map { String(relativeString[relativeString.index(after: $0)...]) } }
        let query = url._parseInfo.query.map { "?\($0)" }, fragment = url._parseInfo.fragment.map { "#\($0)" }
        return query == nil && fragment == nil ? nil : (query ?? "") + (fragment ?? "")
    }
}
// Files are not found by number here.
func __CFURLCreatePathForFileID(_ volume: Int64, _ file: Int64) -> CFString? { nil }

extension StringProtocol {
    /// The part of the string as UTF-8 that lies in memory in one piece, if it does.
    func _asContiguousUTF8Substring(from range: Range<Index>) -> Substring? {
        let part = Substring(self[range])
        return part.utf8.withContiguousStorageIfAvailable { _ in } == nil ? nil : part
    }
}

typealias GenericArguments = [Type]

extension NSCalendar.Unit {
    static let isLeapMonth = Self(rawValue: 1 << 30), isRepeatedDay = Self(rawValue: 1 << 31)
}
