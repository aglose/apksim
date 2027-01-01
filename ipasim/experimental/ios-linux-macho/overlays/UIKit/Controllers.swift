@_exported import UIKit
import Foundation

extension UIStoryboard {
  @nonobjc public func instantiateInitialViewController<Controller: UIViewController>(
    creator: ((NSCoder) -> Controller?)? = nil
  ) -> Controller? {
    __instantiateInitialViewController(creator: creator) as! Controller?
  }
  @nonobjc public func instantiateViewController<Controller: UIViewController>(
    identifier: String, creator: ((NSCoder) -> Controller?)? = nil
  ) -> Controller {
    __instantiateViewController(withIdentifier: identifier, creator: creator) as! Controller
  }
}

extension UISheetPresentationController {
  /// nil: the corners that the system gives to a sheet.
  @nonobjc public var preferredCornerRadius: CGFloat? {
    get { __preferredCornerRadius == Self.automaticDimension ? nil : __preferredCornerRadius }
    set { __preferredCornerRadius = newValue ?? Self.automaticDimension }
  }
}

extension UISheetPresentationController.Detent {
  public class func custom(
    identifier: Identifier? = nil, resolver: @escaping (_ context: UISheetPresentationControllerDetentResolutionContext) -> CGFloat?
  ) -> UISheetPresentationController.Detent {
    __customDetent(withIdentifier: identifier) { resolver($0) ?? __UISheetPresentationControllerDetentInactive }
  }
}

extension UIImage {
  public convenience init?(systemName name: String, variableValue: Double, configuration: UIImage.Configuration? = nil) {
    self.init(_apxSystemName: name, variableValue: min(max(variableValue, 0), 1), how: 0, configuration: configuration)
  }
}

extension UIViewController {
  @nonobjc public func setContentScrollView(_ scrollView: UIScrollView?) { setContentScrollView(scrollView, for: .all) }
}

extension UIApplicationDelegate {
  /// What `@main` on an app's delegate starts.
  @MainActor @preconcurrency public static func main() {
    _ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(self as! AnyClass))
  }
}

extension UIViewController.Transition {
  @nonobjc public static var coverVertical: Self { __coverVertical() }
  @nonobjc public static var flipHorizontal: Self { __flipHorizontal() }
  @nonobjc public static var crossDissolve: Self { __crossDissolve() }
  @nonobjc public static var partialCurl: Self { __partialCurl() }
  // The options have a default value, which an Objective-C method cannot say.
  @nonobjc public static func zoom(sourceViewProvider: @escaping (ZoomSourceViewProviderContext) -> UIView?) -> Self { zoom(options: nil, sourceViewProvider: sourceViewProvider) }
  @nonobjc public static func zoom(sourceBarButtonItemProvider: @escaping (ZoomSourceViewProviderContext) -> UIBarButtonItem?) -> Self { zoom(options: nil, sourceBarButtonItemProvider: sourceBarButtonItemProvider) }
}
extension UIViewController.Transition.ZoomOptions {
  @nonobjc public var alignmentRectProvider: ((AlignmentRectContext) -> CGRect?)? {
    get { __alignmentRectProvider.map { f in { let r = f($0); return r.isNull ? nil : r } } }
    set { __alignmentRectProvider = newValue.map { f in { f($0) ?? .null } } }
  }
}
