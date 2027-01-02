// The protocols of SwiftUI. An app's type conforms to them, and its witness table names each requirement: those that the documentation shows,
// and those that only the names in apps' binaries tell of (`_makeView`, `_valuesEqual`). The latter are here with their signature and a default
// and are never called: this SwiftUI asks a view through requirements of its own, `_apx...`, which stand behind `#if !APX_CLIENT` since Xcode's
// module does not have them.
//
// An app's conformance has functions for what the app wrote. For any other requirement the runtime takes the default from the extension of that
// very protocol, never one from a constrained extension or a refining protocol. So each `_apx` requirement has one default, unconditional.
// The defaults of `_apxNode` and the like are in Core/ and in the folders of their owners.
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: What only the names tell of. Public, without anything that can be known about them.

public struct _CommandsInputs { var a = 0 }
public struct _CommandsOutputs { var a = 0 }
public struct _ResolvedCommands { var a = 0 }
public struct _ToolbarInputs { var a = 0 }
public struct _ToolbarOutputs { var a = 0 }
public struct _ToolbarItemList { var a = 0 }

/// In a requirement of Apple's that nothing here calls.
func _apxHidden(_ what: String) -> Never { fatalError("\(what) is a part of Apple's SwiftUI that this one does without") }

// MARK: Views

// MARK: Values that go down, up and sideways

extension EnvironmentKey where Value: Equatable {
    public static func _valuesEqual(_ a: Value, _ b: Value) -> Bool { a == b }
}

extension PreferenceKey where Value: Equatable {
}

extension PreferenceKey where Value: ExpressibleByNilLiteral {
}

// MARK: Animation

extension Animatable where AnimatableData == EmptyAnimatableData {
    public static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs) {}
}

extension Animatable where Self: VectorArithmetic {
}

// MARK: Layout

// MARK: Drawing

/// Works from what a style of the app has, `resolve(in:)`. DESIGN.md, 7.3.

// MARK: Styles. A style of an app has a body; the built-in ones say which they are, and the control asks.

public protocol FormStyle {
    associatedtype Body: View
    @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
    typealias Configuration = FormStyleConfiguration
}
public protocol HoverEffectContent {}
public protocol CustomHoverEffect {
    associatedtype Body: CustomHoverEffect
}
extension Never: CustomHoverEffect {}

// MARK: Apps, scenes, bars

public protocol Commands {
    associatedtype Body: Commands
    @CommandsBuilder @MainActor(unsafe) var body: Body { get }
    static func _makeCommands(content: _GraphValue<Self>, inputs: _CommandsInputs) -> _CommandsOutputs
    func _resolve(into resolved: inout _ResolvedCommands)
}
extension Commands {
    public static func _makeCommands(content: _GraphValue<Self>, inputs: _CommandsInputs) -> _CommandsOutputs { _apxHidden("Commands._makeCommands") }
    public func _resolve(into resolved: inout _ResolvedCommands) {}
}
extension Commands where Body == Never {
    public var body: Never { fatalError("\(Self.self) has no body") }
}
extension Never: Commands {}

public protocol Widget {
    associatedtype Body: WidgetConfiguration
    @MainActor(unsafe) var body: Body { get }
    @MainActor(unsafe) init()
}
public protocol WidgetConfiguration {
    associatedtype Body: WidgetConfiguration
    @MainActor(unsafe) var body: Body { get }
}
extension Never: WidgetConfiguration {}
public protocol WidgetBundle {
    associatedtype Body: Widget
    @WidgetBundleBuilder @MainActor(unsafe) var body: Body { get }
    @MainActor(unsafe) init()
}
public protocol ControlWidget {
    associatedtype Body: ControlWidgetConfiguration
    @MainActor(unsafe) var body: Body { get }
    @MainActor(unsafe) init()
}
public protocol ControlWidgetConfiguration {
    associatedtype Body: ControlWidgetConfiguration
    @MainActor(unsafe) var body: Body { get }
}
extension Never: ControlWidgetConfiguration {}
public protocol ControlWidgetTemplate {
    associatedtype Body: ControlWidgetTemplate
    @MainActor(unsafe) var body: Body { get }
}
extension Never: ControlWidgetTemplate {}

// MARK: UIKit in SwiftUI

\n