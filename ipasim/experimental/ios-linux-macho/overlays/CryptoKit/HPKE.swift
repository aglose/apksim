// Hybrid public key encryption: RFC 9180, whose names the code uses.
import Foundation

public protocol HPKEPublicKeySerialization: Sendable {
  init<D: ContiguousBytes>(_ serialization: D, kem: HPKE.KEM) throws
  func hpkeRepresentation(kem: HPKE.KEM) throws -> Data
}
public protocol HPKEDiffieHellmanPublicKey: HPKEPublicKeySerialization where EphemeralPrivateKey.PublicKey == Self {
  associatedtype EphemeralPrivateKey: HPKEDiffieHellmanPrivateKeyGeneration
}
public protocol DiffieHellmanKeyAgreement: Sendable {
  associatedtype PublicKey: Sendable
  var publicKey: PublicKey { get }
  func sharedSecretFromKeyAgreement(with publicKeyShare: PublicKey) throws -> SharedSecret
}
public protocol HPKEDiffieHellmanPrivateKey: DiffieHellmanKeyAgreement where PublicKey: HPKEDiffieHellmanPublicKey {}
public protocol HPKEDiffieHellmanPrivateKeyGeneration: HPKEDiffieHellmanPrivateKey {
  init() throws
}

private func I2OSP(_ value: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * (count - 1 - $0))) }) }

public enum HPKE: Sendable {
  public enum Errors: Error, Equatable {
    case inconsistentParameters, inconsistentCiphersuiteAndKey, exportOnlyMode, inconsistentPSKInputs, expectedPSK, unexpectedPSK
    case outOfRangeSequenceNumber, ciphertextTooShort
  }
  public enum KEM: CaseIterable, Hashable, Sendable {
    case P256_HKDF_SHA256, P384_HKDF_SHA384, P521_HKDF_SHA512, Curve25519_HKDF_SHA256
    var id: Int { switch self { case .P256_HKDF_SHA256: 0x10; case .P384_HKDF_SHA384: 0x11; case .P521_HKDF_SHA512: 0x12; case .Curve25519_HKDF_SHA256: 0x20 } }
    var kdf: KDF { switch self { case .P384_HKDF_SHA384: .HKDF_SHA384; case .P521_HKDF_SHA512: .HKDF_SHA512; default: .HKDF_SHA256 } }
  }
  public enum KDF: CaseIterable, Hashable, Sendable {
    case HKDF_SHA256, HKDF_SHA384, HKDF_SHA512
    var id: Int { switch self { case .HKDF_SHA256: 1; case .HKDF_SHA384: 2; case .HKDF_SHA512: 3 } }
    var size: Int { switch self { case .HKDF_SHA256: 32; case .HKDF_SHA384: 48; case .HKDF_SHA512: 64 } }
    func labeledExtract(_ suite: Data, _ salt: Data, _ label: String, _ ikm: Data) -> Data {
      let key = SymmetricKey(data: Data("HPKE-v1".utf8) + suite + Data(label.utf8) + ikm)
      switch self {
      case .HKDF_SHA256: return HKDF<SHA256>.extract(inputKeyMaterial: key, salt: salt).data
      case .HKDF_SHA384: return HKDF<SHA384>.extract(inputKeyMaterial: key, salt: salt).data
      case .HKDF_SHA512: return HKDF<SHA512>.extract(inputKeyMaterial: key, salt: salt).data
      }
    }
    func labeledExpand(_ suite: Data, _ prk: Data, _ label: String, _ info: Data, _ count: Int) -> Data {
      let info = I2OSP(count, 2) + Data("HPKE-v1".utf8) + suite + Data(label.utf8) + info
      switch self {
      case .HKDF_SHA256: return HKDF<SHA256>.expand(pseudoRandomKey: prk, info: info, outputByteCount: count).bytes
      case .HKDF_SHA384: return HKDF<SHA384>.expand(pseudoRandomKey: prk, info: info, outputByteCount: count).bytes
      case .HKDF_SHA512: return HKDF<SHA512>.expand(pseudoRandomKey: prk, info: info, outputByteCount: count).bytes
      }
    }
  }
  public enum AEAD: CaseIterable, Hashable, Sendable {
    case AES_GCM_128, AES_GCM_256, chaChaPoly, exportOnly
    var id: Int { switch self { case .AES_GCM_128: 1; case .AES_GCM_256: 2; case .chaChaPoly: 3; case .exportOnly: 0xffff } }
    var keySize: Int { switch self { case .AES_GCM_128: 16; case .exportOnly: 0; default: 32 } }
  }
  public struct Ciphersuite: Sendable {
    public let kem: KEM, kdf: KDF, aead: AEAD
    public init(kem: KEM, kdf: KDF, aead: AEAD) { self.kem = kem; self.kdf = kdf; self.aead = aead }
    public static let P256_SHA256_AES_GCM_256 = Self(kem: .P256_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_256)
    public static let P384_SHA384_AES_GCM_256 = Self(kem: .P384_HKDF_SHA384, kdf: .HKDF_SHA384, aead: .AES_GCM_256)
    public static let P521_SHA512_AES_GCM_256 = Self(kem: .P521_HKDF_SHA512, kdf: .HKDF_SHA512, aead: .AES_GCM_256)
    public static let Curve25519_SHA256_ChachaPoly = Self(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .chaChaPoly)
    var id: Data { Data("HPKE".utf8) + I2OSP(kem.id, 2) + I2OSP(kdf.id, 2) + I2OSP(aead.id, 2) }
  }

