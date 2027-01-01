import Foundation
@_implementationOnly import _ApxCrypto

/// What two sides have in common after a key agreement. Not a key yet: a derivation makes one of it.
public struct SharedSecret: ContiguousBytes, Hashable, CustomStringConvertible, Sendable {
  let data: Data
  public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R { try data.withUnsafeBytes(body) }
  public static func == (lhs: Self, rhs: Self) -> Bool { equal(lhs.data, rhs.data) }
  public static func == <D: DataProtocol>(lhs: Self, rhs: D) -> Bool { equal(lhs.data, Data(rhs)) }
  // UNDOCUMENTED: the text. The secret itself is not in ours, since descriptions end in logs.
  public var description: String { "SharedSecret: \(data.count) bytes" }

  /// RFC 5869, with the secret as the key material.
  public func hkdfDerivedSymmetricKey<H: HashFunction, Salt: DataProtocol, SI: DataProtocol>(
    using hashFunction: H.Type, salt: Salt, sharedInfo: SI, outputByteCount: Int
  ) -> SymmetricKey {
    HKDF<H>.deriveKey(inputKeyMaterial: SymmetricKey(data: data), salt: salt, info: sharedInfo, outputByteCount: outputByteCount)
  }
  /// ANSI X9.63, also SEC 1, 3.6.1: Hash(secret | counter | info) one after the other, the counter of 32 bits from 1.
  public func x963DerivedSymmetricKey<H: HashFunction, SI: DataProtocol>(using hashFunction: H.Type, sharedInfo: SI, outputByteCount: Int) -> SymmetricKey {
    precondition(outputByteCount > 0)
    var key = Data(), counter: UInt32 = 1
    while key.count < outputByteCount {
      var hash = H()
      hash.update(data: data)
      Swift.withUnsafeBytes(of: counter.bigEndian) { hash.update(bufferPointer: $0) }
      hash.update(data: sharedInfo)
      key += bytes(hash.finalize())
      counter += 1
    }
    return SymmetricKey(data: key.prefix(outputByteCount))
  }
}

// X25519, RFC 7748.
extension Curve25519 {
  public enum KeyAgreement: Sendable {
    public struct PublicKey: Sendable {
      public let rawRepresentation: Data
      public init<D: ContiguousBytes>(rawRepresentation data: D) throws {
        rawRepresentation = bytes(data)
        guard rawRepresentation.count == 32 else { throw CryptoKitError.incorrectKeySize }
      }
    }
    public struct PrivateKey: Sendable {
      public let rawRepresentation: Data
      public init() { rawRepresentation = random(32) }
      public init<D: ContiguousBytes>(rawRepresentation data: D) throws {
        rawRepresentation = bytes(data)
        guard rawRepresentation.count == 32 else { throw CryptoKitError.incorrectKeySize }
      }
      public var publicKey: PublicKey { try! PublicKey(rawRepresentation: read(rawRepresentation) { k in output(32) { apx_x25519_public(k, $0) } }!) }
      /// Throws for the few public keys that would give zeros, whatever the private key is.
      public func sharedSecretFromKeyAgreement(with share: PublicKey) throws -> SharedSecret {
        let secret = read(rawRepresentation) { k in read(share.rawRepresentation) { p in output(32) { apx_x25519(k, p, $0) } } }
        guard let secret else { throw CryptoKitError.incorrectParameterSize }
        return SharedSecret(data: secret)
      }
    }
  }
}
extension Curve25519.KeyAgreement.PublicKey: HPKEDiffieHellmanPublicKey {
  public typealias EphemeralPrivateKey = Curve25519.KeyAgreement.PrivateKey
  public init<D: ContiguousBytes>(_ serialization: D, kem: HPKE.KEM) throws {
    guard kem == .Curve25519_HKDF_SHA256 else { throw HPKE.Errors.inconsistentCiphersuiteAndKey }
    try self.init(rawRepresentation: serialization)
  }
  public func hpkeRepresentation(kem: HPKE.KEM) throws -> Data {
    guard kem == .Curve25519_HKDF_SHA256 else { throw HPKE.Errors.inconsistentCiphersuiteAndKey }
    return rawRepresentation
  }
}
extension Curve25519.KeyAgreement.PrivateKey: HPKEDiffieHellmanPrivateKeyGeneration {}

// The two halves of HKDF, a code made in pieces, and AES key wrap.
extension HKDF {
  public static func extract<Salt: DataProtocol>(inputKeyMaterial key: SymmetricKey, salt: Salt?) -> HashedAuthenticationCode<H> {
    HMAC<H>.authenticationCode(for: key.bytes, using: SymmetricKey(data: salt.map { Data($0) } ?? Data()))
  }
  public static func expand<PRK: ContiguousBytes, Info: DataProtocol>(pseudoRandomKey prk: PRK, info: Info?, outputByteCount n: Int) -> SymmetricKey {
    precondition(n > 0 && n <= 255 * H.Digest.byteCount)
    let key = SymmetricKey(data: prk), info = info.map { Data($0) } ?? Data()
    var result = Data(), last = Data(), i: UInt8 = 1
    while result.count < n {
      last = HMAC<H>.authenticationCode(for: last + info + [i], using: key).data
      result += last
      i &+= 1
    }
    return SymmetricKey(data: result.prefix(n))
  }
}
extension AES {
  public enum KeyWrap: Sendable {
    public static func wrap(_ key: SymmetricKey, using wrapping: SymmetricKey) throws -> Data {
      let result = read(wrapping.bytes) { w in read(key.bytes) { k in output(key.bytes.count + 8) { apx_aes_wrap(1, w, k, $0) } } }
      guard let result else { throw CryptoKitError.wrapFailure }
      return result
    }
    public static func unwrap<D: DataProtocol>(_ wrapped: D, using wrapping: SymmetricKey) throws -> SymmetricKey {
      let data = Data(wrapped)
      let result = data.count < 24 ? nil : read(wrapping.bytes) { w in read(data) { d in output(data.count - 8) { apx_aes_wrap(0, w, d, $0) } } }
      guard let result else { throw CryptoKitError.unwrapFailure }
      return SymmetricKey(data: result)
    }
  }
}
