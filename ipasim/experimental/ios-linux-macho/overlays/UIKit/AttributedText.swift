// What takes AttributedString and AttributeContainer.
@_exported import UIKit
import Foundation

/// A change of the attributes of a title, that configurations keep.
public struct UIConfigurationTextAttributesTransformer {
  public let transform: (AttributeContainer) -> AttributeContainer
  public init(_ transform: @escaping (AttributeContainer) -> AttributeContainer) { self.transform = transform }
  public func callAsFunction(_ input: AttributeContainer) -> AttributeContainer { transform(input) }

  init?(_ object: __UIConfigurationTextAttributesTransformer?) {
    guard let object else { return nil }
    self.init { AttributeContainer(object(Dictionary($0))) }
  }
  var object: __UIConfigurationTextAttributesTransformer {
    let transform = self.transform
    return { Dictionary(transform(AttributeContainer($0))) }
  }
}

extension UIButton.Configuration {
  public var attributedTitle: AttributedString? {
    get { storage.object.attributedTitle.map { AttributedString($0) } }
    set { storage.own().attributedTitle = newValue.map { NSAttributedString($0) } }
  }
  public var attributedSubtitle: AttributedString? {
    get { storage.object.attributedSubtitle.map { AttributedString($0) } }
    set { storage.own().attributedSubtitle = newValue.map { NSAttributedString($0) } }
  }
  public var titleTextAttributesTransformer: UIConfigurationTextAttributesTransformer? {
    get { UIConfigurationTextAttributesTransformer(storage.object.titleTextAttributesTransformer) }
    set { storage.own().titleTextAttributesTransformer = newValue?.object }
  }
  public var subtitleTextAttributesTransformer: UIConfigurationTextAttributesTransformer? {
    get { UIConfigurationTextAttributesTransformer(storage.object.subtitleTextAttributesTransformer) }
    set { storage.own().subtitleTextAttributesTransformer = newValue?.object }
  }
}

extension UINavigationItem {
  public var attributedTitle: AttributedString? { get { __attributedTitle.map { AttributedString($0) } } set { __attributedTitle = newValue.map { NSAttributedString($0) } } }
  public var attributedSubtitle: AttributedString? { get { __attributedSubtitle.map { AttributedString($0) } } set { __attributedSubtitle = newValue.map { NSAttributedString($0) } } }
  public var largeAttributedSubtitle: AttributedString? { get { __largeAttributedSubtitle.map { AttributedString($0) } } set { __largeAttributedSubtitle = newValue.map { NSAttributedString($0) } } }
}
