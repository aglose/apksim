@_exported import UIKit
import Foundation

/// The content of a cell, header or footer as a value: it makes the view that shows it.
public protocol UIContentConfiguration {
  @MainActor @preconcurrency func makeContentView() -> UIView & UIContentView
  @MainActor @preconcurrency func updated(for state: UIConfigurationState) -> Self
}

@MainActor @preconcurrency public protocol UIContentView: NSObjectProtocol {
  var configuration: UIContentConfiguration { get set }
  func supports(_ configuration: UIContentConfiguration) -> Bool
}

extension UIContentView {
  public func supports(_ configuration: UIContentConfiguration) -> Bool { type(of: configuration) == type(of: self.configuration) }
}

/// A configuration of Swift for the cells, which are Objective-C and take an object.
final class ConfigurationObject: NSObject, __UIContentConfiguration {
  let value: UIContentConfiguration
  init(_ value: UIContentConfiguration) { self.value = value }

  func copy(with zone: NSZone? = nil) -> Any { self }
  @MainActor func makeContentView() -> UIView & __UIContentView {
    // It is not of that protocol; the cells use it as a UIView, and give it its configuration with _apxPutInto:.
    let view: UIView = value.makeContentView()
    return unsafeBitCast(view, to: (UIView & __UIContentView).self)
  }
  @MainActor func updatedConfiguration(for state: __UIConfigurationState) -> Self {
    unsafeDowncast(ConfigurationObject(value.updated(for: swiftValue(of: state))), to: Self.self)
  }
  @objc func _apxIsLike(_ other: AnyObject) -> Bool {
    guard let other = other as? ConfigurationObject else { return false }
    return type(of: value) == type(of: other.value)
  }
  @MainActor @objc func _apxPutInto(_ view: UIView) {
    guard let view = view as? UIView & UIContentView else { return }
    view.configuration = value
  }
}

func object(of configuration: UIContentConfiguration?) -> __UIContentConfiguration? {
  switch configuration {
  case nil: return nil
  case let list as UIListContentConfiguration: return list.storage.object
  case let none as UIContentUnavailableConfiguration: return none.storage.object
  case let other?: return ConfigurationObject(other)
  }
}
func swiftValue(of configuration: __UIContentConfiguration?) -> UIContentConfiguration? {
  switch configuration {
  case let list as __UIListContentConfiguration: return UIListContentConfiguration(copying: list)
  case let none as __UIContentUnavailableConfiguration: return UIContentUnavailableConfiguration(copying: none)
  case let other as ConfigurationObject: return other.value
  default: return nil
  }
}

/// A change of a color for a state, that configurations keep.
public struct UIConfigurationColorTransformer {
  public let transform: (UIColor) -> UIColor
  public init(_ transform: @escaping (UIColor) -> UIColor) { self.transform = transform }
  public func callAsFunction(_ input: UIColor) -> UIColor { transform(input) }

  public static let grayscale = UIConfigurationColorTransformer { color in
    var white: CGFloat = 0, alpha: CGFloat = 0
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
    if color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
      white = 0.299 * red + 0.587 * green + 0.114 * blue
    } else if !color.getWhite(&white, alpha: &alpha) {
      return color
    }
    return UIColor(white: white, alpha: alpha)
  }
  public static let preferredTint = UIConfigurationColorTransformer { _ in .tintColor }
  public static let monochromeTint = UIConfigurationColorTransformer { _ in .label }
}

public struct UIBackgroundConfiguration: Hashable {
  var storage: SharedObject<__UIBackgroundConfiguration>
  init(copying object: __UIBackgroundConfiguration) { storage = SharedObject(copying: object) }
  private init(_ object: __UIBackgroundConfiguration) { storage = SharedObject(object) }

  public static func clear() -> UIBackgroundConfiguration { UIBackgroundConfiguration(.clear()) }
  public static func listPlainCell() -> UIBackgroundConfiguration { UIBackgroundConfiguration(.listPlainCell()) }
  public static func listPlainHeaderFooter() -> UIBackgroundConfiguration { UIBackgroundConfiguration(.listPlainHeaderFooter()) }
  public static func listGroupedCell() -> UIBackgroundConfiguration { UIBackgroundConfiguration(.listGroupedCell()) }
  public static func listGroupedHeaderFooter() -> UIBackgroundConfiguration { UIBackgroundConfiguration(.listGroupedHeaderFooter()) }
  public static func listCell() -> UIBackgroundConfiguration { UIBackgroundConfiguration(.listGroupedCell()) }
  public static func listHeader() -> UIBackgroundConfiguration { UIBackgroundConfiguration(.listPlainHeaderFooter()) }
  public static func listFooter() -> UIBackgroundConfiguration { UIBackgroundConfiguration(.listPlainHeaderFooter()) }

