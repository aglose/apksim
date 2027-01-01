// The types of SwiftUI by hand: what the documentation says of their parameters, conformances and cases, and whether their layout is a part of
// the interface. What is implemented moves out of here, into the folder of its owner.
//
// `@frozen` is a type whose metadata apps import directly (`...VN`), or which imported functions return while no app that calls them imports
// its metadata: such an app knows the size. A type with an accessor (`...VMa`) or with cases by name (`...WC`) is not, and its fields are ours.
// The names do not tell about a generic type; those that apps build by inlined code are taken for frozen.
// The fields of frozen types are those of the public initializer in its order: a guess, marked `// LAYOUT: guess`, until LayoutProbe has run
// (../../fixtures/LayoutProbe). References in them are to Swift classes, since apps copy them with swift_retain.
//
// A stand-in is one that has no fields. A view of such a type is a gap when it comes on the screen: its body is `Never` and no `_apxNode` is here.
import Combine
import CoreData
import CoreGraphics
import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

// MARK: How a stand-in says what it is

/// A value of the kind `ToolbarPlacement.bottomBar` or `PresentationDetent.height(11)`: its name and what it was given. Who draws or lays out
/// asks for these; a name that he does not know he reports as a gap.
public struct _ApxToken: Hashable {
    public var name: String
    public var arguments: [Any]
    init(_ name: String, _ arguments: Any...) { self.name = name; self.arguments = arguments }
    public static func == (a: _ApxToken, b: _ApxToken) -> Bool {
        a.name == b.name && a.arguments.count == b.arguments.count && zip(a.arguments, b.arguments).allSatisfy {
            guard let x = $0 as? AnyHashable, let y = $1 as? AnyHashable else { return false }
            return x == y
        }
    }
    public func hash(into h: inout Hasher) { h.combine(name) }
}

/// A public type that is nothing but such a value.
/// Only some of them can be compared, and are then declared so: Xcode refuses `==` for the others.
public protocol _ApxTokened: Sendable {
    var _apx: _ApxToken { get }
    init(_apx: _ApxToken)
}

/// Where no value can be made up.
func _apxStop(_ what: String) -> Never {
    _apxGap(what)
    fatalError("\(what) is not implemented, and has to give a value")
}

// MARK: Builders

@resultBuilder public struct ToolbarContentBuilder {
    @inlinable public static func buildExpression<Content: ToolbarContent>(_ content: Content) -> Content { content }
}
@resultBuilder public struct CommandsBuilder {
    @inlinable public static func buildExpression<Content: Commands>(_ content: Content) -> Content { content }
    @inlinable public static func buildBlock<Content: Commands>(_ content: Content) -> Content { content }
}
@resultBuilder public struct WidgetBundleBuilder {
    public static func buildBlock() -> some Widget { _ApxNoWidget() }
    @inlinable public static func buildExpression<Content: Widget>(_ content: Content) -> Content { content }
}

// MARK: Structure (1)

/// Nothing makes one: no widget is shown here.
@frozen public struct LimitedAvailabilityConfiguration: WidgetConfiguration { public typealias Body = Never; public var body: Never { fatalError("\(Self.self) has no body") } }

// MARK: State (1)

public class AnyLocationBase { init() {} }
/// The class that apps name for what a binding refers to.
public class AnyLocation<Value>: AnyLocationBase {}
extension State where Value: ExpressibleByNilLiteral {  }
@usableFromInline final class _ApxTransaction { var animation: Animation?, disablesAnimations = false, isContinuous = false; init() {} }

// MARK: Modifiers

// MARK: Layout (2)

public struct _SizeFittingRoot: _VariadicView_ViewRoot { public typealias Body = Never; var axes: Axis.Set = [] }
/// Asked by a `GeometryProxy`: who makes one knows where it is.
open class _ApxGeometry { public init() {}; open var size: CGSize { .zero }; open var safeAreaInsets: EdgeInsets { EdgeInsets() }; open func frame(in space: CoordinateSpace) -> CGRect { CGRect(origin: .zero, size: size) } }
public struct ReservedRegion {
    public let id: ID, kind: Kind, frame: CGRect, margins: EdgeInsets, isActive: Bool
    public struct Kind: _ApxTokened, Hashable { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
    @frozen public struct QueryOptions: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static var includeInactive: QueryOptions { QueryOptions(rawValue: 1) } }
}

// MARK: Geometry

@frozen public struct Angle: Hashable, Comparable, Codable, Animatable, Sendable {  // LAYOUT: probed
    public var radians: Double
    @inlinable public var degrees: Double { get { radians * 180 / .pi } set { radians = newValue * .pi / 180 } }
    @inlinable public init() { radians = 0 }
    @inlinable public init(radians: Double) { self.radians = radians }
    @inlinable public init(degrees: Double) { self.radians = degrees * .pi / 180 }
    @inlinable public static func radians(_ radians: Double) -> Angle { Angle(radians: radians) }
    @inlinable public static func degrees(_ degrees: Double) -> Angle { Angle(degrees: degrees) }
    public static let zero = Angle()
    @inlinable public static func < (a: Angle, b: Angle) -> Bool { a.radians < b.radians }
}
public enum LayoutDirectionBehavior: Hashable, Sendable {
    case fixed, mirrors(in: LayoutDirection)
    public static var mirrors: LayoutDirectionBehavior { .mirrors(in: .rightToLeft) }
}
public enum UserInterfaceSizeClass: Hashable, Sendable { case compact, regular }
public enum DynamicTypeSize: Hashable, Comparable, CaseIterable, Sendable {
    case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge, accessibility1, accessibility2, accessibility3, accessibility4, accessibility5
    public var isAccessibilitySize: Bool { self >= .accessibility1 }
}
public enum ControlSize: Hashable, Comparable, CaseIterable, Sendable { case mini, small, regular, large, extraLarge }
@frozen public struct ProjectionTransform: Equatable { public var m11: CGFloat = 1, m12: CGFloat = 0, m13: CGFloat = 0, m21: CGFloat = 0, m22: CGFloat = 1, m23: CGFloat = 0, m31: CGFloat = 0, m32: CGFloat = 0, m33: CGFloat = 1; @inlinable public init() {} }  // LAYOUT: probed
@frozen public struct EventModifiers: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let capsLock = EventModifiers(rawValue: 1), shift = EventModifiers(rawValue: 2), control = EventModifiers(rawValue: 4), option = EventModifiers(rawValue: 8), command = EventModifiers(rawValue: 16), numericPad = EventModifiers(rawValue: 32), all = EventModifiers(rawValue: 63) }

