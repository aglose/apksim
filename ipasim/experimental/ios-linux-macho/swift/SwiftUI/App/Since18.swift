// Small types of iOS 18 and 26 that say something about windows, pointers, previews and what is read aloud. Most have nothing to do on a phone.
import CoreGraphics
import Foundation
import UIKit

// MARK: Directions

@frozen public enum HorizontalDirection: Int8, CaseIterable, Codable, Sendable {
  case leading, trailing
  @frozen public struct Set: OptionSet, Equatable, Hashable, Sendable {
    public typealias Element = Set
    public let rawValue: Int8
    public init(rawValue: Int8) { self.rawValue = rawValue }
    public init(_ direction: HorizontalDirection) { self.init(rawValue: 1 << direction.rawValue) }
    public static let leading = Set(.leading), trailing = Set(.trailing), all: Set = [.leading, .trailing]
  }
}
@frozen public enum VerticalDirection: Int8, CaseIterable, Codable, Sendable {
  case up, down
  @frozen public struct Set: OptionSet, Sendable {
    public typealias Element = Set
    public let rawValue: Int8
    public init(rawValue: Int8) { self.rawValue = rawValue }
    public init(_ direction: VerticalDirection) { self.init(rawValue: 1 << direction.rawValue) }
    public static let up = Set(.up), down = Set(.down), all: Set = [.up, .down]
  }
}

// MARK: Windows: there is one, which fills the screen

public struct SceneRestorationBehavior: Sendable { let n: Int; public static let automatic = SceneRestorationBehavior(n: 0), disabled = SceneRestorationBehavior(n: 1) }
public struct WindowManagerRole: Sendable { let n: Int; public static let automatic = WindowManagerRole(n: 0), principal = WindowManagerRole(n: 1), associated = WindowManagerRole(n: 2) }
public struct ToolbarLabelStyle: Equatable, Sendable {
  let n: Int
  public static var automatic: ToolbarLabelStyle { .init(n: 0) }
  public static var titleAndIcon: ToolbarLabelStyle { .init(n: 1) }
  public static var titleOnly: ToolbarLabelStyle { .init(n: 2) }
  public static var iconOnly: ToolbarLabelStyle { .init(n: 3) }
}
extension Scene {
  nonisolated public func restorationBehavior(_ behavior: SceneRestorationBehavior) -> some Scene { self }
  nonisolated public func windowManagerRole(_ role: WindowManagerRole) -> some Scene { self }
  nonisolated public func windowToolbarLabelStyle(_ toolbarLabelStyle: Binding<ToolbarLabelStyle>) -> some Scene { self }
  nonisolated public func windowToolbarLabelStyle(fixed: ToolbarLabelStyle) -> some Scene { self }
  nonisolated public func persistentSystemOverlays(_ preferredVisibility: Visibility) -> some Scene { if preferredVisibility == .hidden { _apxGap("Scene.persistentSystemOverlays(.hidden)") }; return self }
}
extension PresentationSizing {
  public func fitted(horizontal: Bool, vertical: Bool) -> some PresentationSizing { _ApxFittedSizing(base: self, horizontal: horizontal, vertical: vertical) }
  public func sticky(horizontal: Bool = false, vertical: Bool = false) -> some PresentationSizing { _ApxStickySizing(base: self, horizontal: horizontal, vertical: vertical) }
}

// MARK: Pointers: nothing hovers

public struct AutomaticHoverEffect: CustomHoverEffect { public typealias Body = Never; public init() {} }
public struct LiftHoverEffect: CustomHoverEffect { public typealias Body = Never; public init() {} }
public struct EmptyHoverEffect: CustomHoverEffect { public typealias Body = Never; public init() {} }

// MARK: Scrolling

@frozen public struct AnyScrollTargetBehavior: ScrollTargetBehavior {               // LAYOUT: guess
  public var base: any ScrollTargetBehavior
  public init(_ base: some ScrollTargetBehavior) { self.base = base }
  public func updateTarget(_ target: inout ScrollTarget, context: TargetContext) { base.updateTarget(&target, context: context) }
  public func properties(context: PropertiesContext) -> Properties { base.properties(context: context) }
}
// MARK: Texts

public protocol TextVariantPreference {}
public struct FixedTextVariant: TextVariantPreference, Sendable {}
public struct SizeDependentTextVariant: TextVariantPreference, Sendable {}
extension TextVariantPreference where Self == FixedTextVariant { public static var fixed: FixedTextVariant { .init() } }
extension TextVariantPreference where Self == SizeDependentTextVariant { public static var sizeDependent: SizeDependentTextVariant { .init() } }
extension Text {
  /// The widest that fits. UNDOCUMENTED: which formats can be shorter, and how; here those of `_ApxNarrows`.
  @ViewBuilder public func textVariant<V: TextVariantPreference>(_ preference: V) -> some View {
    let all = V.self == SizeDependentTextVariant.self ? narrower : []
    if all.isEmpty { self } else { ViewThatFits(in: .horizontal) { ForEach(0...all.count, id: \.self) { $0 == 0 ? self : all[$0 - 1] } } }
  }
}

// MARK: Colors brighter than white: the screen has none

