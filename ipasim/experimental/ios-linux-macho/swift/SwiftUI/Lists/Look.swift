// How a List looks: what its style says, for the list and for what stands in it.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// UNDOCUMENTED all of the numbers: measured nowhere, chosen as UIKit's grouped tables have them.
struct _ApxListLook: Equatable {
  enum Kind { case plain, inset, grouped, insetGrouped, sidebar }
  var kind = Kind.insetGrouped, isForm = false
  /// Rows stand on plates, which are rounded in the inset kinds.
  var isGrouped: Bool { kind == .grouped || kind == .insetGrouped || kind == .sidebar }
  var isRounded: Bool { kind == .insetGrouped || kind == .sidebar }
  var side: CGFloat { isRounded ? 16 : 0 }
  var radius: CGFloat { isRounded ? 10 : 0 }
  var insets: EdgeInsets { EdgeInsets(top: 11, leading: isRounded ? 20 : 16, bottom: 11, trailing: isRounded ? 20 : 16) }
  var headerInsets: EdgeInsets { isGrouped ? EdgeInsets(top: 6, leading: side + insets.leading, bottom: 7, trailing: side + insets.trailing) : EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16) }
  var footerInsets: EdgeInsets { isGrouped ? EdgeInsets(top: 7, leading: side + insets.leading, bottom: 0, trailing: side + insets.trailing) : EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16) }
  /// The environment of headers and footers.
  func dress(_ e: inout EnvironmentValues) {
    if e.headerProminence == .increased && isGrouped { e.font = .title3.weight(.semibold); return }
    e.font = isGrouped ? .footnote : .subheadline.weight(.semibold)
    e.foregroundStyles = [AnyShapeStyle(Color.secondary)]
  }
}
extension EnvironmentValues {
  private enum Look {}
  private enum Style {}
  private enum Spacing {}
  private enum Sections {}
  private enum Header {}
  private enum Row {}
  private enum Prominent {}
  /// Of the list that this is in; nil: in none.
  var listLook: _ApxListLook? { get { self[_ApxKey(Look.self, nil)] } set { self[_ApxKey(Look.self, nil)] = newValue } }
  /// What `listStyle` says; nil: the usual one.
  var listKind: _ApxListLook.Kind? { get { self[_ApxKey(Style.self, nil)] } set { self[_ApxKey(Style.self, nil)] = newValue } }
  public var listRowSpacing: CGFloat? { get { self[_ApxKey(Spacing.self, nil)] } set { self[_ApxKey(Spacing.self, nil)] = newValue } }
  public var listSectionSpacing: ListSectionSpacing? { get { self[_ApxKey(Sections.self, nil)] } set { self[_ApxKey(Sections.self, nil)] = newValue } }
  public var defaultMinListHeaderHeight: CGFloat? { get { self[_ApxKey(Header.self, nil)] } set { self[_ApxKey(Header.self, nil)] = newValue } }
  public var defaultMinListRowHeight: CGFloat { get { self[_ApxKey(Row.self, 44)] } set { self[_ApxKey(Row.self, 44)] = newValue } }
  public var headerProminence: Prominence { get { self[_ApxKey(Prominent.self, .standard)] } set { self[_ApxKey(Prominent.self, .standard)] = newValue } }
}
public enum Prominence: Hashable, Sendable { case standard, increased }
public struct ListSectionSpacing: Sendable {
  /// nil: the usual one.
  let points: CGFloat?
  public static var `default`: ListSectionSpacing { Self(points: nil) }
  public static var compact: ListSectionSpacing { Self(points: 10) }
  public static func custom(_ spacing: CGFloat) -> ListSectionSpacing { Self(points: spacing) }
}
