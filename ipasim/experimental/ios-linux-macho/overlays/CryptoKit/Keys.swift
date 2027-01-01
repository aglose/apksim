import Foundation
@_implementationOnly import _ApxCrypto

public struct SymmetricKeySize: Sendable {
  public let bitCount: Int
  public init(bitCount: Int) {
    precondition(bitCount > 0 && bitCount.isMultiple(of: 8))
    self.bitCount = bitCount
  }
  public static let bits128 = Self(bitCount: 128)
  public static let bits192 = Self(bitCount: 192)
  public static let bits256 = Self(bitCount: 256)
}

public struct SymmetricKey: ContiguousBytes, Equatable, Sendable {
  let bytes: Data
  public init<D: ContiguousBytes>(data: D) { bytes = data.withUnsafeBytes { Data($0) } }
  public init(size: SymmetricKeySize) { bytes = random(size.bitCount / 8) }
  public var bitCount: Int { bytes.count * 8 }
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try bytes.withUnsafeBytes(body)
  }
  public static func == (lhs: Self, rhs: Self) -> Bool { equal(lhs.bytes, rhs.bytes) }
}

func algorithm<H: HashFunction>(_ type: H.Type) -> String {
  if type == SHA256.self { return "SHA256" }
  if type == SHA384.self { return "SHA384" }
  if type == SHA512.self { return "SHA512" }
  if type == Insecure.SHA1.self { return "SHA1" }
  if type == Insecure.MD5.self { return "MD5" }
  fatalError("CryptoKit: unsupported hash function \(H.self)")
}

public protocol MessageAuthenticationCode: ContiguousBytes, Sequence, Hashable, CustomStringConvertible, Sendable where Element == UInt8 {
  var byteCount: Int { get }
}
extension MessageAuthenticationCode {
  // UNDOCUMENTED: the text. Here as that of a digest.
  public var description: String { "\(Self.self): " + map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }
}
public struct HashedAuthenticationCode<H: HashFunction>: MessageAuthenticationCode {
  let data: Data
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try data.withUnsafeBytes(body)
  }
  public var byteCount: Int { data.count }
  public func makeIterator() -> Data.Iterator { data.makeIterator() }
  public static func == (lhs: Self, rhs: Self) -> Bool { equal(lhs.data, rhs.data) }
}

public struct HMAC<H: HashFunction>: Sendable {
  public static func authenticationCode<D: DataProtocol>(for data: D, using key: SymmetricKey) -> HashedAuthenticationCode<H> {
    let n = H.Digest.byteCount
    let mac = read(key.bytes) { k in read(Data(data)) { d in
      output(n) { apx_hmac(algorithm(H.self), k, d, $0, n) }
    }}
    return HashedAuthenticationCode(data: mac!)
  }
  public static func isValidAuthenticationCode<C: ContiguousBytes, D: DataProtocol>(
    _ code: C, authenticating data: D, using key: SymmetricKey
  ) -> Bool {
    equal(code.withUnsafeBytes { Data($0) }, authenticationCode(for: data, using: key).data)
  }
}

public struct HKDF<H: HashFunction>: Sendable {
  public static func deriveKey<S: DataProtocol, I: DataProtocol>(
    inputKeyMaterial key: SymmetricKey, salt: S, info: I, outputByteCount n: Int
  ) -> SymmetricKey {
    precondition(n > 0 && n <= 255 * H.Digest.byteCount)
    let result = read(key.bytes) { k in read(Data(salt)) { s in read(Data(info)) { i in
      output(n) { apx_hkdf(algorithm(H.self), k, s, i, $0, n) }
    }}}
    return SymmetricKey(data: result!)
  }
  public static func deriveKey<S: DataProtocol>(inputKeyMaterial key: SymmetricKey, salt: S, outputByteCount n: Int) -> SymmetricKey {
    deriveKey(inputKeyMaterial: key, salt: salt, info: Data(), outputByteCount: n)
  }
  public static func deriveKey<I: DataProtocol>(inputKeyMaterial key: SymmetricKey, info: I, outputByteCount n: Int) -> SymmetricKey {
    deriveKey(inputKeyMaterial: key, salt: Data(), info: info, outputByteCount: n)
  }
  public static func deriveKey(inputKeyMaterial key: SymmetricKey, outputByteCount n: Int) -> SymmetricKey {
    deriveKey(inputKeyMaterial: key, salt: Data(), info: Data(), outputByteCount: n)
  }
}
