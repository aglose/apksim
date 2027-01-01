import Foundation
@_implementationOnly import _ApxCrypto

public enum CryptoKitError: Error, Hashable {
  case incorrectKeySize, incorrectParameterSize, authenticationFailure
  case underlyingCoreCryptoError(error: Int32)
  case wrapFailure, unwrapFailure
}

func read<R>(_ data: Data, _ body: (ApxBytes) throws -> R) rethrows -> R {
  try data.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
    try body(ApxBytes(bytes: p.baseAddress, len: p.count))
  }
}

func output(_ count: Int, _ body: (UnsafeMutableRawPointer?) -> Int32) -> Data? {
  var result = Data(count: count)
  return result.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in body(p.baseAddress) } == 1 ? result : nil
}

func random(_ count: Int) -> Data {
  guard let data = output(count, { apx_random_bytes($0, count) }) else { fatalError("CryptoKit: random generator failed") }
  return data
}

func equal(_ a: Data, _ b: Data) -> Bool {
  read(a) { x in read(b) { y in apx_equal_bytes(x, y) == 1 } }
}

public protocol Digest: Hashable, ContiguousBytes, CustomStringConvertible, Sequence, Sendable where Element == UInt8 {
  static var byteCount: Int { get }
}

extension Digest {
  public func makeIterator() -> IndexingIterator<[UInt8]> { withUnsafeBytes { Array($0) }.makeIterator() }
  public var description: String {
    String(describing: Self.self) + ": " + withUnsafeBytes { raw in
      raw.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }
  }
}

public protocol HashFunction: Sendable {
  associatedtype Digest: CryptoKit.Digest
  static var blockByteCount: Int { get }
  init()
  mutating func update(bufferPointer: UnsafeRawBufferPointer)
  func finalize() -> Digest
}

extension HashFunction {
  public mutating func update<D: DataProtocol>(data: D) {
    for region in data.regions { region.withUnsafeBytes { update(bufferPointer: $0) } }
  }
  public static func hash<D: DataProtocol>(data: D) -> Digest {
    var hash = Self()
    hash.update(data: data)
    return hash.finalize()
  }
}

// Copy on mutation and finalize a snapshot, so two copies may continue independently.
private final class HashState: @unchecked Sendable {
  let ctx: UnsafeMutableRawPointer
  init(_ name: String) { ctx = apx_hash_new(name)! }
  init(copying state: HashState) { ctx = apx_hash_copy(state.ctx)! }
  deinit { apx_hash_free(ctx) }
  static func update(_ state: inout HashState, _ data: UnsafeRawBufferPointer) {
    if !isKnownUniquelyReferenced(&state) { state = HashState(copying: state) }
    precondition(apx_hash_update(state.ctx, ApxBytes(bytes: data.baseAddress, len: data.count)) == 1)
  }
  func finish(_ length: Int) -> Data {
    let snapshot = HashState(copying: self)
    return output(length) { apx_hash_final(snapshot.ctx, $0, length) }!
  }
}

public enum Insecure: Sendable {}

public struct SHA256Digest: Digest {
  fileprivate let data: Data
  public static let byteCount = 32
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try data.withUnsafeBytes(body)
  }
  public static func == (lhs: Self, rhs: Self) -> Bool { equal(lhs.data, rhs.data) }
}

public struct SHA256: HashFunction {
  public static let blockByteCount = 64
  private var state = HashState("SHA256")
  public init() {}
  public mutating func update(bufferPointer: UnsafeRawBufferPointer) { HashState.update(&state, bufferPointer) }
  public func finalize() -> SHA256Digest { SHA256Digest(data: state.finish(32)) }
}

public struct SHA384Digest: Digest {
  fileprivate let data: Data
  public static let byteCount = 48
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try data.withUnsafeBytes(body)
  }
  public static func == (lhs: Self, rhs: Self) -> Bool { equal(lhs.data, rhs.data) }
}

public struct SHA384: HashFunction {
  public static let blockByteCount = 128
  private var state = HashState("SHA384")
  public init() {}
  public mutating func update(bufferPointer: UnsafeRawBufferPointer) { HashState.update(&state, bufferPointer) }
  public func finalize() -> SHA384Digest { SHA384Digest(data: state.finish(48)) }
}

public struct SHA512Digest: Digest {
  fileprivate let data: Data
  public static let byteCount = 64
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try data.withUnsafeBytes(body)
  }
  public static func == (lhs: Self, rhs: Self) -> Bool { equal(lhs.data, rhs.data) }
}

public struct SHA512: HashFunction {
  public static let blockByteCount = 128
  private var state = HashState("SHA512")
  public init() {}
  public mutating func update(bufferPointer: UnsafeRawBufferPointer) { HashState.update(&state, bufferPointer) }
  public func finalize() -> SHA512Digest { SHA512Digest(data: state.finish(64)) }
}

extension Insecure {
  public struct SHA1Digest: Digest {
    fileprivate let data: Data
    public static let byteCount = 20
    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
      try data.withUnsafeBytes(body)
    }
    public static func == (lhs: Self, rhs: Self) -> Bool { equal(lhs.data, rhs.data) }
  }

  public struct SHA1: HashFunction {
    public static let blockByteCount = 64
    private var state = HashState("SHA1")
    public init() {}
    public mutating func update(bufferPointer: UnsafeRawBufferPointer) { HashState.update(&state, bufferPointer) }
    public func finalize() -> SHA1Digest { SHA1Digest(data: state.finish(20)) }
  }
}

extension Insecure {
  public struct MD5Digest: Digest {
    fileprivate let data: Data
    public static let byteCount = 16
    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
      try data.withUnsafeBytes(body)
    }
    public static func == (lhs: Self, rhs: Self) -> Bool { equal(lhs.data, rhs.data) }
  }

  public struct MD5: HashFunction {
    public static let blockByteCount = 64
    private var state = HashState("MD5")
    public init() {}
    public mutating func update(bufferPointer: UnsafeRawBufferPointer) { HashState.update(&state, bufferPointer) }
    public func finalize() -> MD5Digest { MD5Digest(data: state.finish(16)) }
  }
}