// MARK: Text and pictures (3)

/// What a `Text` that is not a plain string holds, and each of its modifiers.
open class _ApxText { init() {} }
open class _ApxImage { init() {} }
/// What a font was asked for: `Font.title.weight(.bold)` is "weight" of (.bold, title's).
@usableFromInline final class _ApxFont { let token: _ApxToken; init(_ t: _ApxToken) { token = t } }
public struct SymbolColorRenderingMode: _ApxTokened, Equatable { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }

// MARK: Colors, styles, shapes (3)

/// What a color was asked for. A Swift object, as apps copy a `Color` with swift_retain; Draw/ makes the `UIColor` from it.
@usableFromInline final class _ApxColor { let token: _ApxToken; init(_ t: _ApxToken) { token = t } }
/// Until Draw/ has their outlines.
extension Shape { public func path(in rect: CGRect) -> Path { _apxGap("the outline of \(Self.self)"); return Path() } }
extension InsettableShape where InsetShape == Self { public func inset(by amount: CGFloat) -> Self { _apxGap("\(Self.self).inset(by:)"); return self } }
public struct GlassEffectTransition: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }

// MARK: Controls (4)

// MARK: Styles that come with it

public struct _ApxStyled: View { public typealias Body = Never; let style: String }
extension PrimitiveButtonStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension ToggleStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension LabelStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension ProgressViewStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension GaugeStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension MenuStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension GroupBoxStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension ControlGroupStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension FormStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension DatePickerStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension LabeledContentStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension DisclosureGroupStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
extension NavigationSplitViewStyle where Body == _ApxStyled { public func makeBody(configuration: Configuration) -> _ApxStyled { _ApxStyled(style: "\(Self.self)") } }
public struct HighlightHoverEffect: CustomHoverEffect { public typealias Body = Never; public init() {} }

// MARK: Lists and scrolling (5)

public struct PreferredColorSchemeKey: PreferenceKey { public static var defaultValue: ColorScheme? { nil }; public static func reduce(value: inout ColorScheme?, nextValue: () -> ColorScheme?) { value = value ?? nextValue() } }

// MARK: Navigation and what comes over the screen (6)

public enum TabViewBottomAccessoryPlacement: Hashable { case inline, expanded }
extension Group: Scene where Content: Scene {}
extension Group: Commands where Content: Commands {}
extension Optional: Commands where Wrapped: Commands {}
@usableFromInline final class _ApxResult { let url: URL; init(_ u: URL) { url = u } }

// MARK: Motion, gestures, accessibility (7)

@usableFromInline final class _ApxAnimation { let token: _ApxToken; init(_ t: _ApxToken) { token = t } }
@usableFromInline final class _ApxTransition { let token: _ApxToken; init(_ t: _ApxToken) { token = t } }

// MARK: App, scenes, bridges (1)

public struct CommandGroup<Content: View>: Commands { public typealias Body = Never; var content: Content }
public struct CommandMenu<Content: View>: Commands { public typealias Body = Never; var content: Content }
public struct EmptyCommands: Commands { public typealias Body = Never; public init() {} }
public struct TupleCommandContent<T>: Commands { public typealias Body = Never; public var value: T; public init(_ value: T) { self.value = value } }
public struct CommandGroupPlacement: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
@frozen public struct EmptyWidgetConfiguration: WidgetConfiguration { public typealias Body = Never; public var body: Never { fatalError() }; @inlinable public init() {} }
@frozen public struct LimitedAvailabilityWidget: Widget { public typealias Body = EmptyWidgetConfiguration; @usableFromInline final class Storage {}; @usableFromInline var storage: Storage; public init() { storage = Storage() }; public var body: EmptyWidgetConfiguration { EmptyWidgetConfiguration() } }  // LAYOUT: guess
public struct TupleWidget<T>: Widget { public typealias Body = EmptyWidgetConfiguration; var value: T?; public init() { value = nil }; public init(_ value: T) { self.value = value }; public var body: EmptyWidgetConfiguration { EmptyWidgetConfiguration() } }
public struct _ControlWidgetAdaptor<C: ControlWidget>: Widget { public typealias Body = EmptyWidgetConfiguration; public init() {}; public init(_ content: C) {}; public var body: EmptyWidgetConfiguration { EmptyWidgetConfiguration() } }
public enum Log {}

// MARK: Initializers that keep what they are given where the names alone do not say how

extension Path {
    /// UNDOCUMENTED: both styles of corner are arcs here.
}
struct _ApxNoWidget: Widget { init() {}; var body: some WidgetConfiguration { EmptyWidgetConfiguration() } }
// MARK: Inside types that are elsewhere

\n