@_exported import UIKit
import Foundation

public struct UIListSeparatorConfiguration: Hashable {
  var storage: SharedObject<__UIListSeparatorConfiguration>
  init(copying object: __UIListSeparatorConfiguration) { storage = SharedObject(copying: object) }

  public enum Visibility: InOrder, Hashable, Sendable {
    case automatic, visible, hidden
    static var inOrder: [Self] { [.automatic, .visible, .hidden] }
  }
  public static var automaticInsets: NSDirectionalEdgeInsets { __UIListSeparatorAutomaticInsets }

  public init(listAppearance: UICollectionLayoutListConfiguration.Appearance) {
    storage = SharedObject(__UIListSeparatorConfiguration(listAppearance: listAppearance.object))
  }
  public var topSeparatorVisibility: Visibility {
    get { Visibility(rawValue: storage.object.topSeparatorVisibility.rawValue)! }
    set { storage.own().topSeparatorVisibility = __UIListSeparatorVisibility(rawValue: newValue.rawValue)! }
  }
  public var bottomSeparatorVisibility: Visibility {
    get { Visibility(rawValue: storage.object.bottomSeparatorVisibility.rawValue)! }
    set { storage.own().bottomSeparatorVisibility = __UIListSeparatorVisibility(rawValue: newValue.rawValue)! }
  }
  public var topSeparatorInsets: NSDirectionalEdgeInsets {
    get { storage.object.topSeparatorInsets }
    set { storage.own().topSeparatorInsets = newValue }
  }
  public var bottomSeparatorInsets: NSDirectionalEdgeInsets {
    get { storage.object.bottomSeparatorInsets }
    set { storage.own().bottomSeparatorInsets = newValue }
  }
  public var color: UIColor {
    get { storage.object.color }
    set { storage.own().color = newValue }
  }
  public var multipleSelectionColor: UIColor {
    get { storage.object.multipleSelectionColor }
    set { storage.own().multipleSelectionColor = newValue }
  }
  public var visualEffect: UIVisualEffect? {
    get { storage.object.visualEffect }
    set { storage.own().visualEffect = newValue }
  }
}

public struct UICollectionLayoutListConfiguration {
  public typealias SwipeActionsConfigurationProvider = (_ indexPath: IndexPath) -> UISwipeActionsConfiguration?
  public typealias ItemSeparatorHandler =
    (_ indexPath: IndexPath, _ sectionSeparatorConfiguration: UIListSeparatorConfiguration) -> UIListSeparatorConfiguration
  public enum Appearance: InOrder, Hashable, Sendable {
    case plain, grouped, insetGrouped, sidebar, sidebarPlain
    static var inOrder: [Self] { [.plain, .grouped, .insetGrouped, .sidebar, .sidebarPlain] }
    var object: __UICollectionLayoutListAppearance { __UICollectionLayoutListAppearance(rawValue: rawValue)! }
  }
  public enum HeaderMode: InOrder, Hashable, Sendable {
    case none, supplementary, firstItemInSection
    static var inOrder: [Self] { [.none, .supplementary, .firstItemInSection] }
  }
  public enum FooterMode: InOrder, Hashable, Sendable {
    case none, supplementary
    static var inOrder: [Self] { [.none, .supplementary] }
  }

  private var storage: SharedObject<__UICollectionLayoutListConfiguration>
  var object: __UICollectionLayoutListConfiguration { storage.object }

  public init(appearance: Appearance) {
    self.appearance = appearance
    storage = SharedObject(__UICollectionLayoutListConfiguration(appearance: appearance.object))
  }
  public let appearance: Appearance
  public var showsSeparators: Bool {
    get { storage.object.showsSeparators }
    set { storage.own().showsSeparators = newValue }
  }
  public var separatorConfiguration: UIListSeparatorConfiguration {
    get { UIListSeparatorConfiguration(copying: storage.object.separatorConfiguration) }
    set { storage.own().separatorConfiguration = newValue.storage.object }
  }
  public var itemSeparatorHandler: ItemSeparatorHandler? {
    get {
      storage.object.itemSeparatorHandler.map { handler in
        { UIListSeparatorConfiguration(copying: handler($0, $1.storage.object)) }
      }
    }
    set {
      storage.own().itemSeparatorHandler = newValue.map { handler in
        { handler($0, UIListSeparatorConfiguration(copying: $1)).storage.object }
      }
    }
  }
  public var backgroundColor: UIColor? {
    get { storage.object.backgroundColor }
    set { storage.own().backgroundColor = newValue }
  }
  public var headerMode: HeaderMode {
    get { HeaderMode(rawValue: storage.object.headerMode.rawValue)! }
    set { storage.own().headerMode = __UICollectionLayoutListHeaderMode(rawValue: newValue.rawValue)! }
  }
  public var footerMode: FooterMode {
    get { FooterMode(rawValue: storage.object.footerMode.rawValue)! }
    set { storage.own().footerMode = __UICollectionLayoutListFooterMode(rawValue: newValue.rawValue)! }
  }
  /// nil: the space that the list gives itself.
  public var headerTopPadding: CGFloat? {
    get { storage.object.headerTopPadding == UITableView.automaticDimension ? nil : storage.object.headerTopPadding }
    set { storage.own().headerTopPadding = newValue ?? UITableView.automaticDimension }
  }
  public var leadingSwipeActionsConfigurationProvider: SwipeActionsConfigurationProvider? {
    get { storage.object.leadingSwipeActionsConfigurationProvider }
    set { storage.own().leadingSwipeActionsConfigurationProvider = newValue }
  }
  public var trailingSwipeActionsConfigurationProvider: SwipeActionsConfigurationProvider? {
    get { storage.object.trailingSwipeActionsConfigurationProvider }
    set { storage.own().trailingSwipeActionsConfigurationProvider = newValue }
  }
}

extension NSCollectionLayoutSection {
  @nonobjc public static func list(
    using configuration: UICollectionLayoutListConfiguration, layoutEnvironment: NSCollectionLayoutEnvironment
  ) -> NSCollectionLayoutSection {
    NSCollectionLayoutSection(__listConfiguration: configuration.object, layoutEnvironment: layoutEnvironment)
  }
}

extension UICollectionViewCompositionalLayout {
  @nonobjc public static func list(using configuration: UICollectionLayoutListConfiguration) -> UICollectionViewCompositionalLayout {
    UICollectionViewCompositionalLayout(__listConfiguration: configuration.object)
  }
}
