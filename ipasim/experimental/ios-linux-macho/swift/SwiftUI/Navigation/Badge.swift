// badge, for tabs and rows.
#if canImport(UIKit)
import Foundation

enum _ApxBadgeKey: _ViewTraitKey { static var defaultValue: _ApxBadge? { nil } }
struct _ApxBadge { let text: Text }
extension View {
  /// A tab shows it in the bar, a row of a list on its trailing side.
  nonisolated public func badge(_ count: Int) -> some View { _trait(_ApxBadgeKey.self, count == 0 ? nil : _ApxBadge(text: Text("\(count)"))) }
  nonisolated public func badge(_ label: Text?) -> some View { _trait(_ApxBadgeKey.self, label.map(_ApxBadge.init)) }
  nonisolated public func badge(_ key: LocalizedStringKey?) -> some View { badge(key.map { Text($0) }) }
  @_disfavoredOverload nonisolated public func badge<S: StringProtocol>(_ label: S?) -> some View { badge(label.map { Text($0) }) }
}
#endif