  @MainActor @preconcurrency public func updated(for state: UIConfigurationState) -> UIBackgroundConfiguration {
    UIBackgroundConfiguration(storage.object.updatedConfiguration(for: object(of: state)))
  }

  public var customView: UIView? {
    get { storage.object.customView }
    set { storage.own().customView = newValue }
  }
  public var cornerRadius: CGFloat {
    get { storage.object.cornerRadius }
    set { storage.own().cornerRadius = newValue }
  }
  public var backgroundInsets: NSDirectionalEdgeInsets {
    get { storage.object.backgroundInsets }
    set { storage.own().backgroundInsets = newValue }
  }
  public var backgroundColor: UIColor? {
    get { storage.object.backgroundColor }
    set { storage.own().backgroundColor = newValue }
  }
  public var backgroundColorTransformer: UIConfigurationColorTransformer? {
    get { storage.object.backgroundColorTransformer.map { UIConfigurationColorTransformer($0) } }
    set { storage.own().backgroundColorTransformer = newValue?.transform }
  }
  public func resolvedBackgroundColor(for tintColor: UIColor) -> UIColor {
    let color = backgroundColor ?? tintColor
    return backgroundColorTransformer?(color) ?? color
  }
  public var visualEffect: UIVisualEffect? {
    get { storage.object.visualEffect }
    set { storage.own().visualEffect = newValue }
  }
  public var image: UIImage? {
    get { storage.object.image }
    set { storage.own().image = newValue }
  }
  public var imageContentMode: UIView.ContentMode {
    get { storage.object.imageContentMode }
    set { storage.own().imageContentMode = newValue }
  }
  public var strokeColor: UIColor? {
    get { storage.object.strokeColor }
    set { storage.own().strokeColor = newValue }
  }
  public var strokeWidth: CGFloat {
    get { storage.object.strokeWidth }
    set { storage.own().strokeWidth = newValue }
  }
  public var strokeOutset: CGFloat {
    get { storage.object.strokeOutset }
    set { storage.own().strokeOutset = newValue }
  }
  public var shadowProperties: UIShadowProperties {
    get { UIShadowProperties(copying: storage.object.__shadowProperties) }
    set {
      let to = storage.own().__shadowProperties, from = newValue.storage.object
      (to.color, to.opacity, to.radius, to.offset, to.path) = (from.color, from.opacity, from.radius, from.offset, from.path)
    }
  }
}

/// The shadow around a background.
public struct UIShadowProperties: Hashable {
  var storage: SharedObject<__UIShadowProperties>
  init(copying object: __UIShadowProperties) { storage = SharedObject(copying: object) }

  public var color: UIColor {
    get { storage.object.color }
    set { storage.own().color = newValue }
  }
  public var opacity: CGFloat {
    get { storage.object.opacity }
    set { storage.own().opacity = newValue }
  }
  public var radius: CGFloat {
    get { storage.object.radius }
    set { storage.own().radius = newValue }
  }
  public var offset: CGSize {
    get { storage.object.offset }
    set { storage.own().offset = newValue }
  }
  public var path: UIBezierPath? {
    get { storage.object.path }
    set { storage.own().path = newValue }
  }
}

public struct UIListContentConfiguration: UIContentConfiguration, Hashable {
  var storage: SharedObject<__UIListContentConfiguration>
  init(copying object: __UIListContentConfiguration) { storage = SharedObject(copying: object) }
  private init(_ object: __UIListContentConfiguration) { storage = SharedObject(object) }

