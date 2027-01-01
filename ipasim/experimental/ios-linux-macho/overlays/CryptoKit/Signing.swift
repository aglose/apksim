import Foundation
@_implementationOnly import _ApxCrypto

public enum Curve25519: Sendable {
  public enum Signing: Sendable {
    public struct PublicKey: Sendable {
      public let rawRepresentation: Data
      public init<D: ContiguousBytes>(rawRepresentation data: D) throws {
        rawRepresentation = data.withUnsafeBytes { Data($0) }
        guard rawRepresentation.count == 32 else { throw CryptoKitError.incorrectKeySize }
      }
      public func isValidSignature<S: DataProtocol, D: DataProtocol>(_ signature: S, for data: D) -> Bool {
        read(rawRepresentation) { p in read(Data(signature)) { s in read(Data(data)) { d in
          apx_ed25519_verify(p, s, d) == 1
        }}}
      }
    }
    public struct PrivateKey: Sendable {
      public let rawRepresentation: Data
      public init() { rawRepresentation = random(32) }
      public init<D: ContiguousBytes>(rawRepresentation data: D) throws {
        rawRepresentation = data.withUnsafeBytes { Data($0) }
        guard rawRepresentation.count == 32 else { throw CryptoKitError.incorrectKeySize }
      }
      public var publicKey: PublicKey {
        let bytes = read(rawRepresentation) { k in output(32) { apx_ed25519_public(k, $0) } }
        return try! PublicKey(rawRepresentation: bytes!)
      }
      public func signature<D: DataProtocol>(for data: D) throws -> Data {
        let signature = read(rawRepresentation) { k in read(Data(data)) { d in output(64) { apx_ed25519_sign(k, d, $0) } } }
        guard let signature else { throw CryptoKitError.authenticationFailure }
        return signature
      }
    }
  }
}
