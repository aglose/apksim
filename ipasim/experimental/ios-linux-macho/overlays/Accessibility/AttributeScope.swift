// How text is to be spoken, for AttributedString: the keys are those that NSAttributedString has in UIKit (UIAccessibility.m). Nobody speaks here.
// UNDOCUMENTED: the raw values of the enumerations, which are what the Objective-C constants hold.
import Foundation

extension AttributeScopes {
  public var accessibility: AccessibilityAttributes.Type { AccessibilityAttributes.self }
  public struct AccessibilityAttributes: AttributeScope {
    public let accessibilitySpeechPhoneticNotation: IPANotationAttribute
    public let accessibilitySpeechSpellsOutCharacters: SpellOutAttribute
    public let accessibilitySpeechAnnouncementsQueued: QueueAnnouncementAttribute
    public let accessibilitySpeechAdjustedPitch: AdjustedPitchAttribute
    public let accessibilitySpeechIncludesPunctuation: IncludesPunctuationAttribute
    public let accessibilitySpeechAnnouncementPriority: AnnouncementPriorityAttribute
    public let accessibilitySpeechSSML: SpeechSSMLAttribute
    public let accessibilityTextCustom: TextCustomAttribute
    public let accessibilityTextualContext: TextualContextAttribute
    public let accessibilityHeadingLevel: HeadingLevelAttribute
  }
}
extension AttributeDynamicLookup {
  public subscript<T: AttributedStringKey>(dynamicMember keyPath: KeyPath<AttributeScopes.AccessibilityAttributes, T>) -> T { self[T.self] }
}

extension AttributeScopes.AccessibilityAttributes {
  @frozen public enum IPANotationAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey {
    public typealias Value = String
    public static var name: String { "UIAccessibilitySpeechAttributeIPANotation" }
  }
  @frozen public enum SpellOutAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey {
    public typealias Value = Bool
    public static var name: String { "UIAccessibilitySpeechAttributeSpellOut" }
  }
  @frozen public enum QueueAnnouncementAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey {
    public typealias Value = Bool
    public static var name: String { "UIAccessibilitySpeechAttributeQueueAnnouncement" }
  }
  @frozen public enum AdjustedPitchAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey {
    public typealias Value = Double
    public static var name: String { "UIAccessibilitySpeechAttributePitch" }
  }
  @frozen public enum IncludesPunctuationAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey {
    public typealias Value = Bool
    public static var name: String { "UIAccessibilitySpeechAttributePunctuation" }
  }
  @frozen public enum SpeechSSMLAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey {
    public typealias Value = String
    public static var name: String { "UIAccessibilitySpeechAttributeSSML" }
  }
  @frozen public enum TextCustomAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey {
    public typealias Value = [String]
    public static var name: String { "UIAccessibilityTextAttributeCustom" }
  }
  @frozen public enum AnnouncementPriorityAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey, ObjectiveCConvertibleAttributedStringKey {
    public typealias ObjectiveCValue = NSString
    public enum AnnouncementPriority: String, Codable, Hashable, Sendable {
      case `default` = "UIAccessibilityPriorityDefault", high = "UIAccessibilityPriorityHigh", low = "UIAccessibilityPriorityLow"
    }
    public typealias Value = AnnouncementPriority
    public static var name: String { "UIAccessibilitySpeechAttributeAnnouncementPriority" }
    public static func objectiveCValue(for value: Value) throws -> NSString { value.rawValue as NSString }
    public static func value(for object: NSString) throws -> Value { try known(Value(rawValue: object as String)) }
  }
  @frozen public enum TextualContextAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey, ObjectiveCConvertibleAttributedStringKey {
    public typealias ObjectiveCValue = NSString
    public enum TextualContext: String, Codable, Hashable, Sendable {
      case plain = "", console = "UIAccessibilityTextualContextConsole", fileSystem = "UIAccessibilityTextualContextFileSystem"
      case messaging = "UIAccessibilityTextualContextMessaging", narrative = "UIAccessibilityTextualContextNarrative"
      case sourceCode = "UIAccessibilityTextualContextSourceCode", spreadsheet = "UIAccessibilityTextualContextSpreadsheet"
      case wordProcessing = "UIAccessibilityTextualContextWordProcessing"
    }
    public typealias Value = TextualContext
    public static var name: String { "UIAccessibilityTextAttributeContext" }
    public static func objectiveCValue(for value: Value) throws -> NSString { value.rawValue as NSString }
    public static func value(for object: NSString) throws -> Value { try known(Value(rawValue: object as String)) }
  }
  @frozen public enum HeadingLevelAttribute: CodableAttributedStringKey, MarkdownDecodableAttributedStringKey, ObjectiveCConvertibleAttributedStringKey {
    public typealias ObjectiveCValue = NSNumber
    public enum HeadingLevel: Int, Codable, Hashable, Sendable { case unspecified, h1, h2, h3, h4, h5, h6 }
    public typealias Value = HeadingLevel
    public static var name: String { "UIAccessibilityTextAttributeHeadingLevel" }
    public static func objectiveCValue(for value: Value) throws -> NSNumber { value.rawValue as NSNumber }
    public static func value(for object: NSNumber) throws -> Value { try known(Value(rawValue: object.intValue)) }
  }
  private static func known<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.coderInvalidValue) }
    return value
  }
}