  public static func cell() -> UIListContentConfiguration { UIListContentConfiguration(.cell()) }
  public static func subtitleCell() -> UIListContentConfiguration { UIListContentConfiguration(.subtitleCell()) }
  public static func valueCell() -> UIListContentConfiguration { UIListContentConfiguration(.valueCell()) }
  public static func plainHeader() -> UIListContentConfiguration { UIListContentConfiguration(.plainHeader()) }
  public static func plainFooter() -> UIListContentConfiguration { UIListContentConfiguration(.plainFooter()) }
  public static func groupedHeader() -> UIListContentConfiguration { UIListContentConfiguration(.groupedHeader()) }
  public static func groupedFooter() -> UIListContentConfiguration { UIListContentConfiguration(.groupedFooter()) }
  public static func sidebarCell() -> UIListContentConfiguration { UIListContentConfiguration(.sidebarCell()) }
  public static func sidebarSubtitleCell() -> UIListContentConfiguration { UIListContentConfiguration(.subtitleCell()) }
  public static func accompaniedSidebarCell() -> UIListContentConfiguration { UIListContentConfiguration(.sidebarCell()) }
  public static func accompaniedSidebarSubtitleCell() -> UIListContentConfiguration { UIListContentConfiguration(.subtitleCell()) }
  public static func sidebarHeader() -> UIListContentConfiguration { UIListContentConfiguration(.sidebarHeader()) }
  public static func header() -> UIListContentConfiguration { UIListContentConfiguration(.plainHeader()) }
  public static func footer() -> UIListContentConfiguration { UIListContentConfiguration(.plainFooter()) }
  public static func prominentInsetGroupedHeader() -> UIListContentConfiguration {
    var header = plainHeader()
    header.textProperties.font = .systemFont(ofSize: 20, weight: .bold)
    return header
  }
  public static func extraProminentInsetGroupedHeader() -> UIListContentConfiguration {
    var header = plainHeader()
    header.textProperties.font = .systemFont(ofSize: 22, weight: .bold)
    return header
  }

  public func makeContentView() -> UIView & UIContentView { UIListContentView(configuration: self) }
  public func updated(for state: UIConfigurationState) -> UIListContentConfiguration {
    UIListContentConfiguration(storage.object.updatedConfiguration(for: object(of: state)))
  }

  public var image: UIImage? {
    get { storage.object.image }
    set { storage.own().image = newValue }
  }
  public var imageProperties: ImageProperties {
    get { ImageProperties(copying: storage.object.imageProperties) }
    set { newValue.write(to: storage.own().imageProperties) }
  }
  public var text: String? {
    get { storage.object.text }
    set { storage.own().text = newValue }
  }
  public var attributedText: NSAttributedString? {
    get { storage.object.attributedText }
    set { storage.own().attributedText = newValue }
  }
  public var textProperties: TextProperties {
    get { TextProperties(copying: storage.object.textProperties) }
    set { newValue.write(to: storage.own().textProperties) }
  }
  public var secondaryText: String? {
    get { storage.object.secondaryText }
    set { storage.own().secondaryText = newValue }
  }
  public var secondaryAttributedText: NSAttributedString? {
    get { storage.object.secondaryAttributedText }
    set { storage.own().secondaryAttributedText = newValue }
  }
  public var secondaryTextProperties: TextProperties {
    get { TextProperties(copying: storage.object.secondaryTextProperties) }
    set { newValue.write(to: storage.own().secondaryTextProperties) }
  }
  public var axesPreservingSuperviewLayoutMargins: UIAxis {
    get { storage.object.axesPreservingSuperviewLayoutMargins }
    set { storage.own().axesPreservingSuperviewLayoutMargins = newValue }
  }
  public var directionalLayoutMargins: NSDirectionalEdgeInsets {
    get { storage.object.directionalLayoutMargins }
    set { storage.own().directionalLayoutMargins = newValue }
  }
  public var prefersSideBySideTextAndSecondaryText: Bool {
    get { storage.object.prefersSideBySideTextAndSecondaryText }
    set { storage.own().prefersSideBySideTextAndSecondaryText = newValue }
  }
  public var imageToTextPadding: CGFloat {
    get { storage.object.imageToTextPadding }
    set { storage.own().imageToTextPadding = newValue }
  }
  public var textToSecondaryTextHorizontalPadding: CGFloat {
    get { storage.object.textToSecondaryTextHorizontalPadding }
    set { storage.own().textToSecondaryTextHorizontalPadding = newValue }
  }
  public var textToSecondaryTextVerticalPadding: CGFloat {
    get { storage.object.textToSecondaryTextVerticalPadding }
    set { storage.own().textToSecondaryTextVerticalPadding = newValue }
  }

