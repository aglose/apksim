// Map: MKMapView with SwiftUI's content, camera and selection.
import CoreLocation
import Foundation
import MapKit
import SwiftUI
import UIKit

struct Request {
    var position: Binding<MapCameraPosition>?, initial = MapCameraPosition.automatic
    var region: Binding<MKCoordinateRegion>?, rect: Binding<MKMapRect>?, tracking: Binding<MapUserTrackingMode>?, showsUser = false
    var bounds: MapCameraBounds?, modes = MapInteractionModes.all
    var select: ((AnyHashable?) -> Void)?, selected: AnyHashable?
}
struct Camera { var isContinuous: Bool, action: (MapCameraUpdateContext) -> Void }
private struct CameraKey: EnvironmentKey { static let defaultValue: [Camera] = [] }
private struct StyleKey: EnvironmentKey { static let defaultValue: MapStyle? = nil }
extension EnvironmentValues {
    var mapCameraActions: [Camera] { get { self[CameraKey.self] } set { self[CameraKey.self] = newValue } }
    var mapStyle: MapStyle? { get { self[StyleKey.self] } set { self[StyleKey.self] = newValue } }
}
extension View {
    @MainActor @preconcurrency public func mapStyle(_ value: MapStyle) -> some View { environment(\.mapStyle, value) }
    @MainActor @preconcurrency public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping (MapCameraUpdateContext) -> Void) -> some View {
        transformEnvironment(\.mapCameraActions) { $0.append(Camera(isContinuous: frequency.isContinuous, action: action)) }
    }
    @MainActor @preconcurrency public func onMapCameraChange(frequency: MapCameraUpdateFrequency = .onEnd, _ action: @escaping () -> Void) -> some View { onMapCameraChange(frequency: frequency) { _ in action() } }
}

/// What the map itself shows can be selected on a device; there are no such things on ours.
public struct MapFeature: Hashable {
    public struct FeatureKind: Equatable, Sendable {
        let name: String
        public static var pointOfInterest: Self { Self(name: "pointOfInterest") }
        public static var territory: Self { Self(name: "territory") }
        public static var physicalFeature: Self { Self(name: "physicalFeature") }
    }
    public let kind: FeatureKind, title: String?
    let latitude: Double, longitude: Double
    public static func == (a: Self, b: Self) -> Bool { a.kind == b.kind && a.title == b.title && a.latitude == b.latitude && a.longitude == b.longitude }
    public func hash(into h: inout Hasher) { h.combine(kind.name); h.combine(title); h.combine(latitude); h.combine(longitude) }
    public var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    public var backgroundColor: Color? { nil }
    public var image: Image? { nil }
    public var pointOfInterestCategory: MKPointOfInterestCategory? { nil }
}
public protocol MapSelectable: Hashable {
    init(_ feature: MapFeature?)
    var feature: MapFeature? { get }
}
public struct MapSelection<SelectionValue: Hashable>: MapSelectable {
    public let value: SelectionValue?, feature: MapFeature?
    public init(_ value: SelectionValue) { self.value = value; feature = nil }
    public init(_ feature: MapFeature?) { value = nil; self.feature = feature }
}

@MainActor @preconcurrency public struct MapContentView<SelectionValue: Hashable, Content: MapContent>: View {
    let request: Request, content: Content
    public var body: some View { MapKitView(request: request, items: items(of: content)).ignoresSafeArea(edges: []) }
}
@MainActor @preconcurrency public struct MapSelectableContentView<SelectionValue: MapSelectable, Content: MapContent>: View {
    let request: Request, content: Content
    public var body: some View { MapKitView(request: request, items: items(of: content)) }
}
@MainActor @preconcurrency public struct _DefaultMapContent: View { let request: Request; public var body: some View { MapKitView(request: request, items: []) } }
@MainActor @preconcurrency public struct _DefaultAnnotatedMapContent<Items: RandomAccessCollection>: View { let request: Request, items: [Item]; public var body: some View { MapKitView(request: request, items: items) } }

