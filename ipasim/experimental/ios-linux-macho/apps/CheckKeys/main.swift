// CryptoKit's keys as an app uses them, compared with published vectors (Vectors.swift).
import CryptoKit
import Foundation

nonisolated(unsafe) var passed = 0, failed = 0
func expect<T: Equatable>(_ got: @autoclosure () throws -> T, _ want: T, _ what: String = "", line: Int = #line) {
  do {
    let value = try got()
    if value == want { passed += 1; return }
    print("FAIL \(line) \(what): got \(value), not \(want)")
  } catch { print("FAIL \(line) \(what): threw \(error)") }
  failed += 1
}
func refuses<T>(_ body: @autoclosure () throws -> T, _ error: some Error & Equatable, _ what: String = "", line: Int = #line) {
  func says(_ e: any Error) -> Bool { (e as? CryptoKitError).map { AnyHashable("\($0)") } == AnyHashable("\(error)") || "\(e)" == "\(error)" }
  do { _ = try body(); print("FAIL \(line) \(what): accepted"); failed += 1 } catch let e {
    if says(e) { passed += 1 } else { print("FAIL \(line) \(what): threw \(e), not \(error)"); failed += 1 }
  }
}
func hex(_ text: String) -> Data {
  let digits = Array(text.utf8)
  return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(String(decoding: digits[$0...($0 + 1)], as: UTF8.self), radix: 16)! })
}
func data(_ key: some ContiguousBytes) -> Data { key.withUnsafeBytes { Data($0) } }
let sample = Data("sample".utf8), four = Data([4])

