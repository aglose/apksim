import Foundation
@_implementationOnly import _ApxCrypto

public enum CryptoKitASN1Error: Error, Equatable {
  case invalidFieldIdentifier, unexpectedFieldType, invalidObjectIdentifier, invalidASN1Object, invalidASN1IntegerEncoding
  case truncatedASN1Field, unsupportedFieldLength, invalidPEMDocument
}

func bytes<D: ContiguousBytes>(_ data: D) -> Data { data.withUnsafeBytes { Data($0) } }

/// What the C side writes when it says itself how much that is.
private func written(_ most: Int, _ body: (UnsafeMutableRawPointer?) -> Int) -> Data? {
  var result = Data(count: most)
  let n = result.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in body(p.baseAddress) }
  return n > 0 ? Data(result.prefix(n)) : nil
}

func signature(_ data: Data, toDER: Bool, _ size: Int) -> Data? {
  read(data) { d in written(160) { apx_ec_signature_der(d, toDER ? 1 : 0, Int32(size), $0, 160) } }
}

/// A point of one of the three curves, known to be on it. `size`: the bytes of a coordinate, by which the curves are told apart.
struct ECPublicKey: Sendable {
  let size: Int, point: Data
  init(size: Int, trusted point: Data) { self.size = size; self.point = point }
  init(_ size: Int, _ from: Data, counts: [Int]) throws {
    guard counts.contains(from.count) else { throw CryptoKitError.incorrectParameterSize }
    // UNDOCUMENTED: which error a point beside the curve gives.
    guard let point = read(from, { p in output(1 + 2 * size) { apx_ec_point(Int32(size), p, $0) } }) else { throw CryptoKitError.incorrectParameterSize }
    self.init(size: size, trusted: point)
  }
  init(_ size: Int, der: Data) throws {
    guard let point = read(der, { d in output(1 + 2 * size) { apx_ec_key_from_der(Int32(size), d, 0, $0) } }) else { throw CryptoKitASN1Error.invalidASN1Object }
    self.init(size: size, trusted: point)
  }
  var isCompact: Bool { read(point) { apx_ec_is_compact(Int32(size), $0) == 1 } }
  var compressed: Data { read(point) { p in output(1 + size) { apx_ec_compressed(Int32(size), p, $0) } }! }
  var der: Data { read(point) { p in written(512) { apx_ec_key_der(Int32(size), p, 0, $0, 512) } }! }
  func accepts(_ signature: Data, _ digest: Data) -> Bool {
    read(point) { p in read(digest) { d in read(signature) { apx_ec_verify(Int32(size), p, d, $0) == 1 } } }
  }
}

struct ECPrivateKey: Sendable {
  let size: Int, x963: Data
  init(_ size: Int, compact: Bool) {
    self.size = size
    guard let key = output(1 + 3 * size, { apx_ec_random(Int32(size), compact ? 1 : 0, $0) }) else { fatalError("CryptoKit: random generator failed") }
    x963 = key
  }
  init(_ size: Int, raw: Data) throws {
    guard raw.count == size else { throw CryptoKitError.incorrectKeySize }
    guard let point = read(raw, { k in output(1 + 2 * size) { apx_ec_public(k, $0) } }) else { throw CryptoKitError.incorrectParameterSize }
    self.size = size
    x963 = point + raw
  }
  init(_ size: Int, x963 key: Data) throws {
    guard key.count == 1 + 3 * size else { throw CryptoKitError.incorrectParameterSize }
    try self.init(size, raw: Data(key.suffix(size)))
    guard equal(x963, key) else { throw CryptoKitError.incorrectParameterSize }  // another key's public half
  }
  init(_ size: Int, der: Data) throws {
    guard let key = read(der, { d in output(1 + 3 * size) { apx_ec_key_from_der(Int32(size), d, 1, $0) } }) else { throw CryptoKitASN1Error.invalidASN1Object }
    self.size = size
    x963 = key
  }
  var publicKey: ECPublicKey { ECPublicKey(size: size, trusted: Data(x963.prefix(1 + 2 * size))) }
  var der: Data { read(x963) { k in written(512) { apx_ec_key_der(Int32(size), k, 1, $0, 512) } }! }
  func sign(_ digest: Data) throws -> Data {
    let result = read(x963) { k in read(digest) { d in output(2 * size) { apx_ec_sign(Int32(size), k, d, $0) } } }
    guard let result else { throw CryptoKitError.authenticationFailure }
    return result
  }
  func agree(with peer: ECPublicKey) throws -> SharedSecret {
    let secret = read(x963) { k in read(peer.point) { p in output(size) { apx_ec_agree(Int32(size), k, p, $0) } } }
    guard let secret else { throw CryptoKitError.incorrectParameterSize }
    return SharedSecret(data: secret)
  }
}

// RFC 7468: one document, whose label says what it is, in lines of 64 characters.
func pem(_ der: Data, _ label: String) -> String {
  let text = Array(der.base64EncodedString())
  let lines = stride(from: 0, to: text.count, by: 64).map { String(text[$0..<min($0 + 64, text.count)]) }
  return (["-----BEGIN \(label)-----"] + lines + ["-----END \(label)-----"]).joined(separator: "\n")
}
func pem(_ text: String, _ labels: [String]) throws -> Data {
  let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  for label in labels where lines.first == "-----BEGIN \(label)-----" && lines.last == "-----END \(label)-----" {
    if let der = Data(base64Encoded: lines.dropFirst().dropLast().joined()), !der.isEmpty { return der }
  }
  throw CryptoKitASN1Error.invalidPEMDocument
}