@MainActor @preconcurrency public struct Map<Content: View>: View {
    let content: Content
    public var body: some View { content }
}

// MARK: Of iOS 14

public enum MapUserTrackingMode { case none, follow; @available(iOS 17, *) case followWithHeading }
public protocol MapAnnotationProtocol { var _annotationData: _MapAnnotationData { get } }
public struct _MapAnnotationData { let item: Item }
public struct MapPin: MapAnnotationProtocol {
    public let _annotationData: _MapAnnotationData
    public init(coordinate: CLLocationCoordinate2D, tint: Color? = nil) { _annotationData = MapMarker(coordinate: coordinate, tint: tint)._annotationData }
}
public struct MapMarker: MapAnnotationProtocol {
    public let _annotationData: _MapAnnotationData
    public init(coordinate: CLLocationCoordinate2D, tint: Color? = nil) {
        _annotationData = .init(item: Item(kind: .place(coordinate, .bottom), view: { _ in AnyView(Circle().fill(tint ?? .red).overlay(Circle().fill(.white).frame(width: 9, height: 9)).frame(width: 30, height: 30)) }))
    }
}
public struct MapAnnotation<Content: View>: MapAnnotationProtocol {
    public let _annotationData: _MapAnnotationData
    public init(coordinate: CLLocationCoordinate2D, anchorPoint: CGPoint = CGPoint(x: 0.5, y: 0.5), @ViewBuilder content: () -> Content) {
        let c = AnyView(content())
        _annotationData = .init(item: Item(kind: .place(coordinate, UnitPoint(x: anchorPoint.x, y: anchorPoint.y)), view: { _ in c }))
    }
}

// MARK: The view

private final class Place: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var item: Item, anchor: UnitPoint
    init(_ c: CLLocationCoordinate2D, _ a: UnitPoint, _ i: Item) { coordinate = c; anchor = a; item = i }
}
private struct Shown: View {
    let item: Item, isSelected: Bool
    var body: some View {
        VStack(spacing: 2) {
            item.view?(item.tint).scaleEffect(isSelected ? 1.3 : 1)
            if let t = item.title, item.titles != .hidden { t.font(.caption2) }
        }
        .fixedSize()
    }
}
private final class PlaceView: MKAnnotationView {
    private let host = UIHostingController(rootView: AnyView(EmptyView()))
    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        addSubview(host.view)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
    func show(_ p: Place, selected: Bool) {
        host.rootView = AnyView(Shown(item: p.item, isSelected: selected))
        let all = host.sizeThatFits(in: CGSize(width: 400, height: 400))
        bounds = CGRect(origin: .zero, size: all)
        host.view.frame = bounds
        // The anchor is the content's, above its title.
        let content = p.item.title == nil || p.item.titles == .hidden ? all : UIHostingController(rootView: p.item.view?(nil) ?? AnyView(EmptyView())).sizeThatFits(in: CGSize(width: 400, height: 400))
        centerOffset = CGPoint(x: (0.5 - p.anchor.x) * content.width, y: all.height / 2 - p.anchor.y * content.height)
    }
}

