import Foundation
@_implementationOnly import _ApxCrypto

private func crypt(sealing: Bool, chacha: Bool, key: SymmetricKey, nonce: Data, aad: Data,
                   data: Data, tag: inout Data) throws -> Data {
  guard key.bitCount == 256 || (!chacha && [128, 192].contains(key.bitCount)) else {
    throw CryptoKitError.incorrectKeySize
  }
  let result = read(key.bytes) { k in read(nonce) { n in read(aad) { a in read(data) { d in
    tag.withUnsafeMutableBytes { (t: UnsafeMutableRawBufferPointer) in
      output(data.count) { apx_aead(sealing ? 1 : 0, chacha ? 1 : 0, k, n, a, d, $0, t.baseAddress) }
    }
  }}}}
  guard let result else { throw CryptoKitError.authenticationFailure }
  return result
}

public enum AES: Sendable { public enum GCM: Sendable {} }
public enum ChaChaPoly: Sendable {}

extension AES.GCM {
  public struct Nonce: ContiguousBytes, Sequence, Sendable {
    fileprivate let data: Data
    public init() { data = random(12) }
    public init<D: DataProtocol>(data: D) throws {
      guard data.count >= 12 else { throw CryptoKitError.incorrectParameterSize }
      self.data = Data(data)
    }
    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
      try data.withUnsafeBytes(body)
    }
    public func makeIterator() -> Data.Iterator { data.makeIterator() }
  }

  public struct SealedBox: Sendable {
    public let nonce: Nonce
    public let ciphertext: Data
    public let tag: Data
    public var combined: Data? { nonce.data.count == 12 ? nonce.data + ciphertext + tag : nil }
    // Xcode emits a call to this nonthrowing Data initializer after checking the minimum length.
    @_silgen_name("$s9CryptoKit3AESO3GCMO9SealedBoxV8combinedAG10Foundation4DataV_tcfC")
    public init(_apxCombined combined: Data) {
      precondition(combined.count >= 28)
      try! self.init(combined: combined)
    }
    public init<D: DataProtocol>(combined: D) throws {
      guard combined.count >= 28 else { throw CryptoKitError.incorrectParameterSize }
      nonce = try Nonce(data: combined.prefix(12))
      ciphertext = Data(combined.dropFirst(12).dropLast(16))
      tag = Data(combined.suffix(16))
    }
    public init<C: DataProtocol, T: DataProtocol>(nonce: Nonce, ciphertext: C, tag: T) throws {
      guard tag.count == 16 else { throw CryptoKitError.incorrectParameterSize }
      self.nonce = nonce
      self.ciphertext = Data(ciphertext)
      self.tag = Data(tag)
    }
  }

  public static func seal<D: DataProtocol>(_ message: D, using key: SymmetricKey, nonce: Nonce? = nil) throws -> SealedBox {
    try seal(message, using: key, nonce: nonce, authenticating: Data())
  }
  public static func seal<D: DataProtocol, A: DataProtocol>(
    _ message: D, using key: SymmetricKey, nonce: Nonce? = nil, authenticating aad: A
  ) throws -> SealedBox {
    let iv = nonce ?? Nonce()
    var tag = Data(count: 16)
    let encrypted = try crypt(sealing: true, chacha: false, key: key, nonce: iv.data, aad: Data(aad), data: Data(message), tag: &tag)
    return try SealedBox(nonce: iv, ciphertext: encrypted, tag: tag)
  }
  public static func open(_ box: SealedBox, using key: SymmetricKey) throws -> Data {
    try open(box, using: key, authenticating: Data())
  }
  public static func open<A: DataProtocol>(_ box: SealedBox, using key: SymmetricKey, authenticating aad: A) throws -> Data {
    var tag = box.tag
    return try crypt(sealing: false, chacha: false, key: key, nonce: box.nonce.data, aad: Data(aad), data: box.ciphertext, tag: &tag)
  }
}

extension ChaChaPoly {
  public struct Nonce: ContiguousBytes, Sequence, Sendable {
    fileprivate let data: Data
    public init() { data = random(12) }
    public init<D: DataProtocol>(data: D) throws {
      guard data.count == 12 else { throw CryptoKitError.incorrectParameterSize }
      self.data = Data(data)
    }
    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
      try data.withUnsafeBytes(body)
    }
    public func makeIterator() -> Data.Iterator { data.makeIterator() }
  }

  // Xcode returns this frozen type directly as a single Data value.
  @frozen public struct SealedBox: Sendable {
    public let combined: Data
    public var nonce: Nonce { try! Nonce(data: combined.prefix(12)) }
    public var ciphertext: Data { Data(combined.dropFirst(12).dropLast(16)) }
    public var tag: Data { Data(combined.suffix(16)) }
    public init<D: DataProtocol>(combined: D) throws {
      guard combined.count >= 28 else { throw CryptoKitError.incorrectParameterSize }
      self.combined = Data(combined)
    }
    public init<C: DataProtocol, T: DataProtocol>(nonce: Nonce, ciphertext: C, tag: T) throws {
      guard tag.count == 16 else { throw CryptoKitError.incorrectParameterSize }
      combined = nonce.data + Data(ciphertext) + Data(tag)
    }
  }

  public static func seal<D: DataProtocol>(_ message: D, using key: SymmetricKey, nonce: Nonce? = nil) throws -> SealedBox {
    try seal(message, using: key, nonce: nonce, authenticating: Data())
  }
  public static func seal<D: DataProtocol, A: DataProtocol>(
    _ message: D, using key: SymmetricKey, nonce: Nonce? = nil, authenticating aad: A
  ) throws -> SealedBox {
    let iv = nonce ?? Nonce()
    var tag = Data(count: 16)
    let encrypted = try crypt(sealing: true, chacha: true, key: key, nonce: iv.data, aad: Data(aad), data: Data(message), tag: &tag)
    return try SealedBox(nonce: iv, ciphertext: encrypted, tag: tag)
  }
  public static func open(_ box: SealedBox, using key: SymmetricKey) throws -> Data {
    try open(box, using: key, authenticating: Data())
  }
  public static func open<A: DataProtocol>(_ box: SealedBox, using key: SymmetricKey, authenticating aad: A) throws -> Data {
    var tag = box.tag
    return try crypt(sealing: false, chacha: true, key: key, nonce: box.nonce.data, aad: Data(aad), data: box.ciphertext, tag: &tag)
  }
}