  /// ExtractAndExpand of a DH-based KEM (4.1).
  static func secret(_ kem: KEM, _ dh: Data, _ context: Data) -> Data {
    let suite = Data("KEM".utf8) + I2OSP(kem.id, 2), kdf = kem.kdf
    return kdf.labeledExpand(suite, kdf.labeledExtract(suite, Data(), "eae_prk", dh), "shared_secret", context, kdf.size)
  }

  /// A side's keys and how many messages it has seen (5.1, 5.2).
  struct Context: Sendable {
    let suite: Ciphersuite, key: SymmetricKey, base: Data, exporter: Data
    var sequence: UInt64 = 0
    init(_ suite: Ciphersuite, auth: Bool, secret: Data, info: Data, psk: SymmetricKey?, pskID: Data?) throws {
      let kdf = suite.kdf, id = suite.id, psk = psk?.bytes ?? Data(), pskID = pskID ?? Data()
      guard psk.isEmpty == pskID.isEmpty else { throw Errors.inconsistentPSKInputs }
      let mode = (psk.isEmpty ? 0 : 1) + (auth ? 2 : 0)
      let context = I2OSP(mode, 1) + kdf.labeledExtract(id, Data(), "psk_id_hash", pskID) + kdf.labeledExtract(id, Data(), "info_hash", info)
      let s = kdf.labeledExtract(id, secret, "secret", psk)
      self.suite = suite
      let sealed = suite.aead != .exportOnly
      key = SymmetricKey(data: sealed ? kdf.labeledExpand(id, s, "key", context, suite.aead.keySize) : Data())
      base = sealed ? kdf.labeledExpand(id, s, "base_nonce", context, 12) : Data()
      exporter = kdf.labeledExpand(id, s, "exp", context, kdf.size)
    }
    func export(_ context: Data, _ count: Int) throws -> SymmetricKey {
      guard count > 0, count <= 255 * suite.kdf.size else { throw Errors.inconsistentParameters }
      return SymmetricKey(data: suite.kdf.labeledExpand(suite.id, exporter, "sec", context, count))
    }
    func nonce() throws -> Data {
      guard suite.aead != .exportOnly else { throw Errors.exportOnlyMode }
      guard sequence < .max else { throw Errors.outOfRangeSequenceNumber }
      var n = base
      for i in 0..<8 { n[n.startIndex + 11 - i] ^= UInt8(truncatingIfNeeded: sequence >> (8 * UInt64(i))) }
      return n
    }
    mutating func seal(_ message: Data, _ aad: Data) throws -> Data {
      let nonce = try nonce(), result: Data
      if suite.aead == .chaChaPoly {
        let box = try ChaChaPoly.seal(message, using: key, nonce: ChaChaPoly.Nonce(data: nonce), authenticating: aad)
        result = box.ciphertext + box.tag
      } else {
        let box = try AES.GCM.seal(message, using: key, nonce: AES.GCM.Nonce(data: nonce), authenticating: aad)
        result = box.ciphertext + box.tag
      }
      sequence += 1
      return result
    }
    mutating func open(_ data: Data, _ aad: Data) throws -> Data {
      let nonce = try nonce(), result: Data
      guard data.count >= 16 else { throw Errors.ciphertextTooShort }
      if suite.aead == .chaChaPoly {
        result = try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: nonce + data), using: key, authenticating: aad)
      } else {
        result = try AES.GCM.open(AES.GCM.SealedBox(combined: nonce + data), using: key, authenticating: aad)
      }
      sequence += 1  // only now: a damaged message does not move the receiver on
      return result
    }
  }

  public struct Sender: Sendable {
    var context: Context
    /// What the receiver needs first: the public half of a key made for this one conversation.
    public let encapsulatedKey: Data
    private init<PK: HPKEDiffieHellmanPublicKey, SK: HPKEDiffieHellmanPrivateKey>(
      _ recipient: PK, _ suite: Ciphersuite, _ info: Data, _ own: SK?, _ psk: SymmetricKey?, _ pskID: Data?) throws where SK.PublicKey == PK {
      let kem = suite.kem, ephemeral = try PK.EphemeralPrivateKey(), enc = try ephemeral.publicKey.hpkeRepresentation(kem: kem)
      var dh = try ephemeral.sharedSecretFromKeyAgreement(with: recipient).data, context = enc + (try recipient.hpkeRepresentation(kem: kem))
      if let own {
        dh += try own.sharedSecretFromKeyAgreement(with: recipient).data
        context += try own.publicKey.hpkeRepresentation(kem: kem)
      }
      self.context = try Context(suite, auth: own != nil, secret: HPKE.secret(kem, dh, context), info: info, psk: psk, pskID: pskID)
      encapsulatedKey = enc
    }
    public init<PK: HPKEDiffieHellmanPublicKey>(recipientKey: PK, ciphersuite: Ciphersuite, info: Data) throws {
      try self.init(recipientKey, ciphersuite, info, PK.EphemeralPrivateKey?.none, nil, nil)
    }
    public init<PK: HPKEDiffieHellmanPublicKey>(
      recipientKey: PK, ciphersuite: Ciphersuite, info: Data, presharedKey psk: SymmetricKey, presharedKeyIdentifier id: Data) throws {
      try self.init(recipientKey, ciphersuite, info, PK.EphemeralPrivateKey?.none, psk, id)
    }
    public init<SK: HPKEDiffieHellmanPrivateKey>(recipientKey: SK.PublicKey, ciphersuite: Ciphersuite, info: Data, authenticatedBy key: SK) throws {
      try self.init(recipientKey, ciphersuite, info, key, nil, nil)
    }
    public init<SK: HPKEDiffieHellmanPrivateKey>(recipientKey: SK.PublicKey, ciphersuite: Ciphersuite, info: Data, authenticatedBy key: SK,
                                                 presharedKey psk: SymmetricKey, presharedKeyIdentifier id: Data) throws {
      try self.init(recipientKey, ciphersuite, info, key, psk, id)
    }
    public mutating func seal<M: DataProtocol, AD: DataProtocol>(_ message: M, authenticating data: AD) throws -> Data {
      try context.seal(Data(message), Data(data))
    }
    public mutating func seal<M: DataProtocol>(_ message: M) throws -> Data { try context.seal(Data(message), Data()) }
    public func exportSecret<C: DataProtocol>(context c: C, outputByteCount: Int) throws -> SymmetricKey { try context.export(Data(c), outputByteCount) }
  }

  public struct Recipient: Sendable {
    var context: Context
    private init<SK: HPKEDiffieHellmanPrivateKey>(
      _ key: SK, _ suite: Ciphersuite, _ info: Data, _ enc: Data, _ sender: SK.PublicKey?, _ psk: SymmetricKey?, _ pskID: Data?) throws {
      let kem = suite.kem, ephemeral = try SK.PublicKey(enc, kem: kem)
      var dh = try key.sharedSecretFromKeyAgreement(with: ephemeral).data, context = enc + (try key.publicKey.hpkeRepresentation(kem: kem))
      if let sender {
        dh += try key.sharedSecretFromKeyAgreement(with: sender).data
        context += try sender.hpkeRepresentation(kem: kem)
      }
      self.context = try Context(suite, auth: sender != nil, secret: HPKE.secret(kem, dh, context), info: info, psk: psk, pskID: pskID)
    }
    public init<SK: HPKEDiffieHellmanPrivateKey>(privateKey: SK, ciphersuite: Ciphersuite, info: Data, encapsulatedKey: Data) throws {
      try self.init(privateKey, ciphersuite, info, encapsulatedKey, nil, nil, nil)
    }
    public init<SK: HPKEDiffieHellmanPrivateKey>(privateKey: SK, ciphersuite: Ciphersuite, info: Data, encapsulatedKey: Data,
                                                 presharedKey psk: SymmetricKey, presharedKeyIdentifier id: Data) throws {
      try self.init(privateKey, ciphersuite, info, encapsulatedKey, nil, psk, id)
    }
    public init<SK: HPKEDiffieHellmanPrivateKey>(privateKey: SK, ciphersuite: Ciphersuite, info: Data, encapsulatedKey: Data,
                                                 authenticatedBy key: SK.PublicKey) throws {
      try self.init(privateKey, ciphersuite, info, encapsulatedKey, key, nil, nil)
    }
    public init<SK: HPKEDiffieHellmanPrivateKey>(privateKey: SK, ciphersuite: Ciphersuite, info: Data, encapsulatedKey: Data,
                                                 authenticatedBy key: SK.PublicKey, presharedKey psk: SymmetricKey, presharedKeyIdentifier id: Data) throws {
      try self.init(privateKey, ciphersuite, info, encapsulatedKey, key, psk, id)
    }
    public mutating func open<C: DataProtocol, AD: DataProtocol>(_ ciphertext: C, authenticating data: AD) throws -> Data {
      try context.open(Data(ciphertext), Data(data))
    }
    public mutating func open<C: DataProtocol>(_ ciphertext: C) throws -> Data { try context.open(Data(ciphertext), Data()) }
    public func exportSecret<C: DataProtocol>(context c: C, outputByteCount: Int) throws -> SymmetricKey { try context.export(Data(c), outputByteCount) }
  }
}
