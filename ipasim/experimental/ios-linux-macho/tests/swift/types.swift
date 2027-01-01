// The types of the API to the letter: `exactly` compiles only when the declared type is that one. A symbol's name holds these types.
import AVFoundation
import CoreData
import Foundation
import UIKit

func exactly<T>(_ value: @autoclosure () throws -> T, _ type: T.Type) {}
func method<T>(_ value: T, _ type: T.Type) {}

@MainActor func optionals(view: UIView, controller: UIViewController, label: UILabel, table: UITableView, image: UIImage) {
  let _: String = label.text  // error: value of optional type 'String?' must be unwrapped
  let _: UIWindow = view.window  // error: value of optional type 'UIWindow?' must be unwrapped
  let _: UIView = view.superview  // error: value of optional type 'UIView?' must be unwrapped
  let _: UINavigationController = controller.navigationController  // error: value of optional type 'UINavigationController?' must be unwrapped
  let _: UITableViewCell = table.cellForRow(at: IndexPath(row: 0, section: 0))  // error: value of optional type 'UITableViewCell?' must be unwrapped
  let _: Data = image.pngData()  // error: value of optional type 'Data?' must be unwrapped
  let _: UIImage = UIImage(named: "a")  // error: value of optional type 'UIImage?' must be unwrapped
  let _: [UIGestureRecognizer] = view.gestureRecognizers  // error: value of optional type '[UIGestureRecognizer]?' must be unwrapped
  _ = view.subviews.first!.layer.sublayers!.count
  let _: UIFont = label.font
  let _: UIColor = label.textColor
  let _: UIColor = view.tintColor
  let _: UIView = controller.view
}

@MainActor func enumerations(view: UIView, label: UILabel, stack: UIStackView, button: UIButton) {
  exactly(view.contentMode, UIView.ContentMode.self)
  exactly(view.autoresizingMask, UIView.AutoresizingMask.self)
  exactly(label.textAlignment, NSTextAlignment.self)
  exactly(label.lineBreakMode, NSLineBreakMode.self)
  exactly(stack.axis, NSLayoutConstraint.Axis.self)
  exactly(stack.distribution, UIStackView.Distribution.self)
  exactly(stack.alignment, UIStackView.Alignment.self)
  exactly(button.state, UIControl.State.self)
  exactly(button.buttonType, UIButton.ButtonType.self)
  exactly(view.traitCollection.userInterfaceStyle, UIUserInterfaceStyle.self)
  exactly(view.traitCollection.horizontalSizeClass, UIUserInterfaceSizeClass.self)
  exactly(view.traitCollection.preferredContentSizeCategory, UIContentSizeCategory.self)
  exactly(view.accessibilityTraits, UIAccessibilityTraits.self)
  exactly(view.layer.cornerCurve, CALayerCornerCurve.self)
  exactly(view.layer.maskedCorners, CACornerMask.self)
  exactly(view.layer.contentsGravity, CALayerContentsGravity.self)
  exactly(UIApplication.shared.applicationState, UIApplication.State.self)
  exactly(UIDevice.current.userInterfaceIdiom, UIUserInterfaceIdiom.self)
  exactly(UIControl.Event.touchUpInside.rawValue, UInt.self)
  exactly(UIView.AnimationOptions.curveEaseOut, UIView.AnimationOptions.self)
  exactly(UIFont.Weight.bold, UIFont.Weight.self)
  exactly(UIFont.TextStyle.body, UIFont.TextStyle.self)
}

@MainActor func collections(view: UIView, table: UITableView, collection: UICollectionView) {
  exactly(view.subviews, [UIView].self)
  exactly(view.constraints, [NSLayoutConstraint].self)
  exactly(view.gestureRecognizers, [UIGestureRecognizer]?.self)
  exactly(table.indexPathsForSelectedRows, [IndexPath]?.self)
  exactly(collection.indexPathsForSelectedItems, [IndexPath]?.self)
  exactly(collection.indexPathsForVisibleItems, [IndexPath].self)
  exactly(UIApplication.shared.connectedScenes, Set<UIScene>.self)
  exactly(view.topAnchor, NSLayoutYAxisAnchor.self)
  exactly(view.widthAnchor, NSLayoutDimension.self)
  exactly(view.safeAreaLayoutGuide, UILayoutGuide.self)
  exactly(view.layer, CALayer.self)
}

