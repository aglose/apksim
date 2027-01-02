// The action behind `openURL` and Link.
#if canImport(UIKit)
import Foundation
import UIKit

public struct OpenURLAction {                                                    // LAYOUT: apps ask the library for it
  public struct Result {
    enum Kind { case handled, discarded, system(URL?) }
    let kind: Kind
    public static let handled = Result(kind: .handled), discarded = Result(kind: .discarded), systemAction = Result(kind: .system(nil))
    public static func systemAction(_ url: URL) -> Result { Result(kind: .system(url)) }
  }
  let open: (URL) -> Result
  public init(handler: @escaping (URL) -> Result) { open = handler }
  public func callAsFunction(_ url: URL) { callAsFunction(url) { _ in } }
  /// `accepted` is whether anything took the URL. A discarded one counts as taken: the app has decided about it.
  public func callAsFunction(_ url: URL, completion: @escaping (_ accepted: Bool) -> Void) {
    switch open(url).kind {
    case .handled, .discarded: completion(true)
    case .system(let u): UIApplication.shared.open(u ?? url, options: [:], completionHandler: completion)
    }
  }
}
extension EnvironmentValues {
  private enum Open {}
  public var openURL: OpenURLAction {
    get { self[_ApxKey(Open.self, OpenURLAction { _ in .systemAction })] }
    set { self[_ApxKey(Open.self, OpenURLAction { _ in .systemAction })] = newValue }
  }
}
#endif
