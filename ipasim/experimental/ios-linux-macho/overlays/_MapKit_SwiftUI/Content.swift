// What is on a map: markers, views, lines and areas, and how an app's own content is made of them.
import CoreLocation
import Foundation
@_exported import MapKit
import SwiftUI
import UIKit

@_silgen_name("apx_gap") private func apxGap(_ what: UnsafePointer<CChar>)
func gap(_ what: String) { apxGap("Map: " + what) }

/// One thing on the map, with what the modifiers around it said. The nearest one to it counts, as for views.
struct Item {
    enum Kind { case place(CLLocationCoordinate2D, UnitPoint), overlay(any MKOverlay), user }
    var kind: Kind
    var view: ((Color?) -> AnyView)?, title: AnyView?
    var fill: Color?, stroke: Color?, width: CGFloat?, dash: [CGFloat]?, tint: Color?, tag: AnyHashable?, level: MKOverlayLevel?, titles: Visibility?

    func over(_ change: (inout Item) -> Void) -> Item { var i = self; change(&i); return i }
}

@MainActor @preconcurrency public protocol MapContent {
    associatedtype Body: MapContent
    @MapContentBuilder @MainActor @preconcurrency var body: Self.Body { get }
}
extension Never: MapContent {}
/// Content of ours, which knows its items.
@MainActor protocol Placed { var items: [Item] { get } }
@MainActor func items<C: MapContent>(of c: C) -> [Item] {
    if let p = c as? any Placed { return p.items }
    if C.Body.self == Never.self { gap("content of the type \(C.self)"); return [] }
    return items(of: c.body)
}
func noBody() -> Never { fatalError("this map content has no body") }

public struct EmptyMapContent: MapContent, Placed { nonisolated public init() {}; public var body: Never { noBody() }; var items: [Item] { [] } }
@MainActor @frozen @preconcurrency public struct TupleMapContent<T>: MapContent {
    public var value: T
    @inlinable nonisolated init(_ value: T) { self.value = value }
    public var body: Never { noBody() }
}
extension TupleMapContent: Placed {
    var items: [Item] { Mirror(reflecting: value).children.flatMap { c -> [Item] in (c.value as? any MapContent).map { _MapKit_SwiftUI.items(of: $0) } ?? [] } }
}
public struct _ConditionalMapContent<TrueContent: MapContent, FalseContent: MapContent>: MapContent, Placed {
    let first: TrueContent?, second: FalseContent?
    public var body: Never { noBody() }
    var items: [Item] { (first.map { _MapKit_SwiftUI.items(of: $0) } ?? []) + (second.map { _MapKit_SwiftUI.items(of: $0) } ?? []) }
}
extension Optional: MapContent where Wrapped: MapContent { public var body: Never { noBody() } }
extension Optional: Placed where Wrapped: MapContent { var items: [Item] { map { _MapKit_SwiftUI.items(of: $0) } ?? [] } }
struct AnyMapContent: MapContent, Placed { let items: [Item]; init(_ i: [Item]) { items = i }; var body: Never { noBody() } }

@resultBuilder public struct MapContentBuilder {
    @MainActor public static func buildBlock() -> EmptyMapContent { EmptyMapContent() }
    @MainActor public static func buildExpression<Content: MapContent>(_ content: Content) -> Content { content }
    @MainActor public static func buildBlock<C: MapContent>(_ content: C) -> C { content }
    @_disfavoredOverload @MainActor public static func buildBlock<each Content: MapContent>(_ content: repeat each Content) -> TupleMapContent<(repeat each Content)> { TupleMapContent((repeat each content)) }
    @MainActor public static func buildIf<Content: MapContent>(_ content: Content?) -> Content? { content }
    @MainActor public static func buildEither<TrueContent: MapContent, FalseContent: MapContent>(first: TrueContent) -> _ConditionalMapContent<TrueContent, FalseContent> { .init(first: first, second: nil) }
    @MainActor public static func buildEither<TrueContent: MapContent, FalseContent: MapContent>(second: FalseContent) -> _ConditionalMapContent<TrueContent, FalseContent> { .init(first: nil, second: second) }
    @MainActor public static func buildLimitedAvailability(_ content: any MapContent) -> some MapContent { AnyMapContent(items(of: content)) }
}
public protocol DynamicMapContent: MapContent {
    associatedtype Data: Collection
    @MainActor @preconcurrency var data: Self.Data { get }
}
extension ForEach: MapContent where Content: MapContent {
    @MainActor public init(_ data: Data, id: KeyPath<Data.Element, ID>, @MapContentBuilder content: @escaping (Data.Element) -> Content) { self = .create(data, id: id, content: content) }
    @MainActor public init(_ data: Data, @MapContentBuilder content: @escaping (Data.Element) -> Content) where ID == Data.Element.ID, Data.Element: Identifiable { self = .create(data, content: content) }
    public var body: Never { noBody() }
}
extension Group: MapContent where Content: MapContent {
    @MainActor public init(@MapContentBuilder content: () -> Content) { self.init(_apx: content()) }
    public var body: Never { noBody() }
}
extension Group: Placed where Content: MapContent { var items: [Item] { _MapKit_SwiftUI.items(of: _apxContent) } }
extension ForEach: DynamicMapContent where Content: MapContent {}
extension ForEach: Placed where Content: MapContent { var items: [Item] { data.flatMap { _MapKit_SwiftUI.items(of: content($0)) } } }