func foundation(defaults: UserDefaults, session: URLSession, file: FileManager, text: NSAttributedString) {
  exactly(defaults.string(forKey: "a"), String?.self)
  exactly(defaults.object(forKey: "a"), Any?.self)
  exactly(defaults.integer(forKey: "a"), Int.self)
  exactly(defaults.dictionaryRepresentation(), [String: Any].self)
  exactly(file.urls(for: .documentDirectory, in: .userDomainMask), [URL].self)
  exactly(try file.contentsOfDirectory(atPath: "/"), [String].self)
  exactly(try file.attributesOfItem(atPath: "/"), [FileAttributeKey: Any].self)
  exactly(file.contents(atPath: "/"), Data?.self)
  exactly(text.attributes(at: 0, effectiveRange: nil), [NSAttributedString.Key: Any].self)
  exactly(Bundle.main.infoDictionary, [String: Any]?.self)
  exactly(Bundle.main.url(forResource: "a", withExtension: nil), URL?.self)
  exactly(session.dataTask(with: URLRequest(url: URL(fileURLWithPath: "/"))), URLSessionDataTask.self)
  exactly(session.configuration.httpAdditionalHeaders, [AnyHashable: Any]?.self)
  exactly(ProcessInfo.processInfo.environment, [String: String].self)
  exactly(ProcessInfo.processInfo.thermalState, ProcessInfo.ThermalState.self)
  exactly(Notification.Name.NSCalendarDayChanged, Notification.Name.self)
  exactly(OperationQueue.main.maxConcurrentOperationCount, Int.self)
  exactly(Thread.isMainThread, Bool.self)
  exactly(try JSONSerialization.jsonObject(with: Data(), options: []), Any.self)
  exactly(Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { _ in }, Timer.self)
}

@MainActor func handlers(controller: UIViewController, action: UIAlertAction, session: URLSession, context: NSManagedObjectContext) {
  method(
    session.dataTask(with:completionHandler:) as (URL, @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask,
    ((URL, @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask).self)
  method(controller.present(_:animated:completion:), ((UIViewController, Bool, (() -> Void)?) -> Void).self)
  method(controller.performSegue(withIdentifier:sender:), ((String, Any?) -> Void).self)
  method(NotificationCenter.default.addObserver(_:selector:name:object:), ((Any, Selector, Notification.Name?, Any?) -> Void).self)
  method(
    UIApplication.shared.open(_:options:completionHandler:),
    ((URL, [UIApplication.OpenExternalURLOptionsKey: Any], ((Bool) -> Void)?) -> Void).self)
  exactly(action.style, UIAlertAction.Style.self)
  exactly(context.concurrencyType, NSManagedObjectContextConcurrencyType.self)
  exactly(try context.fetch(NSFetchRequest<NSManagedObject>(entityName: "A")), [NSManagedObject].self)
  exactly(AVCaptureDevice.default(for: .video), AVCaptureDevice?.self)
  exactly(AVCaptureDevice.authorizationStatus(for: .video), AVAuthorizationStatus.self)
}

func graphics(context: CGContext, path: UIBezierPath, color: UIColor, image: UIImage) {
  exactly(path.cgPath, CGPath.self)
  exactly(color.cgColor, CGColor.self)
  exactly(color.cgColor.components, [CGFloat]?.self)
  exactly(image.cgImage, CGImage?.self)
  exactly(image.size.width, CGFloat.self)
  exactly(image.renderingMode, UIImage.RenderingMode.self)
  exactly(context.makeImage(), CGImage?.self)
  exactly(context.ctm, CGAffineTransform.self)
  exactly(CGColorSpace(name: CGColorSpace.sRGB), CGColorSpace?.self)
}
