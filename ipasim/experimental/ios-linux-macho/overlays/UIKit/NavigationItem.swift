// The title that the user can change, and groups of items: what Swift says in another way than Objective-C.
@_exported import UIKit
import Foundation
import ObjectiveC

@MainActor @preconcurrency public protocol UINavigationItemRenameDelegate: AnyObject {
  func navigationItem(_: UINavigationItem, didEndRenamingWith title: String)
  func navigationItemShouldBeginRenaming(_: UINavigationItem) -> Bool
  func navigationItem(_: UINavigationItem, willBeginRenamingWith suggestedTitle: String, selectedRange: Range<String.Index>) -> (String, Range<String.Index>)
  func navigationItem(_: UINavigationItem, shouldEndRenamingWith title: String) -> Bool
}
extension UINavigationItemRenameDelegate {
  public func navigationItemShouldBeginRenaming(_: UINavigationItem) -> Bool { true }
  public func navigationItem(_: UINavigationItem, willBeginRenamingWith suggestedTitle: String, selectedRange: Range<String.Index>) -> (String, Range<String.Index>) { (suggestedTitle, selectedRange) }
  public func navigationItem(_: UINavigationItem, shouldEndRenamingWith title: String) -> Bool { true }
}
/// Stands for a delegate of Swift's kind. The item keeps it; it does not keep the delegate.
private final class RenameDelegate: NSObject, __UINavigationItemRenameDelegate {
  nonisolated(unsafe) static var key: UInt8 = 0
  weak var to: (any UINavigationItemRenameDelegate)?
  init(_ to: any UINavigationItemRenameDelegate) { self.to = to }
  func navigationItem(_ item: UINavigationItem, didEndRenamingWithTitle title: String) { to?.navigationItem(item, didEndRenamingWith: title) }
  func navigationItemShouldBeginRenaming(_ item: UINavigationItem) -> Bool { to?.navigationItemShouldBeginRenaming(item) ?? false }
  func navigationItem(_ item: UINavigationItem, willBeginRenamingWithSuggestedTitle title: String, selectedRange: UnsafeMutablePointer<NSRange>) -> String {
    guard let to else { return title }
    let (text, range) = to.navigationItem(item, willBeginRenamingWith: title, selectedRange: Range(selectedRange.pointee, in: title) ?? title.startIndex..<title.endIndex)
    selectedRange.pointee = NSRange(range, in: text)
    return text
  }
  func navigationItem(_ item: UINavigationItem, shouldEndRenamingWithTitle title: String) -> Bool { to?.navigationItem(item, shouldEndRenamingWith: title) ?? true }
}
extension UINavigationItem {
  @MainActor @preconcurrency public weak var renameDelegate: (any UINavigationItemRenameDelegate)? {
    get { (__renameDelegate as? RenameDelegate)?.to }
    set {
      let d = newValue.map(RenameDelegate.init)
      objc_setAssociatedObject(self, &RenameDelegate.key, d, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      __renameDelegate = d
    }
  }
}
extension UIBarButtonItemGroup {
  @MainActor @preconcurrency public class func fixedGroup(representativeItem: UIBarButtonItem? = nil, items: [UIBarButtonItem]) -> UIBarButtonItemGroup {
    __fixedGroup(withRepresentativeItem: representativeItem, items: items)
  }
  @MainActor @preconcurrency public class func movableGroup(customizationIdentifier: String, representativeItem: UIBarButtonItem? = nil, items: [UIBarButtonItem]) -> UIBarButtonItemGroup {
    __movableGroup(withCustomizationIdentifier: customizationIdentifier, representativeItem: representativeItem, items: items)
  }
  @MainActor @preconcurrency public class func optionalGroup(customizationIdentifier: String, isInDefaultCustomization: Bool = true, representativeItem: UIBarButtonItem? = nil, items: [UIBarButtonItem]) -> UIBarButtonItemGroup {
    __optionalGroup(withCustomizationIdentifier: customizationIdentifier, inDefaultCustomization: isInDefaultCustomization, representativeItem: representativeItem, items: items)
  }
}

/// How a bar gets out of the way while its content scrolls.
public struct UIBarMinimization: Hashable, Sendable {
  public var minimizationBehavior = UIBarMinimizationBehavior.automatic
  public var restorationBehavior = UIBarMinimizationRestorationBehavior.automatic
  public var safeAreaAdjustment = UIBarMinimizationSafeAreaAdjustment.automatic
  public init() {}
}
extension UINavigationItem {
  @MainActor @preconcurrency public var navigationBarMinimization: UIBarMinimization {
    get {
      let from = __navigationBarMinimization
      var m = UIBarMinimization()
      (m.minimizationBehavior, m.restorationBehavior, m.safeAreaAdjustment) = (from.minimizationBehavior, from.restorationBehavior, from.safeAreaAdjustment)
      return m
    }
    set {
      let to = __UIBarMinimization()
      (to.minimizationBehavior, to.restorationBehavior, to.safeAreaAdjustment) = (newValue.minimizationBehavior, newValue.restorationBehavior, newValue.safeAreaAdjustment)
      __navigationBarMinimization = to
    }
  }
}
