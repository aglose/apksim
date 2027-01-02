// `sizeCategory`, the older name of `dynamicTypeSize`; the two are one value.
#if canImport(UIKit)
import UIKit

public enum ContentSizeCategory: Hashable, CaseIterable, Sendable {
  case extraSmall, small, medium, large, extraLarge, extraExtraLarge, extraExtraExtraLarge
  case accessibilityMedium, accessibilityLarge, accessibilityExtraLarge, accessibilityExtraExtraLarge, accessibilityExtraExtraExtraLarge
  private var index: Int { Self.allCases.firstIndex(of: self)! }
  init(_ t: DynamicTypeSize) { self = Self.allCases[DynamicTypeSize.allCases.firstIndex(of: t)!] }
  public init?(_ c: UIContentSizeCategory) { guard let t = DynamicTypeSize(c) else { return nil }; self.init(t) }
  var typeSize: DynamicTypeSize { DynamicTypeSize.allCases[index] }
  public var isAccessibilityCategory: Bool { self >= .accessibilityMedium }
  public static func < (a: Self, b: Self) -> Bool { a.index < b.index }
  public static func <= (a: Self, b: Self) -> Bool { a.index <= b.index }
  public static func > (a: Self, b: Self) -> Bool { a.index > b.index }
  public static func >= (a: Self, b: Self) -> Bool { a.index >= b.index }
}
extension EnvironmentValues {
  public var sizeCategory: ContentSizeCategory {
    get { ContentSizeCategory(dynamicTypeSize) }
    set { dynamicTypeSize = newValue.typeSize }
  }
}
#endif
