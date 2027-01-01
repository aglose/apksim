@_exported import UIKit
import Foundation

// ---- Focus ----
extension UIFocusSystem {
  @MainActor @preconcurrency public class func focusSystem(for environment: UIFocusEnvironment) -> UIFocusSystem? { UIFocusSystem(for: environment) }
}
extension UIFocusEnvironment {
  @MainActor @preconcurrency public func contains(_ environment: UIFocusEnvironment) -> Bool {
    var at: UIFocusEnvironment? = environment
    while let one = at, one !== self { at = one.parentFocusEnvironment }
    return at != nil
  }
}
extension UIFocusItem {
  @MainActor @preconcurrency public var isFocused: Bool { UIFocusSystem(for: self)?.focusedItem === self }
}

// ---- Selecting with a band ----
extension UIBandSelectionInteraction {
  @MainActor @preconcurrency public var selectionRect: CGRect? { __selectionRect.isNull ? nil : __selectionRect }
}

// ---- The badge of a bar button item ----
extension UIBarButtonItem {
  @MainActor public struct Badge {
    var object: __UIBarButtonItemBadge
    init(_ object: __UIBarButtonItemBadge) { self.object = object }

    public static func count(_ count: Int) -> Badge { Badge(__UIBarButtonItemBadge(count: max(count, 0))) }
    public static func string(_ string: String) -> Badge { Badge(__UIBarButtonItemBadge(string: string)) }
    public static func indicator() -> Badge { Badge(__UIBarButtonItemBadge.indicator()) }

    public var stringValue: String? { object.stringValue }
    public var foregroundColor: UIColor? { get { object.foregroundColor } set { change { $0.foregroundColor = newValue } } }
    public var backgroundColor: UIColor? { get { object.backgroundColor } set { change { $0.backgroundColor = newValue } } }
    public var font: UIFont? { get { object.font } set { change { $0.font = newValue } } }
    private mutating func change(_ body: (__UIBarButtonItemBadge) -> Void) {
      object = object.copy() as! __UIBarButtonItemBadge
      body(object)
    }
  }
  @MainActor @preconcurrency public var badge: Badge? {
    get { __badge.map { Badge($0) } }
    set { __badge = newValue?.object }
  }
}

// ---- The track of a slider ----
extension UISlider {
  public struct TrackConfiguration {
    public struct Tick {
      public let position: Float
      public var title: String?
      public var image: UIImage?
      public init(position: Float, title: String? = nil, image: UIImage? = nil) {
        self.position = position
        self.title = title
        self.image = image
      }
    }
    public var allowsTickValuesOnly: Bool
    public var neutralValue: Float
    public var enabledRange: ClosedRange<Float>
    public let ticks: [Tick]

    public init(allowsTickValuesOnly: Bool = true, neutralValue: Float = 0, enabledRange: ClosedRange<Float> = 0...1, ticks: [Tick]) {
      self.allowsTickValuesOnly = allowsTickValuesOnly
      self.neutralValue = neutralValue
      self.enabledRange = enabledRange
      self.ticks = ticks
    }
    public init(allowsTickValuesOnly: Bool = true, neutralValue: Float = 0, enabledRange: ClosedRange<Float> = 0...1, numberOfTicks: Int) {
      self.init(__UISliderTrackConfiguration(numberOfTicks: numberOfTicks))
      self.allowsTickValuesOnly = allowsTickValuesOnly
      self.neutralValue = neutralValue
      self.enabledRange = enabledRange
    }
    init(_ o: __UISliderTrackConfiguration) {
      allowsTickValuesOnly = o.allowsTickValuesOnly
      neutralValue = o.neutralValue
      enabledRange = o.minimumEnabledValue...max(o.minimumEnabledValue, o.maximumEnabledValue)
      ticks = o.ticks.map { Tick(position: $0.position, title: $0.title, image: $0.image) }
    }
    var object: __UISliderTrackConfiguration {
      let o = __UISliderTrackConfiguration(ticks: ticks.map { __UISliderTick(position: $0.position, title: $0.title, image: $0.image) })
      o.allowsTickValuesOnly = allowsTickValuesOnly
      o.neutralValue = neutralValue
      o.minimumEnabledValue = enabledRange.lowerBound
      o.maximumEnabledValue = enabledRange.upperBound
      return o
    }
  }
  @MainActor @preconcurrency public var trackConfiguration: TrackConfiguration? {
    get { __trackConfiguration.map { TrackConfiguration($0) } }
    set { __trackConfiguration = newValue?.object }
  }
}

// ---- What is in a text ----
extension UITextItem {
  public enum Content {
    case link(URL)
    case textAttachment(NSTextAttachment)
    case tag(String)
  }
  @MainActor @preconcurrency public var content: Content {
    if let link = __link { return .link(link) }
    if let attachment = __textAttachment { return .textAttachment(attachment) }
    return .tag(__tagIdentifier ?? "")
  }
}
extension UITextItem.MenuConfiguration {
  public enum Preview {
    case `default`
    case view(UIView)
  }
  @MainActor @preconcurrency public convenience init(preview: Preview? = .default, menu: UIMenu) {
    switch preview {
    case nil: self.init(__preview: nil, menu: menu)
    case .default?: self.init(__preview: __UITextItemMenuPreview.default(), menu: menu)
    case .view(let view)?: self.init(__preview: __UITextItemMenuPreview(view: view), menu: menu)
    }
  }
}

// ---- Reading pictures ----
public struct UIImageReader {
  public struct Configuration {
    public var prefersHighDynamicRange = false
    public var preferredThumbnailSize = CGSize.zero
    public var preparesImagesForDisplay = false
    public var pixelsPerInch = 0.0
    public init() {}
  }
  public static let `default` = UIImageReader(configuration: Configuration())
  public let configuration: Configuration
  private let object: __UIImageReader

  public init(configuration: Configuration) {
    self.configuration = configuration
    let c = __UIImageReaderConfiguration()
    c.prefersHighDynamicRange = configuration.prefersHighDynamicRange
    c.preferredThumbnailSize = configuration.preferredThumbnailSize
    c.preparesImagesForDisplay = configuration.preparesImagesForDisplay
    c.pixelsPerInch = CGFloat(configuration.pixelsPerInch)
    object = __UIImageReader(configuration: c)
  }
  public func image(contentsOf fileURL: URL) -> UIImage? { object.image(withContentsOfFileURL: fileURL) }
  public func image(data: Data) -> UIImage? { object.image(with: data) }
  public func image(contentsOf fileURL: URL) async -> UIImage? {
    await withCheckedContinuation { next in object.image(withContentsOfFileURL: fileURL) { next.resume(returning: $0) } }
  }
  public func image(data: Data) async -> UIImage? {
    await withCheckedContinuation { next in object.image(with: data) { next.resume(returning: $0) } }
  }
}