  public struct TextProperties: Hashable {
    private var storage: SharedObject<__UIListContentTextProperties>
    init(copying object: __UIListContentTextProperties) { storage = SharedObject(copying: object) }
    func write(to other: __UIListContentTextProperties) {
      let from = storage.object
      other.font = from.font
      other.color = from.color
      other.colorTransformer = from.colorTransformer
      other.allowsDefaultTighteningForTruncation = from.allowsDefaultTighteningForTruncation
      other.alignment = from.alignment
      other.lineBreakMode = from.lineBreakMode
      other.numberOfLines = from.numberOfLines
      other.adjustsFontSizeToFitWidth = from.adjustsFontSizeToFitWidth
      other.minimumScaleFactor = from.minimumScaleFactor
      other.adjustsFontForContentSizeCategory = from.adjustsFontForContentSizeCategory
      other.showsExpansionTextWhenTruncated = from.showsExpansionTextWhenTruncated
      other.transform = from.transform
    }

    public enum TextAlignment: InOrder, Hashable, Sendable {
      case natural, center, justified
      static var inOrder: [Self] { [.natural, .center, .justified] }
    }
    public enum TextTransform: InOrder, Hashable, Sendable {
      case none, uppercase, lowercase, capitalized
      static var inOrder: [Self] { [.none, .uppercase, .lowercase, .capitalized] }
    }

    public var font: UIFont {
      get { storage.object.font }
      set { storage.own().font = newValue }
    }
    public var color: UIColor {
      get { storage.object.color }
      set { storage.own().color = newValue }
    }
    public var colorTransformer: UIConfigurationColorTransformer? {
      get { storage.object.colorTransformer.map { UIConfigurationColorTransformer($0) } }
      set { storage.own().colorTransformer = newValue?.transform }
    }
    public func resolvedColor() -> UIColor { storage.object.resolvedColor() }
    public var alignment: TextAlignment {
      get { TextAlignment(rawValue: storage.object.alignment.rawValue)! }
      set { storage.own().alignment = __UIListContentTextAlignment(rawValue: newValue.rawValue)! }
    }
    public var lineBreakMode: NSLineBreakMode {
      get { storage.object.lineBreakMode }
      set { storage.own().lineBreakMode = newValue }
    }
    public var numberOfLines: Int {
      get { storage.object.numberOfLines }
      set { storage.own().numberOfLines = newValue }
    }
    public var adjustsFontSizeToFitWidth: Bool {
      get { storage.object.adjustsFontSizeToFitWidth }
      set { storage.own().adjustsFontSizeToFitWidth = newValue }
    }
    public var minimumScaleFactor: CGFloat {
      get { storage.object.minimumScaleFactor }
      set { storage.own().minimumScaleFactor = newValue }
    }
    public var allowsDefaultTighteningForTruncation: Bool {
      get { storage.object.allowsDefaultTighteningForTruncation }
      set { storage.own().allowsDefaultTighteningForTruncation = newValue }
    }
    public var adjustsFontForContentSizeCategory: Bool {
      get { storage.object.adjustsFontForContentSizeCategory }
      set { storage.own().adjustsFontForContentSizeCategory = newValue }
    }
    public var showsExpansionTextWhenTruncated: Bool {
      get { storage.object.showsExpansionTextWhenTruncated }
      set { storage.own().showsExpansionTextWhenTruncated = newValue }
    }
    public var transform: TextTransform {
      get { TextTransform(rawValue: storage.object.transform.rawValue)! }
      set { storage.own().transform = __UIListContentTextTransform(rawValue: newValue.rawValue)! }
    }
  }

  public struct ImageProperties: Hashable {
    private var storage: SharedObject<__UIListContentImageProperties>
    init(copying object: __UIListContentImageProperties) { storage = SharedObject(copying: object) }
    func write(to other: __UIListContentImageProperties) {
      let from = storage.object
      other.preferredSymbolConfiguration = from.preferredSymbolConfiguration
      other.tintColor = from.tintColor
      other.tintColorTransformer = from.tintColorTransformer
      other.cornerRadius = from.cornerRadius
      other.maximumSize = from.maximumSize
      other.reservedLayoutSize = from.reservedLayoutSize
    }

    public static let standardDimension: CGFloat = -.greatestFiniteMagnitude

