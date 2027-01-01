// The sidebar of a UITabBarController, whose configurations are values in Swift.
import Foundation
@_exported import UIKit

@available(iOS 18.0, *)
@MainActor
extension UITabSidebarItem {
  /// What the sidebar shows there: a tab, or an action of a group.
  public enum Content {
    case tab(UITab)
    case action(UIAction)
    init(_ tab: UITab?, _ action: UIAction?) { self = tab.map { .tab($0) } ?? .action(action!) }
  }
  @nonobjc public var content: Content { Content(__tab, __action) }
  @nonobjc public var configurationState: UICellConfigurationState { __configurationState as UICellConfigurationState }
  @nonobjc public func defaultContentConfiguration() -> UIListContentConfiguration { UIListContentConfiguration(copying: __defaultContentConfiguration()) }
  @nonobjc public func defaultBackgroundConfiguration() -> UIBackgroundConfiguration { UIBackgroundConfiguration(copying: __defaultBackgroundConfiguration()) }
  @nonobjc public var contentConfiguration: any UIContentConfiguration {
    get { swiftValue(of: __contentConfiguration)! }
    set { __contentConfiguration = object(of: newValue)! }
  }
  @nonobjc public var backgroundConfiguration: UIBackgroundConfiguration {
    get { UIBackgroundConfiguration(copying: __backgroundConfiguration) }
    set { __backgroundConfiguration = newValue.storage.object }
  }
  @nonobjc public var accessories: [UICellAccessory] {
    get { __accessories.map { UICellAccessory(object: $0) } }
    set { __accessories = newValue.map { $0.object } }
  }
}
@available(iOS 18.0, *)
@MainActor
extension UITabSidebarItem.Request {
  @nonobjc public var content: UITabSidebarItem.Content { UITabSidebarItem.Content(__tab, __action) }
}
@available(iOS 18.0, *)
@MainActor
extension UITabBarController.Sidebar {
  public enum ScrollTarget {
    case header, footer
    case tab(UITab)
  }
  @nonobjc public func scroll(to target: ScrollTarget, animated: Bool) {
    switch target {
    case .header: __scroll(to: .header, tab: nil, animated: animated)
    case .footer: __scroll(to: .footer, tab: nil, animated: animated)
    case .tab(let t): __scroll(to: .tab, tab: t, animated: animated)
    }
  }
  @nonobjc public var headerContentConfiguration: (any UIContentConfiguration)? {
    get { swiftValue(of: __headerContentConfiguration) }
    set { __headerContentConfiguration = object(of: newValue) }
  }
  @nonobjc public var footerContentConfiguration: (any UIContentConfiguration)? {
    get { swiftValue(of: __footerContentConfiguration) }
    set { __footerContentConfiguration = object(of: newValue) }
  }
}
