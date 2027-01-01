@_exported import UIKit
import Foundation

/// What a screen shows in place of content that is not there.
public struct UIContentUnavailableConfiguration: UIContentConfiguration, Hashable {
  var storage: SharedObject<__UIContentUnavailableConfiguration>
  init(copying object: __UIContentUnavailableConfiguration) { storage = SharedObject(copying: object) }
  private init(_ object: __UIContentUnavailableConfiguration) { storage = SharedObject(object) }

  public static func empty() -> UIContentUnavailableConfiguration { UIContentUnavailableConfiguration(.empty()) }
  public static func loading() -> UIContentUnavailableConfiguration { UIContentUnavailableConfiguration(.loading()) }
  public static func search() -> UIContentUnavailableConfiguration { UIContentUnavailableConfiguration(.search()) }

  public func makeContentView() -> UIView & UIContentView { UIContentUnavailableView(configuration: self) }
  public func updated(for state: UIConfigurationState) -> UIContentUnavailableConfiguration {
    guard let state = state as? UIContentUnavailableConfigurationState else { return self }
    return UIContentUnavailableConfiguration(storage.object.updatedConfiguration(for: state.storage.object))
  }

  public enum Alignment: Hashable, Sendable { case center, natural }
  public var alignment: Alignment {
    get { storage.object.alignment == .natural ? .natural : .center }
    set { storage.own().alignment = newValue == .natural ? .natural : .center }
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
  public var button: UIButton.Configuration {
    get { UIButton.Configuration(copying: storage.object.button) }
    set { storage.own().button = newValue.storage.object }
  }
  public var buttonProperties: ButtonProperties {
    get { ButtonProperties(copying: storage.object.buttonProperties) }
    set { newValue.write(to: storage.own().buttonProperties) }
  }
  public var secondaryButton: UIButton.Configuration {
    get { UIButton.Configuration(copying: storage.object.secondaryButton) }
    set { storage.own().secondaryButton = newValue.storage.object }
  }
  public var secondaryButtonProperties: ButtonProperties {
    get { ButtonProperties(copying: storage.object.secondaryButtonProperties) }
    set { newValue.write(to: storage.own().secondaryButtonProperties) }
  }
  public var axesPreservingSuperviewLayoutMargins: UIAxis {
    get { storage.object.axesPreservingSuperviewLayoutMargins }
    set { storage.own().axesPreservingSuperviewLayoutMargins = newValue }
  }
  public var directionalLayoutMargins: NSDirectionalEdgeInsets {
    get { storage.object.directionalLayoutMargins }
    set { storage.own().directionalLayoutMargins = newValue }
  }
  public var imageToTextPadding: CGFloat {
    get { storage.object.imageToTextPadding }
    set { storage.own().imageToTextPadding = newValue }
  }
  public var textToSecondaryTextPadding: CGFloat {
    get { storage.object.textToSecondaryTextPadding }
    set { storage.own().textToSecondaryTextPadding = newValue }
  }
  public var textToButtonPadding: CGFloat {
    get { storage.object.textToButtonPadding }
    set { storage.own().textToButtonPadding = newValue }
  }
  public var buttonToSecondaryButtonPadding: CGFloat {
    get { storage.object.buttonToSecondaryButtonPadding }
    set { storage.own().buttonToSecondaryButtonPadding = newValue }
  }
  public var background: UIBackgroundConfiguration {
    get { UIBackgroundConfiguration(copying: storage.object.background) }
    set { storage.own().background = newValue.storage.object }
  }

  public struct TextProperties: Hashable {
    private var storage: SharedObject<__UIContentUnavailableTextProperties>
    init(copying object: __UIContentUnavailableTextProperties) { storage = SharedObject(copying: object) }
    func write(to other: __UIContentUnavailableTextProperties) {
      let from = storage.object
      other.font = from.font
      other.color = from.color
      other.lineBreakMode = from.lineBreakMode
      other.numberOfLines = from.numberOfLines
      other.adjustsFontSizeToFitWidth = from.adjustsFontSizeToFitWidth
      other.minimumScaleFactor = from.minimumScaleFactor
      other.allowsDefaultTighteningForTruncation = from.allowsDefaultTighteningForTruncation
    }

    public var font: UIFont {
      get { storage.object.font }
      set { storage.own().font = newValue }
    }
    public var color: UIColor {
      get { storage.object.color }
      set { storage.own().color = newValue }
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
  }

  public struct ImageProperties: Hashable {
    private var storage: SharedObject<__UIContentUnavailableImageProperties>
    init(copying object: __UIContentUnavailableImageProperties) { storage = SharedObject(copying: object) }
    func write(to other: __UIContentUnavailableImageProperties) {
      let from = storage.object
      other.preferredSymbolConfiguration = from.preferredSymbolConfiguration
      other.tintColor = from.tintColor
      other.cornerRadius = from.cornerRadius
      other.maximumSize = from.maximumSize
      other.accessibilityIgnoresInvertColors = from.accessibilityIgnoresInvertColors
    }

    public var preferredSymbolConfiguration: UIImage.SymbolConfiguration? {
      get { storage.object.preferredSymbolConfiguration }
      set { storage.own().preferredSymbolConfiguration = newValue }
    }
    public var tintColor: UIColor? {
      get { storage.object.tintColor }
      set { storage.own().tintColor = newValue }
    }
    public var cornerRadius: CGFloat {
      get { storage.object.cornerRadius }
      set { storage.own().cornerRadius = newValue }
    }
    public var maximumSize: CGSize {
      get { storage.object.maximumSize }
      set { storage.own().maximumSize = newValue }
    }
    public var accessibilityIgnoresInvertColors: Bool {
      get { storage.object.accessibilityIgnoresInvertColors }
      set { storage.own().accessibilityIgnoresInvertColors = newValue }
    }
  }

  public struct ButtonProperties: Hashable {
    private var storage: SharedObject<__UIContentUnavailableButtonProperties>
    init(copying object: __UIContentUnavailableButtonProperties) { storage = SharedObject(copying: object) }
    func write(to other: __UIContentUnavailableButtonProperties) {
      let from = storage.object
      other.primaryAction = from.primaryAction
      other.menu = from.menu
      other.isEnabled = from.isEnabled
    }

    public var primaryAction: UIAction? {
      get { storage.object.primaryAction }
      set { storage.own().primaryAction = newValue }
    }
    public var menu: UIMenu? {
      get { storage.object.menu }
      set { storage.own().menu = newValue }
    }
    public var isEnabled: Bool {
      get { storage.object.isEnabled }
      set { storage.own().isEnabled = newValue }
    }
  }
}

public struct UIContentUnavailableConfigurationState: UIConfigurationState, Hashable {
  var storage: SharedObject<__UIContentUnavailableConfigurationState>

  public nonisolated init(traitCollection: UITraitCollection) {
    storage = SharedObject(__UIContentUnavailableConfigurationState(traitCollection: traitCollection))
  }
  public nonisolated var traitCollection: UITraitCollection {
    get { storage.object.traitCollection }
    set { storage.own().traitCollection = newValue }
  }
  public nonisolated subscript(key: UIConfigurationStateCustomKey) -> AnyHashable? {
    get { storage.object.customState(forKey: key) as? AnyHashable }
    set { storage.own().setCustom(newValue, forKey: key) }
  }
  public nonisolated var searchText: String? {
    get { storage.object.searchText }
    set { storage.own().searchText = newValue }
  }
}

extension UIContentUnavailableConfigurationState: _ObjectiveCBridgeable {
  public func _bridgeToObjectiveC() -> __UIContentUnavailableConfigurationState {
    storage.object.copy() as! __UIContentUnavailableConfigurationState
  }
  public static func _forceBridgeFromObjectiveC(_ source: __UIContentUnavailableConfigurationState, result: inout Self?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }
  public static func _conditionallyBridgeFromObjectiveC(_ source: __UIContentUnavailableConfigurationState, result: inout Self?) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }
  public static func _unconditionallyBridgeFromObjectiveC(_ source: __UIContentUnavailableConfigurationState?) -> Self {
    var state = Self(traitCollection: .current)
    if let source { state.storage = SharedObject(copying: source) }
    return state
  }
}

extension UIContentUnavailableView: UIContentView {
  @nonobjc public convenience init(configuration: UIContentUnavailableConfiguration) {
    self.init(__configuration: configuration.storage.object)
  }
  @nonobjc public var configuration: UIContentConfiguration {
    get { UIContentUnavailableConfiguration(copying: __configuration) }
    set {
      guard let value = newValue as? UIContentUnavailableConfiguration else {
        fatalError("Unsupported configuration for UIContentUnavailableView: \(newValue)")
      }
      __configuration = value.storage.object
    }
  }
}

extension UIViewController {
  /// What the controller shows over its view, or nil.
  @nonobjc public var contentUnavailableConfiguration: UIContentConfiguration? {
    get { swiftValue(of: __contentUnavailableConfiguration) }
    set { __contentUnavailableConfiguration = object(of: newValue) }
  }
}