// ---- The three curves. The same code for each: the types have nothing in common that code could be generic over. ----
func p256() throws {
  typealias Curve = P256
  let v = agreements[0], s = signatures[0]
  let key = try Curve.KeyAgreement.PrivateKey(rawRepresentation: hex(v.key)), peer = try Curve.KeyAgreement.PublicKey(rawRepresentation: hex(v.peer))
  expect(key.publicKey.rawRepresentation, hex(v.own))
  expect(try data(key.sharedSecretFromKeyAgreement(with: peer)), hex(v.secret))
  expect(key.x963Representation, four + hex(v.own) + hex(v.key))
  expect(try Curve.KeyAgreement.PublicKey(compressedRepresentation: peer.compressedRepresentation).x963Representation, four + hex(v.peer))
  let verifier = try Curve.Signing.PublicKey(rawRepresentation: hex(s.point)), signature = try Curve.Signing.ECDSASignature(rawRepresentation: hex(s.signature))
  expect(verifier.isValidSignature(signature, for: sample), true)
  expect(verifier.isValidSignature(signature, for: SHA256.hash(data: sample)), true)
  expect(verifier.isValidSignature(signature, for: Data("simple".utf8)), false)
  expect(try Curve.Signing.ECDSASignature(derRepresentation: signature.derRepresentation).rawRepresentation, hex(s.signature))
  let signer = try Curve.Signing.PrivateKey(pemRepresentation: files[0])
  expect(signer.publicKey.derRepresentation, hex(publicFiles[0]))
  expect(try Curve.Signing.PublicKey(derRepresentation: hex(publicFiles[0])).x963Representation, signer.publicKey.x963Representation)
  expect(try Curve.Signing.PublicKey(pemRepresentation: signer.publicKey.pemRepresentation).rawRepresentation, signer.publicKey.rawRepresentation)
  expect(try Curve.Signing.PrivateKey(pemRepresentation: signer.pemRepresentation).x963Representation, signer.x963Representation)
  expect(try Curve.Signing.PrivateKey(derRepresentation: signer.derRepresentation).rawRepresentation, signer.rawRepresentation)
  expect(signer.publicKey.isValidSignature(try signer.signature(for: sample), for: sample), true)
  expect(signer.publicKey.isValidSignature(try signer.signature(for: SHA512.hash(data: sample)), for: SHA512.hash(data: sample)), true)
  for _ in 0..<8 {  // a random key has a compact form by chance only every second time, unless it is made for it
    let compact = Curve.KeyAgreement.PrivateKey(), form = compact.publicKey.compactRepresentation
    expect(form?.count, 32)
    expect(try form.map { try Curve.KeyAgreement.PublicKey(compactRepresentation: $0).rawRepresentation }, compact.publicKey.rawRepresentation)
  }
  expect((0..<40).contains { _ in Curve.Signing.PrivateKey(compactRepresentable: false).publicKey.compactRepresentation == nil }, true, "some are not compact")
}
func p384() throws {
  typealias Curve = P384
  let v = agreements[1], s = signatures[1]
  let key = try Curve.KeyAgreement.PrivateKey(rawRepresentation: hex(v.key)), peer = try Curve.KeyAgreement.PublicKey(rawRepresentation: hex(v.peer))
  expect(key.publicKey.rawRepresentation, hex(v.own))
  expect(try data(key.sharedSecretFromKeyAgreement(with: peer)), hex(v.secret))
  expect(try Curve.KeyAgreement.PublicKey(compressedRepresentation: peer.compressedRepresentation).x963Representation, four + hex(v.peer))
  let verifier = try Curve.Signing.PublicKey(rawRepresentation: hex(s.point)), signature = try Curve.Signing.ECDSASignature(rawRepresentation: hex(s.signature))
  expect(verifier.isValidSignature(signature, for: sample), true)
  expect(verifier.isValidSignature(signature, for: SHA384.hash(data: sample)), true)
  expect(verifier.isValidSignature(signature, for: Data("simple".utf8)), false)
  expect(try Curve.Signing.ECDSASignature(derRepresentation: signature.derRepresentation).rawRepresentation, hex(s.signature))
  let signer = try Curve.Signing.PrivateKey(pemRepresentation: files[1])
  expect(signer.publicKey.derRepresentation, hex(publicFiles[1]))
  expect(try Curve.Signing.PrivateKey(pemRepresentation: signer.pemRepresentation).x963Representation, signer.x963Representation)
  expect(signer.publicKey.isValidSignature(try signer.signature(for: sample), for: sample), true)
  expect(Curve.KeyAgreement.PrivateKey().publicKey.compactRepresentation?.count, 48)
}
func p521() throws {
  typealias Curve = P521
  let v = agreements[2], s = signatures[2]
  let key = try Curve.KeyAgreement.PrivateKey(rawRepresentation: hex(v.key)), peer = try Curve.KeyAgreement.PublicKey(rawRepresentation: hex(v.peer))
  expect(key.publicKey.rawRepresentation, hex(v.own))
  expect(try data(key.sharedSecretFromKeyAgreement(with: peer)), hex(v.secret))
  expect(try Curve.KeyAgreement.PublicKey(compressedRepresentation: peer.compressedRepresentation).x963Representation, four + hex(v.peer))
  let verifier = try Curve.Signing.PublicKey(rawRepresentation: hex(s.point)), signature = try Curve.Signing.ECDSASignature(rawRepresentation: hex(s.signature))
  expect(verifier.isValidSignature(signature, for: sample), true)
  expect(verifier.isValidSignature(signature, for: SHA512.hash(data: sample)), true)
  expect(verifier.isValidSignature(signature, for: Data("simple".utf8)), false)
  expect(try Curve.Signing.ECDSASignature(derRepresentation: signature.derRepresentation).rawRepresentation, hex(s.signature))
  let signer = try Curve.Signing.PrivateKey(pemRepresentation: files[2])
  expect(signer.publicKey.derRepresentation, hex(publicFiles[2]))
  expect(try Curve.Signing.PrivateKey(pemRepresentation: signer.pemRepresentation).x963Representation, signer.x963Representation)
  expect(signer.publicKey.isValidSignature(try signer.signature(for: sample), for: sample), true)
  expect(Curve.KeyAgreement.PrivateKey().publicKey.compactRepresentation?.count, 66)
}