// MARK: Places

/// UNDOCUMENTED: the balloon's size and glyph; a selected one is larger.
private struct Balloon: View {
    let glyph: AnyView?, tint: Color?
    var body: some View {
        ZStack {
            Circle().fill(tint ?? .red)
            if let glyph { glyph.foregroundStyle(.white).font(.system(size: 13)) } else { Circle().fill(.white).frame(width: 9, height: 9) }
        }
        .frame(width: 30, height: 30)
    }
}
public struct Marker<Label: View>: MapContent, Placed {
    let coordinate: CLLocationCoordinate2D, title: AnyView, glyph: AnyView?
    public var body: Never { noBody() }
    var items: [Item] { let g = glyph; return [Item(kind: .place(coordinate, .bottom), view: { AnyView(Balloon(glyph: g, tint: $0)) }, title: title)] }
    init(_ c: CLLocationCoordinate2D, _ t: some View, _ g: AnyView? = nil) { coordinate = c; title = AnyView(t); glyph = g }

    public init(coordinate: CLLocationCoordinate2D, @ViewBuilder label: () -> Label) { self.init(coordinate, label()) }
    public init(_ titleKey: LocalizedStringKey, coordinate: CLLocationCoordinate2D) where Label == Text { self.init(coordinate, Text(titleKey)) }
    @_disfavoredOverload public init(_ titleResource: LocalizedStringResource, coordinate: CLLocationCoordinate2D) where Label == Text { self.init(coordinate, Text(titleResource)) }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, coordinate: CLLocationCoordinate2D) where Label == Text { self.init(coordinate, Text(title)) }
    public init(_ titleKey: LocalizedStringKey, systemImage: String, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Image> { self.init(coordinate, Text(titleKey), AnyView(Image(systemName: systemImage))) }
    @_disfavoredOverload public init(_ titleResource: LocalizedStringResource, systemImage: String, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Image> { self.init(coordinate, Text(titleResource), AnyView(Image(systemName: systemImage))) }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Image> { self.init(coordinate, Text(title), AnyView(Image(systemName: systemImage))) }
    public init(_ titleKey: LocalizedStringKey, image: String, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Image> { self.init(coordinate, Text(titleKey), AnyView(Image(image))) }
    @_disfavoredOverload public init(_ titleResource: LocalizedStringResource, image: String, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Image> { self.init(coordinate, Text(titleResource), AnyView(Image(image))) }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Image> { self.init(coordinate, Text(title), AnyView(Image(image))) }
    public init(_ titleKey: LocalizedStringKey, monogram: Text, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Text> { self.init(coordinate, Text(titleKey), AnyView(monogram)) }
    @_disfavoredOverload public init(_ titleResource: LocalizedStringResource, monogram: Text, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Text> { self.init(coordinate, Text(titleResource), AnyView(monogram)) }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, monogram: Text, coordinate: CLLocationCoordinate2D) where Label == SwiftUI.Label<Text, Text> { self.init(coordinate, Text(title), AnyView(monogram)) }
    public init(item: MKMapItem) where Label == Text { self.init(item.placemark.coordinate, Text(item.name ?? "")) }
}
public struct Annotation<Label: View, Content: View>: MapContent, Placed {
    let coordinate: CLLocationCoordinate2D, anchor: UnitPoint, label: Label, content: Content
    public var body: Never { noBody() }
    var items: [Item] { let c = AnyView(content); return [Item(kind: .place(coordinate, anchor), view: { t in t.map { AnyView(c.tint($0)) } ?? c }, title: AnyView(label))] }

    public init(coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.coordinate = coordinate; self.anchor = anchor; self.content = content(); self.label = label() }
    public init(_ titleKey: LocalizedStringKey, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content) where Label == Text { self.init(coordinate: coordinate, anchor: anchor, content: content) { Text(titleKey) } }
    @_disfavoredOverload public init(_ titleResource: LocalizedStringResource, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content) where Label == Text { self.init(coordinate: coordinate, anchor: anchor, content: content) { Text(titleResource) } }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, coordinate: CLLocationCoordinate2D, anchor: UnitPoint = .center, @ViewBuilder content: () -> Content) where Label == Text { self.init(coordinate: coordinate, anchor: anchor, content: content) { Text(title) } }
}
public struct UserLocation { public let heading: CLHeading?, location: CLLocation? }
public struct DefaultUserAnnotationContent: View { public var body: some View { EmptyView() } }
public struct UserAnnotation<Content: View>: MapContent, Placed {
    let isOwn: Bool
    public var body: Never { noBody() }
    var items: [Item] { if isOwn { gap("a view of the app's own for the user's place") }; return [Item(kind: .user)] }
    public init() where Content == DefaultUserAnnotationContent { isOwn = false }
    public init(anchor: UnitPoint = .center) where Content == EmptyView { isOwn = false }
    public init(anchor: UnitPoint = .center, @ViewBuilder content: @escaping () -> Content) { isOwn = true }
    public init(anchor: UnitPoint = .center, @ViewBuilder content: @escaping (UserLocation) -> Content) { isOwn = true }
}

// MARK: Lines and areas

public struct MapCircle: MapContent, Placed {
    let circle: MKCircle
    public var body: Never { noBody() }
    var items: [Item] { [Item(kind: .overlay(circle))] }
    public init(_ circle: MKCircle) { self.circle = circle }
    public init(center coordinate: CLLocationCoordinate2D, radius: CLLocationDistance) { circle = MKCircle(center: coordinate, radius: radius) }
}
public struct MapPolygon: MapContent, Placed {
    let polygon: MKPolygon
    public var body: Never { noBody() }
    var items: [Item] { [Item(kind: .overlay(polygon))] }
    public init(_ polygon: MKPolygon) { self.polygon = polygon }
    public init(coordinates: [CLLocationCoordinate2D]) { polygon = MKPolygon(coordinates: coordinates, count: coordinates.count) }
    public init(points: [MKMapPoint]) { polygon = MKPolygon(points: points, count: points.count) }
}
public struct MapPolyline: MapContent, Placed {
    public struct ContourStyle: Sendable {
        let isGeodesic: Bool
        public static var straight: Self { Self(isGeodesic: false) }
        public static var geodesic: Self { Self(isGeodesic: true) }
    }
    let line: MKPolyline
    public var body: Never { noBody() }
    var items: [Item] { [Item(kind: .overlay(line))] }
    public init(_ polyline: MKPolyline) { line = polyline }
    public init(coordinates: [CLLocationCoordinate2D], contourStyle: ContourStyle = .straight) { if contourStyle.isGeodesic { gap("geodesic lines") }; line = MKPolyline(coordinates: coordinates, count: coordinates.count) }
    public init(points: [MKMapPoint], contourStyle: ContourStyle = .straight) { if contourStyle.isGeodesic { gap("geodesic lines") }; line = MKPolyline(points: points, count: points.count) }
}

@MainActor private func color(_ s: some ShapeStyle, _ what: String) -> Color? { if let c = s as? Color { return c }; gap("\(what) of the style \(type(of: s))"); return nil }
extension MapContent {
    private func changed(_ f: (inout Item) -> Void) -> AnyMapContent { AnyMapContent(items(of: self).map { $0.over(f) }) }
    @MainActor @preconcurrency public func tag<V: Hashable>(_ tag: V) -> some MapContent { changed { $0.tag = $0.tag ?? AnyHashable(tag) } }
    @MainActor @preconcurrency public func tint<S: ShapeStyle>(_ tint: S) -> some MapContent { let c = color(tint, "tint"); return changed { $0.tint = $0.tint ?? c } }
    @MainActor @preconcurrency public func foregroundStyle(_ content: some ShapeStyle) -> some MapContent { let c = color(content, "foregroundStyle"); return changed { $0.fill = $0.fill ?? c } }
    @MainActor @preconcurrency public func stroke(_ content: some ShapeStyle, lineWidth: CGFloat = 1) -> some MapContent { let c = color(content, "stroke"); return changed { $0.stroke = $0.stroke ?? c; $0.width = $0.width ?? lineWidth } }
    @MainActor @preconcurrency public func stroke(_ content: some ShapeStyle, style: StrokeStyle) -> some MapContent { let c = color(content, "stroke"); return changed { $0.stroke = $0.stroke ?? c; $0.width = $0.width ?? style.lineWidth; $0.dash = $0.dash ?? style.dash } }
    @MainActor @preconcurrency public func stroke(lineWidth: CGFloat = 1) -> some MapContent { changed { $0.width = $0.width ?? lineWidth } }
    @MainActor @preconcurrency public func strokeStyle(style: StrokeStyle) -> some MapContent { changed { $0.width = $0.width ?? style.lineWidth; $0.dash = $0.dash ?? style.dash } }
    @MainActor @preconcurrency public func mapOverlayLevel(level: MKOverlayLevel) -> some MapContent { changed { $0.level = $0.level ?? level } }
    @MainActor @preconcurrency public func annotationTitles(_ visibility: Visibility) -> some MapContent { changed { $0.titles = $0.titles ?? visibility } }
    /// Nothing here has a subtitle.
    @MainActor @preconcurrency public func annotationSubtitles(_ visibility: Visibility) -> some MapContent { self }
}
