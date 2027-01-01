// What the screen says and an app reads by `@Environment`: UIKit's traits as values of the environment.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

extension EnvironmentValues {
  private enum Horizontal {}
  private enum Vertical {}
  private enum Scale {}
  private enum TypeSize {}
  public var horizontalSizeClass: UserInterfaceSizeClass? { get { self[_ApxKey(Horizontal.self, nil)] } set { self[_ApxKey(Horizontal.self, nil)] = newValue } }
  public var verticalSizeClass: UserInterfaceSizeClass? { get { self[_ApxKey(Vertical.self, nil)] } set { self[_ApxKey(Vertical.self, nil)] = newValue } }
  public var displayScale: CGFloat { get { self[_ApxKey(Scale.self, 1)] } set { self[_ApxKey(Scale.self, 1)] = newValue } }
  public var dynamicTypeSize: DynamicTypeSize {
    get { self[_ApxKey(TypeSize.self, .large)] }
    set { self[_ApxKey(TypeSize.self, .large)] = newValue }
  }

  private enum Taken {}
  /// It comes from a page and says what that one's traits did; what a scene begins with does not.
  var isOfPage: Bool { self[_ApxKey(Taken.self, _ApxTaken?.none)] != nil }
  /// A page, a tab or a sheet has the environment that is around it, and a screen of its own. What the app has set there goes on; the rest is as
  /// its own traits say: that is what has the value still that the traits outside had.
  mutating func take(_ t: UITraitCollection) {
    let key = _ApxKey(Taken.self, _ApxTaken?.none), was = self[key]
    var now = was ?? _ApxTaken()
    now.direction = t.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
    now.width = UserInterfaceSizeClass(t.horizontalSizeClass); now.height = UserInterfaceSizeClass(t.verticalSizeClass)
    if t.displayScale > 0 { now.scale = t.displayScale }
    now.size = DynamicTypeSize(t.preferredContentSizeCategory) ?? .large
    screenScheme = t.userInterfaceStyle == .dark ? .dark : .light
    colorSchemeContrast = ColorSchemeContrast(t.accessibilityContrast) ?? .standard
    if was == nil || layoutDirection == was!.direction { layoutDirection = now.direction }
    if was == nil || horizontalSizeClass == was!.width { horizontalSizeClass = now.width }
    if was == nil || verticalSizeClass == was!.height { verticalSizeClass = now.height }
    if was == nil || displayScale == was!.scale { displayScale = now.scale }
    if was == nil || dynamicTypeSize == was!.size { dynamicTypeSize = now.size }
    self[key] = now
  }
}
/// What the traits have said to an environment.
struct _ApxTaken: Equatable {
  var direction = LayoutDirection.leftToRight, width: UserInterfaceSizeClass?, height: UserInterfaceSizeClass?, scale: CGFloat = 1, size = DynamicTypeSize.large
}
extension DynamicTypeSize {
  public init?(_ c: UIContentSizeCategory) {
    let all: [UIContentSizeCategory] = [.extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
                                        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge]
    guard let i = all.firstIndex(of: c) else { return nil }
    self = DynamicTypeSize.allCases[i]
  }
}
extension ColorScheme {
  public init?(_ s: UIUserInterfaceStyle) { switch s { case .light: self = .light; case .dark: self = .dark; default: return nil } }
}
extension UserInterfaceSizeClass {
  public init?(_ c: UIUserInterfaceSizeClass) { switch c { case .compact: self = .compact; case .regular: self = .regular; default: return nil } }
}
#endif