/// What a server or a damaged file may give.
func damaged() throws {
  let point = four + hex(agreements[0].peer)
  var off = point
  off[40] ^= 1
  refuses(try P256.KeyAgreement.PublicKey(x963Representation: off), CryptoKitError.incorrectParameterSize, "a point beside the curve")
  refuses(try P256.KeyAgreement.PublicKey(x963Representation: Data([0])), CryptoKitError.incorrectParameterSize, "infinity")
  refuses(try P256.KeyAgreement.PublicKey(x963Representation: Data()), CryptoKitError.incorrectParameterSize)
  refuses(try P256.KeyAgreement.PublicKey(rawRepresentation: point), CryptoKitError.incorrectParameterSize, "X9.63 for raw")
  refuses(try P384.KeyAgreement.PublicKey(x963Representation: point), CryptoKitError.incorrectParameterSize, "another curve")
  refuses(try P256.Signing.PrivateKey(rawRepresentation: Data(count: 32)), CryptoKitError.incorrectParameterSize, "zero")
  refuses(try P256.Signing.PrivateKey(rawRepresentation: Data(repeating: 255, count: 32)), CryptoKitError.incorrectParameterSize, "above the order")
  refuses(try P256.Signing.PrivateKey(rawRepresentation: Data(count: 31)), CryptoKitError.incorrectKeySize)
  let one = P256.Signing.PrivateKey(), two = P256.Signing.PrivateKey()
  refuses(try P256.Signing.PrivateKey(x963Representation: one.publicKey.x963Representation + two.rawRepresentation), CryptoKitError.incorrectParameterSize, "two keys")
  refuses(try P384.Signing.PrivateKey(pemRepresentation: files[0]), CryptoKitASN1Error.invalidASN1Object, "P-256 in a file for P-384")
  refuses(try P256.Signing.PublicKey(pemRepresentation: files[0]), CryptoKitASN1Error.invalidPEMDocument, "a private key for a public one")
  refuses(try P256.Signing.PrivateKey(pemRepresentation: "hello"), CryptoKitASN1Error.invalidPEMDocument)
  refuses(try P256.Signing.ECDSASignature(derRepresentation: Data([0x30, 0x80, 1])), CryptoKitASN1Error.invalidASN1Object)
  refuses(try P256.Signing.ECDSASignature(rawRepresentation: Data(count: 63)), CryptoKitError.incorrectParameterSize)
  let der = one.derRepresentation  // cut and changed files: an error, or a key, and nothing else
  for i in stride(from: 0, to: der.count, by: 11) { refuses(try P256.Signing.PrivateKey(derRepresentation: der.prefix(i)), CryptoKitASN1Error.invalidASN1Object, "\(i) bytes") }
  var read = 0
  for i in stride(from: 1, to: der.count, by: 13) {
    var changed = der
    changed[i] ^= 0x41
    if let key = try? P256.Signing.PrivateKey(derRepresentation: changed) { read += 1; _ = key.derRepresentation }
  }
  expect(read < der.count, true)
  refuses(try Curve25519.KeyAgreement.PrivateKey().sharedSecretFromKeyAgreement(with: .init(rawRepresentation: Data(count: 32))), CryptoKitError.incorrectParameterSize, "small order")
}

func curve25519() throws {  // RFC 7748, 6.1
  let a = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"))
  let b = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb"))
  expect(a.publicKey.rawRepresentation, hex("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a"))
  expect(b.publicKey.rawRepresentation, hex("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f"))
  let secret = try a.sharedSecretFromKeyAgreement(with: b.publicKey)
  expect(data(secret), hex("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742"))
  expect(secret == (try b.sharedSecretFromKeyAgreement(with: a.publicKey)), true)
  expect(data(secret.x963DerivedSymmetricKey(using: SHA256.self, sharedInfo: Data("info".utf8), outputByteCount: 100)), hex(derived[0]))
  expect(data(secret.x963DerivedSymmetricKey(using: SHA512.self, sharedInfo: Data("info".utf8), outputByteCount: 100)), hex(derived[1]))
  let hkdf = secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data([1, 2]), sharedInfo: Data([3]), outputByteCount: 32)
  expect(hkdf, HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data([1, 2]), info: Data([3]), outputByteCount: 32))
  expect("\(secret)".contains("4a5d"), false, "the secret in a log")
}

