// UIKit's attributes for AttributedString, with the names of the keys that NSAttributedString has for them. Foundation finds the scope by its symbol.
@_exported import UIKit
import Accessibility
import Foundation

extension AttributeScopes {
  public var uiKit: UIKitAttributes.Type { UIKitAttributes.self }
  /// What UIKit's text views draw.
  public struct UIKitAttributes: AttributeScope {
    public let font: FontAttribute
    public let paragraphStyle: ParagraphStyleAttribute
    public let foregroundColor: ForegroundColorAttribute
    public let backgroundColor: BackgroundColorAttribute
    public let ligature: LigatureAttribute
    public let kern: KernAttribute
    public let tracking: TrackingAttribute
    public let strikethroughStyle: StrikethroughStyleAttribute
    public let underlineStyle: UnderlineStyleAttribute
    public let strokeColor: StrokeColorAttribute
    public let strokeWidth: StrokeWidthAttribute
    public let shadow: ShadowAttribute
    public let textEffect: TextEffectAttribute
    public let attachment: AttachmentAttribute
    public let baselineOffset: BaselineOffsetAttribute
    public let underlineColor: UnderlineColorAttribute
    public let strikethroughColor: StrikethroughColorAttribute
    public let obliqueness: ObliquenessAttribute
    public let expansion: ExpansionAttribute
    public let accessibility: AccessibilityAttributes
    public let foundation: FoundationAttributes
  }
}
extension AttributeDynamicLookup {
  public subscript<T: AttributedStringKey>(dynamicMember keyPath: KeyPath<AttributeScopes.UIKitAttributes, T>) -> T { self[T.self] }
}

extension NSUnderlineStyle: @retroactive Hashable {}  // as values of attributes are

extension AttributeScopes.UIKitAttributes {
  @frozen public enum FontAttribute: AttributedStringKey {
    public typealias Value = UIFont
    public static var name: String { NSAttributedString.Key.font.rawValue }
  }
  @frozen public enum ParagraphStyleAttribute: AttributedStringKey {
    public typealias Value = NSParagraphStyle
    @available(iOS 16, *) public static var runBoundaries: AttributedString.AttributeRunBoundaries? { .paragraph }
    public static var name: String { NSAttributedString.Key.paragraphStyle.rawValue }
  }
  @frozen public enum ForegroundColorAttribute: AttributedStringKey {
    public typealias Value = UIColor
    public static var name: String { NSAttributedString.Key.foregroundColor.rawValue }
  }
  @frozen public enum BackgroundColorAttribute: AttributedStringKey {
    public typealias Value = UIColor
    public static var name: String { NSAttributedString.Key.backgroundColor.rawValue }
  }
  @frozen public enum LigatureAttribute: AttributedStringKey {
    public typealias Value = Int
    public static var name: String { NSAttributedString.Key.ligature.rawValue }
  }
  @frozen public enum KernAttribute: AttributedStringKey {
    public typealias Value = CGFloat
    public static var name: String { NSAttributedString.Key.kern.rawValue }
  }
  @frozen public enum TrackingAttribute: AttributedStringKey {
    public typealias Value = CGFloat
    public static var name: String { NSAttributedString.Key.tracking.rawValue }
  }
  @frozen public enum StrikethroughStyleAttribute: ObjectiveCConvertibleAttributedStringKey {
    public typealias Value = NSUnderlineStyle
    public typealias ObjectiveCValue = NSNumber
    public static var name: String { NSAttributedString.Key.strikethroughStyle.rawValue }
  }
  @frozen public enum UnderlineStyleAttribute: ObjectiveCConvertibleAttributedStringKey {
    public typealias Value = NSUnderlineStyle
    public typealias ObjectiveCValue = NSNumber
    public static var name: String { NSAttributedString.Key.underlineStyle.rawValue }
  }
  @frozen public enum StrokeColorAttribute: AttributedStringKey {
    public typealias Value = UIColor
    public static var name: String { NSAttributedString.Key.strokeColor.rawValue }
  }
  @frozen public enum StrokeWidthAttribute: AttributedStringKey {
    public typealias Value = CGFloat
    public static var name: String { NSAttributedString.Key.strokeWidth.rawValue }
  }
  @frozen public enum ShadowAttribute: AttributedStringKey {
    public typealias Value = NSShadow
    public static var name: String { NSAttributedString.Key.shadow.rawValue }
  }
  @frozen public enum TextEffectAttribute: ObjectiveCConvertibleAttributedStringKey {
    public typealias Value = NSAttributedString.TextEffectStyle
    public typealias ObjectiveCValue = NSString
    public static var name: String { NSAttributedString.Key.textEffect.rawValue }
  }
  @frozen public enum AttachmentAttribute: AttributedStringKey {
    public typealias Value = NSTextAttachment
    @available(iOS 16, *) public static var runBoundaries: AttributedString.AttributeRunBoundaries? { .character("\u{FFFC}") }
    @available(iOS 16, *) public static var inheritedByAddedText: Bool { false }
    public static var name: String { NSAttributedString.Key.attachment.rawValue }
  }
  @frozen public enum BaselineOffsetAttribute: AttributedStringKey {
    public typealias Value = CGFloat
    public static var name: String { NSAttributedString.Key.baselineOffset.rawValue }
  }
  @frozen public enum UnderlineColorAttribute: AttributedStringKey {
    public typealias Value = UIColor
    public static var name: String { NSAttributedString.Key.underlineColor.rawValue }
  }
  @frozen public enum StrikethroughColorAttribute: AttributedStringKey {
    public typealias Value = UIColor
    public static var name: String { NSAttributedString.Key.strikethroughColor.rawValue }
  }
  @frozen public enum ObliquenessAttribute: AttributedStringKey {
    public typealias Value = CGFloat
    public static var name: String { NSAttributedString.Key.obliqueness.rawValue }
  }
  @frozen public enum ExpansionAttribute: AttributedStringKey {
    public typealias Value = CGFloat
    public static var name: String { NSAttributedString.Key.expansion.rawValue }
  }
}
