@_exported import WebKit
import Foundation

// The Objective-C methods give `nil` for `undefined`. The forms with a Result have no optional value: UNDOCUMENTED what they give then, here
// that `nil`, as a value of type Any?.
private func result(_ value: Any?, _ error: Error?) -> Result<Any, Error> {
  if let error { return .failure(error) }
  return .success(value ?? (Optional<Any>.none as Any))
}

extension WKWebView {
  @MainActor @preconcurrency
  public func evaluateJavaScript(_ javaScript: String, in frame: WKFrameInfo? = nil, in contentWorld: WKContentWorld,
                                 completionHandler: (@MainActor @Sendable (Result<Any, any Error>) -> Void)? = nil) {
    __evaluateJavaScript(javaScript, inFrame: frame, in: contentWorld, completionHandler: completionHandler.map { done in { value, error in done(result(value, error)) } })
  }

  @MainActor @preconcurrency
  public func evaluateJavaScript(_ javaScript: String, in frame: WKFrameInfo? = nil, contentWorld: WKContentWorld) async throws -> Any? {
    try await __evaluateJavaScript(javaScript, inFrame: frame, in: contentWorld)
  }

  @MainActor @preconcurrency
  public func callAsyncJavaScript(_ functionBody: String, arguments: [String: Any] = [:], in frame: WKFrameInfo? = nil, in contentWorld: WKContentWorld,
                                  completionHandler: (@MainActor @Sendable (Result<Any, any Error>) -> Void)? = nil) {
    __callAsyncJavaScript(functionBody, arguments: arguments, inFrame: frame, in: contentWorld, completionHandler: completionHandler.map { done in { value, error in done(result(value, error)) } })
  }

  @MainActor @preconcurrency
  public func callAsyncJavaScript(_ functionBody: String, arguments: [String: Any] = [:], in frame: WKFrameInfo? = nil,
                                  contentWorld: WKContentWorld) async throws -> Any? {
    try await __callAsyncJavaScript(functionBody, arguments: arguments, inFrame: frame, in: contentWorld)
  }

  @MainActor @preconcurrency
  public func createPDF(configuration: WKPDFConfiguration = .init(), completionHandler: @escaping @MainActor @Sendable (Result<Data, any Error>) -> Void) {
    __createPDF(with: configuration) { data, error in completionHandler(data.map { .success($0) } ?? .failure(error ?? WKError(.unknown))) }
  }

  @MainActor @preconcurrency
  public func pdf(configuration: WKPDFConfiguration = .init()) async throws -> Data {
    try await withCheckedThrowingContinuation { done in createPDF(configuration: configuration) { done.resume(with: $0) } }
  }
}

extension WKPDFConfiguration {
  /// nil, as the null rectangle: all that the view shows.
  @MainActor @preconcurrency
  public var rect: CGRect? {
    get { __rect.isNull ? nil : __rect }
    set { __rect = newValue ?? .null }
  }
}