extension Color {
  /// Each stop is twice as bright. UNDOCUMENTED: that nothing is brighter than white is the limit of the pictures here.
  public func exposureAdjust(_ stops: Double) -> Color {
    let base = self
    return Color(UIColor { t in
      var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
      UIColor(base).resolvedColor(with: t).getRed(&r, green: &g, blue: &b, alpha: &a)
      let c = Color.Resolved(red: Float(r), green: Float(g), blue: Float(b)), f = Float(pow(2, stops))
      let n = Color.Resolved(colorSpace: .sRGBLinear, red: min(1, c.linearRed * f), green: min(1, c.linearGreen * f), blue: min(1, c.linearBlue * f))
      return UIColor(red: CGFloat(n.red), green: CGFloat(n.green), blue: CGFloat(n.blue), alpha: a)
    })
  }
  public func headroom(_ headroom: Double?) -> Color { self }
  @frozen public struct ResolvedHDR: Hashable, Codable, Sendable {                            // LAYOUT: guess
    @usableFromInline var color: Color.Resolved
    public var headroom: Float?
    public init(_ color: Color.Resolved, headroom: Float? = nil) { self.color = color; self.headroom = headroom }
    public var red: Float { get { color.red } set { color.red = newValue } }
    public var green: Float { get { color.green } set { color.green = newValue } }
    public var blue: Float { get { color.blue } set { color.blue = newValue } }
    public var linearRed: Float { get { color.linearRed } set { color.linearRed = newValue } }
    public var linearGreen: Float { get { color.linearGreen } set { color.linearGreen = newValue } }
    public var linearBlue: Float { get { color.linearBlue } set { color.linearBlue = newValue } }
    public var opacity: Float { get { color.opacity } set { color.opacity = newValue } }
  }
  public func resolveHDR(in environment: EnvironmentValues) -> ResolvedHDR { ResolvedHDR(resolve(in: environment)) }
}

// MARK: Previews: only Xcode shows them

public struct PreviewModifierContent: View { public typealias Body = Never }
@MainActor public protocol PreviewModifier {
  associatedtype Body: View
  associatedtype Context = Void
  static func makeSharedContext() async throws -> Context
  @ViewBuilder func body(content: Content, context: Context) -> Body
  typealias Content = PreviewModifierContent
}
extension PreviewModifier where Context == Void { public static func makeSharedContext() async throws {} }

// MARK: What is read aloud

public struct AccessibilityActionCategory: Equatable, Sendable {
  let name: String?
  public static let `default` = AccessibilityActionCategory(name: nil), edit = AccessibilityActionCategory(name: "edit")
  init(name: String?) { self.name = name }
  public init(_ nameResource: LocalizedStringResource) { name = nameResource.key }
  public init(_ nameKey: LocalizedStringKey) { name = nameKey.key }
  @_disfavoredOverload public init(_ name: some StringProtocol) { self.name = String(name) }
  public init(_ name: Text) { self.name = nil }
}
extension View {
  /// UIKit here has one list of actions, whatever their category.
  nonisolated public func accessibilityActions<Content: View>(category: AccessibilityActionCategory, @ViewBuilder _ content: () -> Content) -> some View { accessibilityActions(content) }
  /// Nobody reads the screen aloud here, so nothing asks for these: the words after a scroll, and where a reader drags from and to.
  @_disfavoredOverload nonisolated public func accessibilityScrollStatus(_ status: LocalizedStringResource, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(status) }
  nonisolated public func accessibilityScrollStatus(_ status: LocalizedStringKey, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(status) }
  nonisolated public func accessibilityScrollStatus(_ status: Text, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(status) }
  @_disfavoredOverload nonisolated public func accessibilityScrollStatus<S: StringProtocol>(_ status: S, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(status) }
  @_disfavoredOverload nonisolated public func accessibilityDragPoint(_ point: UnitPoint, description: LocalizedStringResource, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(point) }
  nonisolated public func accessibilityDragPoint(_ point: UnitPoint, description: LocalizedStringKey, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(point) }
  nonisolated public func accessibilityDragPoint(_ point: UnitPoint, description: Text, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(point) }
  @_disfavoredOverload nonisolated public func accessibilityDragPoint<S: StringProtocol>(_ point: UnitPoint, description: S, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(point) }
  @_disfavoredOverload nonisolated public func accessibilityDropPoint(_ point: UnitPoint, description: LocalizedStringResource, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(point) }
  nonisolated public func accessibilityDropPoint(_ point: UnitPoint, description: LocalizedStringKey, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(point) }
  nonisolated public func accessibilityDropPoint(_ point: UnitPoint, description: Text, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(point) }
  @_disfavoredOverload nonisolated public func accessibilityDropPoint<S: StringProtocol>(_ point: UnitPoint, description: S, isEnabled: Bool = true) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { accessibility(point) }
  @available(iOS 26, *) nonisolated public func accessibilityDefaultFocus<Value: Hashable>(_ binding: AccessibilityFocusState<Value>.Binding, _ value: Value) -> some View { modifier(_ApxReaderDefault(binding: binding, value: value)) }
  /// As it is: an attachment with nothing in it.
  nonisolated private func accessibility(_ unread: Any) -> ModifiedContent<Self, AccessibilityAttachmentModifier> { modifier(AccessibilityAttachmentModifier()) }
}
extension EnvironmentValues {
  private enum Fades {}
  public var accessibilityPrefersCrossFadeTransitions: Bool { get { self[_ApxKey(Fades.self, false)] } set { self[_ApxKey(Fades.self, false)] = newValue } }
  public var accessibilityReduceHighlightingEffects: Bool { false }
}

/// Several things as one, without a word of what they are for.
@frozen public struct TupleContent<each Content> {
  public var content: (repeat each Content)
  @inlinable public init(_ content: (repeat each Content)) { self.content = content }
}
extension TupleContent: View where repeat each Content: View {
  public typealias Body = Never
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { TupleView<(repeat each Content)>._apxNode(TupleView(v.content), old, cx) }
}
extension TupleContent: ToolbarContent where repeat each Content: ToolbarContent {
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { _apxToolbarParts(s.content, old, cx) }
}
extension TupleContent: CustomizableToolbarContent where repeat each Content: CustomizableToolbarContent {}
