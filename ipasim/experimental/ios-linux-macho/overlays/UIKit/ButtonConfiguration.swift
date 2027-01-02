@_exported import UIKit
import Foundation

extension UIButton {
  public typealias ConfigurationUpdateHandler = (UIButton) -> Void

  /// What a button shows and how, as a value.
  public struct Configuration: Hashable {
    var storage: SharedObject<__UIButtonConfiguration>
    init(copying object: __UIButtonConfiguration) { storage = SharedObject(copying: object) }
    private init(_ object: __UIButtonConfiguration) { storage = SharedObject(object) }

    public enum Size: Hashable, Sendable { case mini, small, medium, large }
    public enum TitleAlignment: Hashable, Sendable { case automatic, leading, center, trailing }
    public enum CornerStyle: Hashable, Sendable { case fixed, dynamic, small, medium, large, capsule }

    public static func plain() -> Configuration { Configuration(.plain()) }
    public static func tinted() -> Configuration { Configuration(.tinted()) }
    public static func gray() -> Configuration { Configuration(.gray()) }
    public static func filled() -> Configuration { Configuration(.filled()) }
    public static func borderless() -> Configuration { Configuration(.borderless()) }
    public static func bordered() -> Configuration { Configuration(.bordered()) }
    public static func borderedTinted() -> Configuration { Configuration(.borderedTinted()) }
    public static func borderedProminent() -> Configuration { Configuration(.borderedProminent()) }

    // The glass of iOS 26 is drawn as the older looks that are nearest to it.
    public static func glass() -> Configuration { gray() }
    public static func clearGlass() -> Configuration { plain() }
    public static func prominentGlass() -> Configuration { filled() }
    public static func prominentClearGlass() -> Configuration { tinted() }

    @MainActor @preconcurrency public func updated(for button: UIButton) -> Configuration {
      Configuration(storage.object.updatedConfiguration(for: button))
    }

    public var background: UIBackgroundConfiguration {
      get { UIBackgroundConfiguration(copying: storage.object.background) }
      set { storage.own().background = newValue.storage.object.copy() as! __UIBackgroundConfiguration }
    }
    /// How the next symbol takes the place of the one that shows.
    public var symbolContentTransition: UISymbolContentTransition? {
      get { storage.object.symbolContentTransition }
      set { storage.own().symbolContentTransition = newValue }
    }
    public var cornerStyle: CornerStyle {
      get {
        switch storage.object.cornerStyle {
        case .fixed: return .fixed
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .capsule: return .capsule
        default: return .dynamic
        }
      }
      set {
        let style: __UIButtonConfigurationCornerStyle
        switch newValue {
        case .fixed: style = .fixed
        case .dynamic: style = .dynamic
        case .small: style = .small
        case .medium: style = .medium
        case .large: style = .large
        case .capsule: style = .capsule
        }
        storage.own().cornerStyle = style
      }
    }
    public var buttonSize: Size {
      get {
        switch storage.object.buttonSize {
        case .mini: return .mini
        case .small: return .small
        case .large: return .large
        default: return .medium
        }
      }
      set {
        let size: __UIButtonConfigurationSize
        switch newValue {
        case .mini: size = .mini
        case .small: size = .small
        case .medium: size = .medium
        case .large: size = .large
        }
        storage.own().buttonSize = size
      }
    }
    public var baseForegroundColor: UIColor? {
      get { storage.object.baseForegroundColor }
      set { storage.own().baseForegroundColor = newValue }
    }
    public var baseBackgroundColor: UIColor? {
      get { storage.object.baseBackgroundColor }
      set { storage.own().baseBackgroundColor = newValue }
    }
    public var image: UIImage? {
      get { storage.object.image }
      set { storage.own().image = newValue }
    }
    public var imageColorTransformer: UIConfigurationColorTransformer? {
      get { storage.object.imageColorTransformer.map { UIConfigurationColorTransformer($0) } }
      set { storage.own().imageColorTransformer = newValue?.transform }
    }
    public var preferredSymbolConfigurationForImage: UIImage.SymbolConfiguration? {
      get { storage.object.preferredSymbolConfigurationForImage }
      set { storage.own().preferredSymbolConfigurationForImage = newValue }
    }
    public var showsActivityIndicator: Bool {
      get { storage.object.showsActivityIndicator }
      set { storage.own().showsActivityIndicator = newValue }
    }
    public var title: String? {
      get { storage.object.title }
      set { storage.own().title = newValue }
    }
    public var titleLineBreakMode: NSLineBreakMode {
      get { storage.object.titleLineBreakMode }
      set { storage.own().titleLineBreakMode = newValue }
    }
    public var subtitle: String? {
      get { storage.object.subtitle }
      set { storage.own().subtitle = newValue }
    }
    public var subtitleLineBreakMode: NSLineBreakMode {
      get { storage.object.subtitleLineBreakMode }
      set { storage.own().subtitleLineBreakMode = newValue }
    }
    public var contentInsets: NSDirectionalEdgeInsets {
      get { storage.object.contentInsets }
      set { storage.own().contentInsets = newValue }
    }
    public mutating func setDefaultContentInsets() { storage.own().setDefaultContentInsets() }
    public var imagePlacement: NSDirectionalRectEdge {
      get { storage.object.imagePlacement }
      set { storage.own().imagePlacement = newValue }
    }
    public var imagePadding: CGFloat {
      get { storage.object.imagePadding }
      set { storage.own().imagePadding = newValue }
    }
    public var titlePadding: CGFloat {
      get { storage.object.titlePadding }
      set { storage.own().titlePadding = newValue }
    }
    public var titleAlignment: TitleAlignment {
      get {
        switch storage.object.titleAlignment {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        default: return .automatic
        }
      }
      set {
        let alignment: __UIButtonConfigurationTitleAlignment
        switch newValue {
        case .automatic: alignment = .automatic
        case .leading: alignment = .leading
        case .center: alignment = .center
        case .trailing: alignment = .trailing
        }
        storage.own().titleAlignment = alignment
      }
    }
    public var automaticallyUpdateForSelection: Bool {
      get { storage.object.automaticallyUpdateForSelection }
      set { storage.own().automaticallyUpdateForSelection = newValue }
    }
  }

  @nonobjc public var configuration: Configuration? {
    get { __configuration.map { Configuration(copying: $0) } }
    set { __configuration = newValue?.storage.object }
  }
  public convenience init(configuration: Configuration, primaryAction: UIAction? = nil) {
    self.init(__configuration: configuration.storage.object, primaryAction: primaryAction)
  }
  public convenience init(type buttonType: ButtonType = .system, primaryAction: UIAction?) {
    self.init(__type: buttonType, primaryAction: primaryAction)
  }
}
