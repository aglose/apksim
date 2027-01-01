// What a view says about the bars around it: titles, what is hidden, what is behind them.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct NavigationBarItem { public enum TitleDisplayMode: Hashable { case automatic, inline, large } }
extension View {
  nonisolated public func navigationTitle(_ title: Text) -> some View { _apxLook { $0.title = title } }
  nonisolated public func navigationTitle(_ titleKey: LocalizedStringKey) -> some View { navigationTitle(Text(titleKey)) }
  @_disfavoredOverload nonisolated public func navigationTitle<S: StringProtocol>(_ title: S) -> some View { navigationTitle(Text(title)) }
  /// Rename in the menu under the title makes a field of it, whose text the binding follows.
  nonisolated public func navigationTitle(_ title: Binding<String>) -> some View { _apxLook { $0.title = Text(verbatim: title.wrappedValue); $0.named = title } }
  nonisolated public func navigationBarTitle(_ title: Text) -> some View { navigationTitle(title) }
  nonisolated public func navigationBarTitle(_ titleKey: LocalizedStringKey) -> some View { navigationTitle(Text(titleKey)) }
  @_disfavoredOverload nonisolated public func navigationBarTitle<S: StringProtocol>(_ title: S) -> some View { navigationTitle(Text(title)) }
  nonisolated public func navigationBarTitle(_ title: Text, displayMode: NavigationBarItem.TitleDisplayMode) -> some View { navigationTitle(title).navigationBarTitleDisplayMode(displayMode) }
  nonisolated public func navigationBarTitle(_ titleKey: LocalizedStringKey, displayMode: NavigationBarItem.TitleDisplayMode) -> some View { navigationTitle(Text(titleKey)).navigationBarTitleDisplayMode(displayMode) }
  @_disfavoredOverload nonisolated public func navigationBarTitle<S: StringProtocol>(_ title: S, displayMode: NavigationBarItem.TitleDisplayMode) -> some View { navigationTitle(Text(title)).navigationBarTitleDisplayMode(displayMode) }
  nonisolated public func navigationBarTitleDisplayMode(_ displayMode: NavigationBarItem.TitleDisplayMode) -> some View { _apxLook { $0.display = "\(displayMode)" } }
  nonisolated public func toolbarTitleDisplayMode(_ mode: ToolbarTitleDisplayMode) -> some View { _apxLook { $0.display = mode._apx.name } }
  nonisolated public func navigationSubtitle(_ subtitle: Text) -> some View { _apxLook { $0.subtitle = subtitle } }
  nonisolated public func navigationSubtitle(_ subtitleKey: LocalizedStringKey) -> some View { navigationSubtitle(Text(subtitleKey)) }
  @_disfavoredOverload nonisolated public func navigationSubtitle<S: StringProtocol>(_ subtitle: S) -> some View { navigationSubtitle(Text(subtitle)) }

  nonisolated public func navigationBarHidden(_ hidden: Bool) -> some View { toolbar(hidden ? .hidden : .automatic, for: .navigationBar) }
  nonisolated public func navigationBarBackButtonHidden(_ hidesBackButton: Bool = true) -> some View { _apxLook { $0.hidesBack = hidesBackButton } }
  nonisolated public func statusBar(hidden: Bool) -> some View { _apxLook { $0.hidesStatusBar = hidden } }
  nonisolated public func statusBarHidden(_ hidden: Bool = true) -> some View { statusBar(hidden: hidden) }

  nonisolated public func toolbar(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View { _apxLook { for b in _apxBars(bars) { $0.bars[b] = visibility } } }
  nonisolated public func toolbarVisibility(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View { _apxLook { for b in _apxBars(bars) { $0.bars[b] = visibility } } }
  nonisolated public func toolbarBackground(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View { _apxLook { for b in _apxBars(bars) { $0.backgrounds[b] = visibility } } }
  nonisolated public func toolbarBackgroundVisibility(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View { _apxLook { for b in _apxBars(bars) { $0.backgrounds[b] = visibility } } }
  nonisolated public func toolbarBackground<S: ShapeStyle>(_ style: S, for bars: ToolbarPlacement...) -> some View { _apxLook { for b in _apxBars(bars) { $0.fills[b] = AnyShapeStyle(style) } } }
  nonisolated public func toolbarColorScheme(_ colorScheme: ColorScheme?, for bars: ToolbarPlacement...) -> some View { _apxLook { for b in _apxBars(bars) { $0.schemes[b] = colorScheme } } }
  nonisolated public func toolbar(removing defaultItemKind: ToolbarDefaultItemKind?) -> some View {
    _apxLook {
      if defaultItemKind?._apx.name == "title" { $0.hidesTitle = true } else if defaultItemKind?._apx.name == "sidebarToggle" { $0.hidesSidebarToggle = true }
      else if let defaultItemKind { _apxGap("toolbar(removing: .\(defaultItemKind._apx.name))") }
    }
  }
  nonisolated public func toolbarRole(_ role: ToolbarRole) -> some View { _apxLook { $0.role = role._apx.name } }

  /// Says what is not there and goes on without it.
  nonisolated func _apxGapped(_ what: String?) -> Self { if let what { _apxGap(what) }; return self }
}
/// No bar named, or the one that is automatic: the navigation bar.
private func _apxBars(_ b: [ToolbarPlacement]) -> [String] { b.isEmpty ? ["navigationBar"] : b.map { $0._apx.name == "automatic" ? "navigationBar" : $0._apx.name } }

// MARK: Names

public struct ToolbarRole: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension ToolbarRole {
  public static var navigationStack: ToolbarRole { ToolbarRole(_apx: _ApxToken("navigationStack")) }
  public static var browser: ToolbarRole { ToolbarRole(_apx: _ApxToken("browser")) }
  public static var automatic: ToolbarRole { ToolbarRole(_apx: _ApxToken("automatic")) }
  public static var editor: ToolbarRole { ToolbarRole(_apx: _ApxToken("editor")) }
}
public struct ToolbarPlacement: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension ToolbarPlacement {
  public static var navigationBar: ToolbarPlacement { ToolbarPlacement(_apx: _ApxToken("navigationBar")) }
  public static var tabBar: ToolbarPlacement { ToolbarPlacement(_apx: _ApxToken("tabBar")) }
  public static var bottomBar: ToolbarPlacement { ToolbarPlacement(_apx: _ApxToken("bottomBar")) }
  public static var automatic: ToolbarPlacement { ToolbarPlacement(_apx: _ApxToken("automatic")) }
}
public struct ToolbarDefaultItemKind: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension ToolbarDefaultItemKind {
  public static var title: ToolbarDefaultItemKind { ToolbarDefaultItemKind(_apx: _ApxToken("title")) }
  public static var sidebarToggle: ToolbarDefaultItemKind { ToolbarDefaultItemKind(_apx: _ApxToken("sidebarToggle")) }
}
public struct ToolbarTitleDisplayMode: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension ToolbarTitleDisplayMode {
  public static var inlineLarge: ToolbarTitleDisplayMode { ToolbarTitleDisplayMode(_apx: _ApxToken("inlineLarge")) }
  public static var automatic: ToolbarTitleDisplayMode { ToolbarTitleDisplayMode(_apx: _ApxToken("automatic")) }
  public static var inline: ToolbarTitleDisplayMode { ToolbarTitleDisplayMode(_apx: _ApxToken("inline")) }
  public static var large: ToolbarTitleDisplayMode { ToolbarTitleDisplayMode(_apx: _ApxToken("large")) }
}
#endif