func derivation() throws {  // RFC 5869, A.1, in its two halves; RFC 3394, 4.1 and 4.6
  let prk = HKDF<SHA256>.extract(inputKeyMaterial: SymmetricKey(data: Data(repeating: 11, count: 22)), salt: Data(0...12))
  expect(data(prk), hex("077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5"))
  expect(data(HKDF<SHA256>.expand(pseudoRandomKey: prk, info: Data(240...249), outputByteCount: 42)),
         hex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"))
  let kek = SymmetricKey(data: Data(0...31)), key = SymmetricKey(data: hex("00112233445566778899aabbccddeeff000102030405060708090a0b0c0d0e0f"))
  let wrapped = try AES.KeyWrap.wrap(key, using: kek)
  expect(wrapped, hex("28c9f404c4b810f4cbccb35cfb87f8263f5786e2d80ed326cbc7f0e71a99f43bfb988b9b7a02dd21"))
  expect(try AES.KeyWrap.unwrap(wrapped, using: kek), key)
  refuses(try AES.KeyWrap.unwrap(wrapped, using: key), CryptoKitError.unwrapFailure)
}

/// The receiver's side of the vectors: the sender's needs a key that it makes itself.
func hpke() throws {
  func check<K: HPKEDiffieHellmanPrivateKey>(_ key: K, _ v: Sealed) throws {
    let kem: [Int: HPKE.KEM] = [16: .P256_HKDF_SHA256, 18: .P521_HKDF_SHA512, 32: .Curve25519_HKDF_SHA256]
    let kdf: [Int: HPKE.KDF] = [1: .HKDF_SHA256, 3: .HKDF_SHA512], aead: [Int: HPKE.AEAD] = [1: .AES_GCM_128, 2: .AES_GCM_256, 3: .chaChaPoly, 65535: .exportOnly]
    let suite = HPKE.Ciphersuite(kem: kem[v.kem]!, kdf: kdf[v.kdf]!, aead: aead[v.aead]!), psk = SymmetricKey(data: hex(v.psk)), id = hex(v.pskID)
    let sender = v.sender.isEmpty ? nil : try K.PublicKey(hex(v.sender), kem: suite.kem)
    var r: HPKE.Recipient = switch (sender, v.psk.isEmpty) {
    case (nil, true): try .init(privateKey: key, ciphersuite: suite, info: hex(v.info), encapsulatedKey: hex(v.enc))
    case (nil, false): try .init(privateKey: key, ciphersuite: suite, info: hex(v.info), encapsulatedKey: hex(v.enc), presharedKey: psk, presharedKeyIdentifier: id)
    case (let s?, true): try .init(privateKey: key, ciphersuite: suite, info: hex(v.info), encapsulatedKey: hex(v.enc), authenticatedBy: s)
    case (let s?, false):
      try .init(privateKey: key, ciphersuite: suite, info: hex(v.info), encapsulatedKey: hex(v.enc), authenticatedBy: s, presharedKey: psk, presharedKeyIdentifier: id)
    }
    for e in v.exports { expect(try data(r.exportSecret(context: hex(e.context), outputByteCount: 32)), hex(e.value)) }
    if suite.aead == .exportOnly { refuses(try r.open(Data(count: 20)), HPKE.Errors.exportOnlyMode); return }
    for (i, m) in v.messages.enumerated() {
      if i == 1 { refuses(try r.open(hex(v.messages[0].sealed), authenticating: hex(m.aad)), CryptoKitError.authenticationFailure, "the first message again") }
      expect(try r.open(hex(m.sealed), authenticating: hex(m.aad)), hex(m.clear), "suite \(v.kem) \(v.kdf) \(v.aead)")
    }
  }
  for v in sealed {
    switch v.kem {
    case 16: try check(P256.KeyAgreement.PrivateKey(rawRepresentation: hex(v.key)), v)
    case 18: try check(P521.KeyAgreement.PrivateKey(rawRepresentation: hex(v.key)), v)
    default: try check(Curve25519.KeyAgreement.PrivateKey(rawRepresentation: hex(v.key)), v)
    }
  }
  func there<K: HPKEDiffieHellmanPrivateKeyGeneration>(_: K.Type, _ suite: HPKE.Ciphersuite) throws {
    let own = try K(), peer = try K(), info = Data("chat".utf8)
    var s = try HPKE.Sender(recipientKey: peer.publicKey, ciphersuite: suite, info: info, authenticatedBy: own)
    var r = try HPKE.Recipient(privateKey: peer, ciphersuite: suite, info: info, encapsulatedKey: s.encapsulatedKey, authenticatedBy: own.publicKey)
    for text in ["one", "", "three"] { expect(try r.open(s.seal(Data(text.utf8))), Data(text.utf8)) }
    var other = try HPKE.Recipient(privateKey: peer, ciphersuite: suite, info: info, encapsulatedKey: s.encapsulatedKey, authenticatedBy: peer.publicKey)
    refuses(try other.open(s.seal(sample)), CryptoKitError.authenticationFailure, "another sender")
  }
  try there(P256.KeyAgreement.PrivateKey.self, .P256_SHA256_AES_GCM_256)
  try there(P384.KeyAgreement.PrivateKey.self, .P384_SHA384_AES_GCM_256)
  try there(P521.KeyAgreement.PrivateKey.self, .P521_SHA512_AES_GCM_256)
  try there(Curve25519.KeyAgreement.PrivateKey.self, .Curve25519_SHA256_ChachaPoly)
  refuses(try HPKE.Sender(recipientKey: P256.KeyAgreement.PrivateKey().publicKey, ciphersuite: .Curve25519_SHA256_ChachaPoly, info: Data()), HPKE.Errors.inconsistentCiphersuiteAndKey)
}

func enclave() {
  expect(SecureEnclave.isAvailable, false)
  refuses(try SecureEnclave.P256.Signing.PrivateKey(), CryptoKitError.underlyingCoreCryptoError(error: -4))
}

for (name, run) in [("P-256", p256), ("P-384", p384), ("P-521", p521), ("damaged", damaged), ("Curve25519", curve25519), ("derivation", derivation),
                    ("HPKE", hpke), ("Secure Enclave", enclave)] as [(String, () throws -> Void)] {
  let before = (passed, failed)
  do { try run() } catch { print("FAIL \(name): \(error)"); failed += 1 }
  print("\(failed == before.1 ? "PASS" : "FAIL") \(name) (\(passed - before.0) checks)")
}
print("DONE \(passed + failed) checks, \(failed) failed")
