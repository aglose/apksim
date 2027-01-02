// What the documentation has and no name of swiftui-names.txt shows: functions that Xcode copies into the apps, or that few apps use. An app
// that is compiled here may call them. By hand; what somebody implements goes from here (surface.py prune). Where the documentation says
// which modifier or type a function makes, it makes that one, so that these work as soon as the type does; the others report a gap.
import Combine
import CoreTransferable
import CoreData
import CoreGraphics
import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

// MARK: Structure

extension View {
    /// Which of several scenes an event goes to: here there is one.
    nonisolated public func handlesExternalEvents(preferring: Set<String>, allowing: Set<String>) -> some View { self }
}
// MARK: Layout

// MARK: Drawing

extension Shape {
    nonisolated public func stroke<S: ShapeStyle>(_ content: S, style: StrokeStyle, antialiased: Bool) -> some View { stroke(style: style).fill(content, style: FillStyle(antialiased: antialiased)) }
    nonisolated public func stroke<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1, antialiased: Bool) -> some View { stroke(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased) }
}
extension Shape where Self == RoundedRectangle {
    @inlinable public static func rect(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) -> RoundedRectangle { RoundedRectangle(cornerSize: cornerSize, style: style) }
    @inlinable public static func rect(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) -> RoundedRectangle { RoundedRectangle(cornerRadius: cornerRadius, style: style) }
}
extension Shape where Self == UnevenRoundedRectangle {
    @inlinable public static func rect(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0, style: RoundedCornerStyle = .continuous) -> UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: topLeadingRadius, bottomLeadingRadius: bottomLeadingRadius, bottomTrailingRadius: bottomTrailingRadius, topTrailingRadius: topTrailingRadius, style: style)
    }
}
extension Shape where Self == Capsule { @inlinable public static func capsule(style: RoundedCornerStyle) -> Capsule { Capsule(style: style) } }
extension ShapeStyle where Self == LinearGradient {
    @inlinable public static func linearGradient(_ gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient { LinearGradient(gradient: gradient, startPoint: startPoint, endPoint: endPoint) }
    @inlinable public static func linearGradient(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient { LinearGradient(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint) }
    @inlinable public static func linearGradient(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient { LinearGradient(gradient: Gradient(stops: stops), startPoint: startPoint, endPoint: endPoint) }
}
extension ShapeStyle where Self == RadialGradient {
    @inlinable public static func radialGradient(_ gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) -> RadialGradient { RadialGradient(gradient: gradient, center: center, startRadius: startRadius, endRadius: endRadius) }
    @inlinable public static func radialGradient(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) -> RadialGradient { RadialGradient(gradient: Gradient(colors: colors), center: center, startRadius: startRadius, endRadius: endRadius) }
    @inlinable public static func radialGradient(stops: [Gradient.Stop], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) -> RadialGradient { RadialGradient(gradient: Gradient(stops: stops), center: center, startRadius: startRadius, endRadius: endRadius) }
}
extension ShapeStyle where Self == AngularGradient {
    @inlinable public static func angularGradient(_ gradient: Gradient, center: UnitPoint, startAngle: Angle, endAngle: Angle) -> AngularGradient { AngularGradient(gradient: gradient, center: center, startAngle: startAngle, endAngle: endAngle) }
    @inlinable public static func angularGradient(colors: [Color], center: UnitPoint, startAngle: Angle, endAngle: Angle) -> AngularGradient { AngularGradient(gradient: Gradient(colors: colors), center: center, startAngle: startAngle, endAngle: endAngle) }
    @inlinable public static func angularGradient(stops: [Gradient.Stop], center: UnitPoint, startAngle: Angle, endAngle: Angle) -> AngularGradient { AngularGradient(gradient: Gradient(stops: stops), center: center, startAngle: startAngle, endAngle: endAngle) }
}
extension ShapeStyle where Self == AngularGradient {
    @inlinable public static func conicGradient(_ gradient: Gradient, center: UnitPoint, angle: Angle = .zero) -> AngularGradient { AngularGradient(gradient: gradient, center: center, startAngle: angle, endAngle: .radians(angle.radians + 2 * .pi)) }
    @inlinable public static func conicGradient(colors: [Color], center: UnitPoint, angle: Angle = .zero) -> AngularGradient { AngularGradient(gradient: Gradient(colors: colors), center: center, startAngle: angle, endAngle: .radians(angle.radians + 2 * .pi)) }
    @inlinable public static func conicGradient(stops: [Gradient.Stop], center: UnitPoint, angle: Angle = .zero) -> AngularGradient { AngularGradient(gradient: Gradient(stops: stops), center: center, startAngle: angle, endAngle: .radians(angle.radians + 2 * .pi)) }
}
extension ShapeStyle where Self == EllipticalGradient {
    @inlinable public static func ellipticalGradient(_ gradient: Gradient, center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) -> EllipticalGradient { EllipticalGradient(gradient: gradient, center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction) }
    @inlinable public static func ellipticalGradient(colors: [Color], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) -> EllipticalGradient { EllipticalGradient(gradient: Gradient(colors: colors), center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction) }
    @inlinable public static func ellipticalGradient(stops: [Gradient.Stop], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) -> EllipticalGradient { EllipticalGradient(gradient: Gradient(stops: stops), center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction) }
}
extension Path {
    /// Clockwise as on a screen whose y goes up, which is how the documentation of UIKit and that of this one differ.
}
extension ProjectionTransform {
    public init(_ m: CGAffineTransform) { self.init(); m11 = m.a; m12 = m.b; m21 = m.c; m22 = m.d; m31 = m.tx; m32 = m.ty }
    public var isIdentity: Bool { m11 == 1 && m12 == 0 && m13 == 0 && m21 == 0 && m22 == 1 && m23 == 0 && m31 == 0 && m32 == 0 && m33 == 1 }
    public var isAffine: Bool { m13 == 0 && m23 == 0 && m33 == 1 }
}

// MARK: Controls

extension Stepper {
    nonisolated public init<V: Strideable>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Label) { self.init(value: value, in: bounds, step: step, onEditingChanged: { _ in }, label: label) }
}
// The order of the arguments that apps name; where a condition stands, on the extension or on the function, is part of the name.
extension LabeledContent where Label: View, Content: View {
}
extension LabeledContent where Label == Text, Content: View {
}
extension ProgressView where CurrentValueLabel == EmptyView, Label: View {
}
extension Gauge where CurrentValueLabel == EmptyView, BoundsLabel == EmptyView, MarkedValueLabels == EmptyView {
    nonisolated public init<V: BinaryFloatingPoint>(value: V, @ViewBuilder label: () -> Label) { self.init(value: value, in: 0...1, label: label) }
}

// MARK: Lists and scrolling

// MARK: Navigation and presentation

extension TabViewStyle where Self == PageTabViewStyle { @inlinable public static func page(indexDisplayMode: PageTabViewStyle.IndexDisplayMode) -> PageTabViewStyle { PageTabViewStyle(indexDisplayMode: indexDisplayMode) } }
extension IndexViewStyle where Self == PageIndexViewStyle { @inlinable public static func page(backgroundDisplayMode: PageIndexViewStyle.BackgroundDisplayMode) -> PageIndexViewStyle { PageIndexViewStyle(backgroundDisplayMode: backgroundDisplayMode) } }

// MARK: Motion, gestures, accessibility

// MARK: Previews, which nothing shows here

public enum PreviewLayout { case device, sizeThatFits, fixed(width: CGFloat, height: CGFloat) }
extension View { nonisolated public func previewLayout(_ value: PreviewLayout) -> some View { self } }

// MARK: What is accepted and has no effect here

extension View {
    // Documented: what follows is for the Mac, and does nothing on an iPhone.
    nonisolated public func dialogIcon(_ icon: Image?) -> some View { self }
    nonisolated public func dialogSuppressionToggle(isSuppressed: Binding<Bool>) -> some View { self }
    nonisolated public func dialogSuppressionToggle(_ titleKey: LocalizedStringKey, isSuppressed: Binding<Bool>) -> some View { self }
    nonisolated public func dialogSuppressionToggle(_ label: Text, isSuppressed: Binding<Bool>) -> some View { self }
    @_disfavoredOverload nonisolated public func dialogSuppressionToggle<S: StringProtocol>(_ title: S, isSuppressed: Binding<Bool>) -> some View { self }
    nonisolated public func fileDialogMessage(_ message: Text?) -> some View { self }
    nonisolated public func fileDialogMessage(_ messageKey: LocalizedStringKey) -> some View { self }
    nonisolated public func fileDialogConfirmationLabel(_ label: Text?) -> some View { self }
    nonisolated public func fileDialogConfirmationLabel(_ titleKey: LocalizedStringKey) -> some View { self }
    nonisolated public func fileDialogBrowserOptions(_ options: FileDialogBrowserOptions) -> some View { self }
    nonisolated public func fileDialogCustomizationID(_ id: String) -> some View { self }
    /// For the measurements that Apple gives to developers.
    nonisolated public func interactionActivityTrackingTag(_ tag: String) -> some View { self }
    /// A list chooses no row by its first letters here.
    nonisolated public func typeSelectEquivalent(_ text: Text?) -> some View { self }
    nonisolated public func typeSelectEquivalent(_ stringKey: LocalizedStringKey) -> some View { self }
    @_disfavoredOverload nonisolated public func typeSelectEquivalent<S: StringProtocol>(_ string: S) -> some View { self }
    /// Nothing speaks the text.
    nonisolated public func speechAlwaysIncludesPunctuation(_ value: Bool = true) -> some View { self }
    nonisolated public func speechSpellsOutCharacters(_ value: Bool = true) -> some View { self }
    nonisolated public func speechAdjustedPitch(_ value: Double) -> some View { self }
    nonisolated public func speechAnnouncementsQueued(_ value: Bool = true) -> some View { self }
}
extension Text {
    nonisolated public func speechAlwaysIncludesPunctuation(_ value: Bool = true) -> Text { self }
    nonisolated public func speechSpellsOutCharacters(_ value: Bool = true) -> Text { self }
    nonisolated public func speechAdjustedPitch(_ value: Double) -> Text { self }
    nonisolated public func speechAnnouncementsQueued(_ value: Bool = true) -> Text { self }
}
public struct FileDialogBrowserOptions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let enumeratePackages = FileDialogBrowserOptions(rawValue: 1), includeHiddenFiles = FileDialogBrowserOptions(rawValue: 2), displayFileExtensions = FileDialogBrowserOptions(rawValue: 4)
}