    public var preferredSymbolConfiguration: UIImage.SymbolConfiguration? {
      get { storage.object.preferredSymbolConfiguration }
      set { storage.own().preferredSymbolConfiguration = newValue }
    }
    public var tintColor: UIColor? {
      get { storage.object.tintColor }
      set { storage.own().tintColor = newValue }
    }
    public var tintColorTransformer: UIConfigurationColorTransformer? {
      get { storage.object.tintColorTransformer.map { UIConfigurationColorTransformer($0) } }
      set { storage.own().tintColorTransformer = newValue?.transform }
    }
    public func resolvedTintColor(for tintColor: UIColor) -> UIColor { storage.object.resolvedTintColor(forTintColor: tintColor) }
    public var cornerRadius: CGFloat {
      get { storage.object.cornerRadius }
      set { storage.own().cornerRadius = newValue }
    }
    public var maximumSize: CGSize {
      get { storage.object.maximumSize }
      set { storage.own().maximumSize = newValue }
    }
    public var reservedLayoutSize: CGSize {
      get { storage.object.reservedLayoutSize }
      set { storage.own().reservedLayoutSize = newValue }
    }
  }
}

extension UIListContentView: UIContentView {
  public convenience init(configuration: UIListContentConfiguration) { self.init(__configuration: configuration.storage.object) }
  public var configuration: UIContentConfiguration {
    get { UIListContentConfiguration(copying: __configuration) }
    set {
      guard let list = newValue as? UIListContentConfiguration else {
        fatalError("Unsupported configuration for UIListContentView: \(newValue)")
      }
      __configuration = list.storage.object
    }
  }
  public func supports(_ configuration: UIContentConfiguration) -> Bool { configuration is UIListContentConfiguration }
}

extension UITableViewCell {
  public typealias ConfigurationUpdateHandler = (_ cell: UITableViewCell, _ state: UICellConfigurationState) -> Void

  @nonobjc public var configurationUpdateHandler: ConfigurationUpdateHandler? {
    get { __configurationUpdateHandler }
    set { __configurationUpdateHandler = newValue }
  }
  @nonobjc public func defaultContentConfiguration() -> UIListContentConfiguration {
    UIListContentConfiguration(copying: __defaultContentConfiguration())
  }
  @nonobjc public var contentConfiguration: UIContentConfiguration? {
    get { swiftValue(of: __contentConfiguration) }
    set { __contentConfiguration = object(of: newValue) }
  }
  @nonobjc public var backgroundConfiguration: UIBackgroundConfiguration? {
    get { __backgroundConfiguration.map { UIBackgroundConfiguration(copying: $0) } }
    set { __backgroundConfiguration = newValue?.storage.object }
  }
}

extension UITableViewHeaderFooterView {
  @nonobjc public func defaultContentConfiguration() -> UIListContentConfiguration {
    UIListContentConfiguration(copying: __defaultContentConfiguration())
  }
  @nonobjc public var contentConfiguration: UIContentConfiguration? {
    get { swiftValue(of: __contentConfiguration) }
    set { __contentConfiguration = object(of: newValue) }
  }
  @nonobjc public var backgroundConfiguration: UIBackgroundConfiguration? {
    get { __backgroundConfiguration.map { UIBackgroundConfiguration(copying: $0) } }
    set { __backgroundConfiguration = newValue?.storage.object }
  }
}

extension UICollectionViewCell {
  public typealias ConfigurationUpdateHandler = (_ cell: UICollectionViewCell, _ state: UICellConfigurationState) -> Void

  @nonobjc public var configurationUpdateHandler: ConfigurationUpdateHandler? {
    get { __configurationUpdateHandler }
    set { __configurationUpdateHandler = newValue }
  }
  @nonobjc public var contentConfiguration: UIContentConfiguration? {
    get { swiftValue(of: __contentConfiguration) }
    set { __contentConfiguration = object(of: newValue) }
  }
  @nonobjc public func defaultBackgroundConfiguration() -> UIBackgroundConfiguration {
    UIBackgroundConfiguration(copying: __defaultBackgroundConfiguration())
  }
  @nonobjc public var backgroundConfiguration: UIBackgroundConfiguration? {
    get { __backgroundConfiguration.map { UIBackgroundConfiguration(copying: $0) } }
    set { __backgroundConfiguration = newValue?.storage.object }
  }
}

extension UICollectionViewListCell {
  @nonobjc public func defaultContentConfiguration() -> UIListContentConfiguration {
    UIListContentConfiguration(copying: __defaultContentConfiguration())
  }
  @nonobjc public var accessories: [UICellAccessory] {
    get { __accessories.map { UICellAccessory(object: $0) } }
    set { __accessories = newValue.map { $0.object } }
  }
}
