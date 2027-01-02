@_exported import AuthenticationServices
import Foundation
import UIKit

@_silgen_name("apx_gap") private func gap(_ text: UnsafePointer<CChar>)

public struct ASAutoFillURLScope: Hashable, Codable, Sendable {
  // UNDOCUMENTED: what the raw values are.
  public enum Scheme: String, Codable, Sendable { case http, https }
  public let scheme: Scheme
  public let host: String
  public let port: Int?
  public let path: String
  public init(scheme: Scheme, host: String, port: Int? = nil, path: String = "") {
    self.scheme = scheme
    self.host = host
    self.port = port
    self.path = path
  }
  public init?(url: URL) {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
          let host = url.host, !host.isEmpty else { return nil }
    self.init(scheme: scheme == "https" ? .https : .http, host: host, port: url.port, path: url.path)
  }
}

public final class ASCredentialDataManager {
  public init() {}
  public func save(password: ASPasswordCredential, for scope: ASAutoFillURLScope, title: String? = nil,
                   anchor: UIWindow) async throws {
    gap("AuthenticationServices: no credential providers")
    throw CocoaError(.featureUnsupported)
  }
}