private struct MapKitView: UIViewRepresentable {
    let request: Request, items: [Item]

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator, isFirst = c.request == nil
        c.request = request; c.environment = context.environment
        c.actions = context.environment.mapCameraActions
        c.isUpdating = true
        defer { c.isUpdating = false }
        map.isScrollEnabled = request.modes.contains(.pan)
        map.isZoomEnabled = request.modes.contains(.zoom)
        map.isPitchEnabled = request.modes.contains(.pitch)
        map.isRotateEnabled = request.modes.contains(.rotate)
        if let s = context.environment.mapStyle { map.mapType = s.type; map.showsTraffic = s.traffic }
        context.environment.mapHolder?.hold(map)
        if request.bounds != nil, isFirst { gap("bounds of the camera") }
        c.show(items, on: map)
        let animated = context.transaction.animation != nil
        if let r = request.region?.wrappedValue { if c.region.map({ !same($0, r) }) ?? true { c.region = r; map.setRegion(r, animated: animated) } }
        else if let r = request.rect?.wrappedValue { if c.rect.map({ MapCameraPosition.rect($0) != .rect(r) }) ?? true { c.rect = r; map.setVisibleMapRect(r, animated: animated) } }
        else {
            let p = request.position?.wrappedValue ?? request.initial
            if request.position == nil ? isFirst : p != c.position { c.position = p; c.look(at: p, on: map, animated: animated) }
            else if case .automatic = p.kind, c.placesChanged { c.look(at: p, on: map, animated: animated) }
        }
        if let t = request.tracking?.wrappedValue { map.userTrackingMode = t == .none ? .none : t == .follow ? .follow : .followWithHeading }
        c.placesChanged = false
    }
    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) { map.delegate = nil }

    @MainActor final class Coordinator: NSObject, MKMapViewDelegate {
        var request: Request?, environment = EnvironmentValues(), actions: [Camera] = [], isUpdating = false, placesChanged = false
        var position: MapCameraPosition?, region: MKCoordinateRegion?, rect: MKMapRect?
        private var places: [Place] = [], overlays: [(any MKOverlay, Item)] = [], showsUser = false

        func show(_ items: [Item], on map: MKMapView) {
            var new: [(CLLocationCoordinate2D, UnitPoint, Item)] = [], over: [(any MKOverlay, Item)] = [], user = request?.showsUser ?? false
            for i in items { switch i.kind { case .place(let c, let a): new.append((c, a, i)); case .overlay(let o): over.append((o, i)); case .user: user = true } }
            if user != map.showsUserLocation { map.showsUserLocation = user }
            // Places keep their annotation by their order: what a view shows can change without a new pin.
            placesChanged = new.count != places.count || zip(new, places).contains { !same($0.0, $1.coordinate) }
            while places.count > new.count { map.removeAnnotation(places.removeLast()) }
            for (n, (c, a, i)) in new.enumerated() {
                if n < places.count {
                    let p = places[n]
                    if !same(p.coordinate, c) { p.coordinate = c }
                    p.anchor = a; p.item = i
                    (map.view(for: p) as? PlaceView)?.show(p, selected: isSelected(p))
                } else { let p = Place(c, a, i); places.append(p); map.addAnnotation(p) }
            }
            map.removeOverlays(overlays.map(\.0))
            overlays = over
            for (o, i) in over { map.addOverlay(o, level: i.level ?? .aboveRoads) }
            if let chosen = request?.selected, let p = places.first(where: { $0.item.tag == chosen }) { if !map.selectedAnnotations.contains(where: { $0 === p }) { map.selectAnnotation(p, animated: false) } }
            else { for a in map.selectedAnnotations { map.deselectAnnotation(a, animated: false) } }
        }
        private func isSelected(_ p: Place) -> Bool { p.item.tag != nil && p.item.tag == request?.selected }

        func look(at p: MapCameraPosition, on map: MKMapView, animated: Bool) {
            if case .user = p.kind {} else { map.userTrackingMode = .none }
            switch p.kind {
            case .byUser: break
            case .region(let r): map.setRegion(r, animated: animated)
            case .rect(let r): map.setVisibleMapRect(r, animated: animated)
            case .camera(let c):
                if c.heading != 0 || c.pitch != 0 { gap("a camera with a heading or a pitch") }
                map.setRegion(c.region, animated: animated)
            case .item(let i, _): map.setRegion(MKCoordinateRegion(center: i.placemark.coordinate, latitudinalMeters: 1000, longitudinalMeters: 1000), animated: animated)
            case .user(let heading, let fallback):
                map.showsUserLocation = true
                if map.userLocation.location == nil { look(at: fallback, on: map, animated: animated) }
                map.setUserTrackingMode(heading ? .followWithHeading : .follow, animated: animated)
            case .automatic:
                var all = MKMapRect.null
                for a in places { let q = MKMapPoint(a.coordinate); all = MKMapRectUnion(all, MKMapRect(origin: q, size: MKMapSize(width: 1, height: 1))) }
                for (o, _) in overlays { all = all.union(o.boundingMapRect) }
                if all.isNull { return }
                // UNDOCUMENTED: how much is around them.
                let least = 2000 * MKMapPointsPerMeterAtLatitude(MKMapPoint(x: all.origin.x + all.size.width / 2, y: all.origin.y + all.size.height / 2).coordinate.latitude)
                map.setVisibleMapRect(all.insetBy(dx: min(-all.size.width * 0.2, (all.size.width - least) / 2), dy: min(-all.size.height * 0.2, (all.size.height - least) / 2)), animated: animated)
            }
        }

        func mapView(_ map: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let p = annotation as? Place else { return nil }
            let v = map.dequeueReusableAnnotationView(withIdentifier: "place") as? PlaceView ?? PlaceView(annotation: p, reuseIdentifier: "place")
            v.annotation = p
            v.show(p, selected: isSelected(p))
            return v
        }
        func mapView(_ map: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            let i = overlays.first { $0.0 === overlay }?.1, r: MKOverlayPathRenderer
            if let l = overlay as? MKPolyline { r = MKPolylineRenderer(polyline: l) } else if let c = overlay as? MKCircle { r = MKCircleRenderer(circle: c) } else if let p = overlay as? MKPolygon { r = MKPolygonRenderer(polygon: p) }
            else { gap("an overlay of the type \(type(of: overlay))"); return MKOverlayRenderer(overlay: overlay) }
            // UNDOCUMENTED: a line without a colour has the tint, an area is filled with it.
            let tint = i?.tint ?? .blue, isLine = overlay is MKPolyline
            r.strokeColor = (i?.stroke ?? (isLine ? i?.fill ?? tint : i?.width != nil ? tint : nil)).map(uiColor)
            r.fillColor = isLine ? nil : uiColor(i?.fill ?? tint)
            r.lineWidth = i?.width ?? (isLine ? 1 : 0)
            r.lineDashPattern = i?.dash.flatMap { $0.isEmpty ? nil : $0.map { NSNumber(value: Double($0)) } }
            return r
        }
        private func uiColor(_ c: Color) -> UIColor { c._apxUIColor(in: environment) }

        func mapView(_ map: MKMapView, didSelect view: MKAnnotationView) {
            if isUpdating { return }
            guard let p = view.annotation as? Place else { return }
            if let tag = p.item.tag { request?.select?(tag) }
        }
        func mapView(_ map: MKMapView, didDeselect view: MKAnnotationView) { if !isUpdating, view.annotation is Place { request?.select?(nil) } }

        private func context(_ map: MKMapView) -> MapCameraUpdateContext { let r = map.region; return MapCameraUpdateContext(camera: MapCamera(framing: r), region: r, rect: map.visibleMapRect) }
        func mapViewDidChangeVisibleRegion(_ map: MKMapView) { for a in actions where a.isContinuous { a.action(context(map)) } }
        func mapView(_ map: MKMapView, regionDidChangeAnimated animated: Bool) {
            for a in actions where !a.isContinuous { a.action(context(map)) }
            if isUpdating || map.bounds.isEmpty { return }
            // The map moved by itself or by a finger: bindings follow. A region that was set comes back as the map's shape makes it.
            if let b = request?.region { let r = map.region; region = r; DispatchQueue.main.async { b.wrappedValue = r } }
            if let b = request?.rect { let r = map.visibleMapRect; rect = r; DispatchQueue.main.async { b.wrappedValue = r } }
            if let b = request?.position, moved(map) { let p = MapCameraPosition(kind: .byUser); position = p; DispatchQueue.main.async { b.wrappedValue = p } }
        }
        private func moved(_ map: MKMapView) -> Bool { map.gestureRecognizers?.contains { [.began, .changed, .ended].contains($0.state) } ?? false }
    }
}
