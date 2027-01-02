// Windows beside the first, sizes of a sheet, and what only previews, Mac menus and assistive technology look at.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import DeveloperToolsSupport
import UIKit

public struct OpenWindowAction {
  @MainActor public func callAsFunction<D: Codable & Hashable>(value: D) { _apxGap("openWindow: a phone has one window") }
  @MainActor public func callAsFunction(id: String) { _apxGap("openWindow: a phone has one window") }
  @MainActor public func callAsFunction<D: Codable & Hashable>(id: String, value: D) { _apxGap("openWindow: a phone has one window") }
}
public struct DismissWindowAction {
  @MainActor public func callAsFunction() { _apxGap("dismissWindow: a phone has one window") }
  @MainActor public func callAsFunction(id: String) { _apxGap("dismissWindow: a phone has one window") }
}
extension EnvironmentValues {
  public var openWindow: OpenWindowAction { OpenWindowAction() }
  public var dismissWindow: DismissWindowAction { DismissWindowAction() }
  public var supportsMultipleWindows: Bool { false }
}

/// The content of a sheet, that a sizing can measure.
public struct PresentationSizingRoot {
  var measure: (ProposedViewSize) -> CGSize = { CGSize(width: $0.width ?? 0, height: $0.height ?? 0) }
  public func sizeThatFits(_ p: ProposedViewSize) -> CGSize { measure(p) }
}
public struct PresentationSizingContext { var last: CGSize?, room = CGSize.zero }
public protocol PresentationSizing { func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize }
extension PresentationSizing { public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { .unspecified } }
/// UNDOCUMENTED: how large a form and a page are, and that a sheet is a page by itself.
public struct AutomaticPresentationSizing: PresentationSizing {
  public init() {}
  public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { PagePresentationSizing().proposedSize(for: root, context: context) }
}
public struct FittedPresentationSizing: PresentationSizing {
  public init() {}
  public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { ProposedViewSize(root.sizeThatFits(.unspecified)) }
}
public struct FormPresentationSizing: PresentationSizing {
  public init() {}
  public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { ProposedViewSize(width: 540, height: 620) }
}
public struct PagePresentationSizing: PresentationSizing {
  public init() {}
  public func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize { ProposedViewSize(width: min(704, context.room.width), height: context.room.height) }
}
struct _ApxFittedSizing<S: PresentationSizing>: PresentationSizing {
  let base: S, horizontal: Bool, vertical: Bool
  func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
    var p = base.proposedSize(for: root, context: context)
    if horizontal { p.width = root.sizeThatFits(ProposedViewSize(width: nil, height: p.height)).width }
    if vertical { p.height = root.sizeThatFits(ProposedViewSize(width: p.width, height: nil)).height }
    return p
  }
}
struct _ApxStickySizing<S: PresentationSizing>: PresentationSizing {
  let base: S, horizontal: Bool, vertical: Bool
  func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
    var p = base.proposedSize(for: root, context: context)
    guard let last = context.last else { return p }
    if horizontal, let w = p.width { p.width = max(w, last.width) }
    if vertical, let h = p.height { p.height = max(h, last.height) }
    return p
  }
}
extension PresentationSizing where Self == AutomaticPresentationSizing { public static var automatic: Self { Self() } }
extension PresentationSizing where Self == FittedPresentationSizing { public static var fitted: Self { Self() } }
extension PresentationSizing where Self == FormPresentationSizing { public static var form: Self { Self() } }
extension PresentationSizing where Self == PagePresentationSizing { public static var page: Self { Self() } }

public struct DialogSeverity: Equatable, Sendable {
  let n: Int
  public static let automatic = DialogSeverity(n: 0), standard = DialogSeverity(n: 1), critical = DialogSeverity(n: 2)
}
extension View {
  /// Documented for the icon of a dialog on a Mac. A phone's has none.
  nonisolated public func dialogSeverity(_ severity: DialogSeverity) -> some View { self }
  /// Lines as high as the letters of the language need, also where none of them is in the text.
  nonisolated public func typesettingLanguage(_ language: TypesettingLanguage, isEnabled: Bool = true) -> some View { transformEnvironment(\.typesettingLanguage) { if isEnabled { $0 = language.language } } }
  nonisolated public func typesettingLanguage(_ language: Locale.Language, isEnabled: Bool = true) -> some View { typesettingLanguage(.explicit(language), isEnabled: isEnabled) }
}
public struct TypesettingLanguage: Equatable, Sendable {
  let language: Locale.Language?
  public static let automatic = TypesettingLanguage(language: nil)
  public static func explicit(_ language: Locale.Language) -> TypesettingLanguage { TypesettingLanguage(language: language) }
}

extension Preview {
  public init(_ name: String? = nil, traits: PreviewTrait<ViewTraits>..., body: @escaping @MainActor () -> any View) {
    self.init(_apxName: name)
  }
}

/// Only previews look at these, and nothing makes one here.
public struct PreviewDevice: RawRepresentable, ExpressibleByStringLiteral, Sendable {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public init(stringLiteral s: String) { rawValue = s }
}
public struct InterfaceOrientation: Equatable, Identifiable, CaseIterable, Sendable {
  let n: Int
  public var id: String { ["portrait", "portraitUpsideDown", "landscapeLeft", "landscapeRight"][n] }
  public static let portrait = InterfaceOrientation(n: 0), portraitUpsideDown = InterfaceOrientation(n: 1), landscapeLeft = InterfaceOrientation(n: 2), landscapeRight = InterfaceOrientation(n: 3)
  public static var allCases: [InterfaceOrientation] { [portrait, portraitUpsideDown, landscapeLeft, landscapeRight] }
}
/// Its previews are made by Xcode alone.
public protocol _PreviewProvider {
  static var _previews: Any { get }
  static var _platform: PreviewPlatform? { get }
}
public protocol PreviewProvider: _PreviewProvider {
  associatedtype Previews: View
  @ViewBuilder @MainActor(unsafe) static var previews: Previews { get }
  @MainActor(unsafe) static var platform: PreviewPlatform? { get }
}
extension PreviewProvider {
  public static var platform: PreviewPlatform? { nil }
  public static var _previews: Any { previews }
  public static var _platform: PreviewPlatform? { platform }
}
public enum PreviewPlatform: Sendable { case iOS, macOS, tvOS, watchOS }
public protocol PreviewContextKey { associatedtype Value; static var defaultValue: Value { get } }
public protocol PreviewContext { subscript<Key: PreviewContextKey>(key: Key.Type) -> Key.Value { get } }
extension View {
  nonisolated public func previewDisplayName(_ value: String?) -> some View { self }
  nonisolated public func previewContext<C: PreviewContext>(_ value: C) -> some View { self }
  nonisolated public func previewDevice(_ value: PreviewDevice?) -> some View { self }
  nonisolated public func previewInterfaceOrientation(_ value: InterfaceOrientation) -> some View { self }
}
#endif
