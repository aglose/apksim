// What reaches the map that is shown nearby: MapReader and its proxy, and the controls.
import CoreLocation
import MapKit
import SwiftUI

@MainActor final class MapHolder {
    private(set) weak var map: MKMapView?
    nonisolated init() {}
    /// With several maps below one reader: the first that is on the screen.
    func hold(_ m: MKMapView) { if map?.window == nil { map = m } }
}
private struct HolderKey: EnvironmentKey { static let defaultValue: MapHolder? = nil }
extension EnvironmentValues { var mapHolder: MapHolder? { get { self[HolderKey.self] } set { self[HolderKey.self] = newValue } } }

public struct MapProxy {
    let holder: MapHolder
    /// A point of the space `.local` is one of the map.
    public func convert(_ point: CGPoint, from space: some CoordinateSpaceProtocol) -> CLLocationCoordinate2D? {
        looking(space) { map, view in map.convert(point, toCoordinateFrom: view) }
    }
    public func convert(_ coordinate: CLLocationCoordinate2D, to space: some CoordinateSpaceProtocol) -> CGPoint? {
        looking(space) { map, view in map.convert(coordinate, toPointTo: view) }
    }
    public func camera(framing region: MKCoordinateRegion) -> MapCamera { MapCamera(framing: region) }
    public func camera(framing rect: MKMapRect) -> MapCamera { MapCamera(framing: MKCoordinateRegion(rect)) }
    public func camera(framing item: MKMapItem, allowPitch: Bool = true) -> MapCamera {
        MapCamera(framing: MKCoordinateRegion(center: item.placemark.coordinate, latitudinalMeters: 1000, longitudinalMeters: 1000))
    }
    private func looking<T: Sendable>(_ space: some CoordinateSpaceProtocol, _ f: @MainActor (MKMapView, UIView) -> T) -> T? {
        let space = space.coordinateSpace
        return MainActor.assumeIsolated {
            guard let map = holder.map, !map.bounds.isEmpty else { return nil }
            switch space {
            case .local: return f(map, map)
            case .global: return map.window.map { f(map, $0) }
            default: gap("MapProxy with a named coordinate space"); return nil
            }
        }
    }
}
@MainActor @preconcurrency public struct MapReader<Content: View>: View {
    @State private var holder = MapHolder()
    private let content: (MapProxy) -> Content
    public init(@ViewBuilder content: @escaping (MapProxy) -> Content) { self.content = content }
    public var body: some View { content(MapProxy(holder: holder)).environment(\.mapHolder, holder) }
}

private struct ControlsKey: EnvironmentKey { static let defaultValue = Visibility.automatic }
extension EnvironmentValues { fileprivate var mapControlVisibility: Visibility { get { self[ControlsKey.self] } set { self[ControlsKey.self] = newValue } } }
private struct Held<Content: View>: View {
    let content: Content
    @State private var holder = MapHolder()
    @Environment(\.mapHolder) private var above
    var body: some View { content.environment(\.mapHolder, above ?? holder) }
}
extension View {
    /// UNDOCUMENTED: they are at the upper right, below each other.
    @MainActor @preconcurrency public func mapControls(@ViewBuilder _ content: () -> some View) -> some View {
        let controls = content()
        return Held(content: ZStack(alignment: .topTrailing) { self; VStack(spacing: 8) { controls }.padding(8) })
    }
    @MainActor @preconcurrency public func mapControlVisibility(_ visibility: Visibility) -> some View { environment(\.mapControlVisibility, visibility) }
    /// The controls and the maps below are taken as one group, whichever scope they name.
    @MainActor @preconcurrency public func mapScope(_ scope: Namespace.ID) -> some View { Held(content: self) }
}
@MainActor @preconcurrency public struct MapUserLocationButton: View {
    @Environment(\.mapHolder) private var holder
    @Environment(\.mapControlVisibility) private var visibility
    nonisolated public init(scope: Namespace.ID? = nil) {}
    public var body: some View {
        if visibility != .hidden {
            Button {
                guard let map = holder?.map else { gap("MapUserLocationButton beside no map"); return }
                map.showsUserLocation = true
                map.setUserTrackingMode(.follow, animated: true)
            } label: { Image(systemName: "location").frame(width: 44, height: 44).background(Color(uiColor: .systemBackground)) }
            .accessibilityLabel(Text("Current location"))
        }
    }
}
/// Seen while the map is turned, which ours never is, unless an app asks for it always.
@MainActor @preconcurrency public struct MapCompass: View {
    @Environment(\.mapControlVisibility) private var visibility
    nonisolated public init(scope: Namespace.ID? = nil) {}
    public var body: some View { if visibility == .visible { gap("MapCompass that is always seen") }; return EmptyView() }
}
@MainActor @preconcurrency public struct MapPitchToggle: View { nonisolated public init(scope: Namespace.ID? = nil) {}; public var body: some View { gap("MapPitchToggle"); return EmptyView() } }
@MainActor @preconcurrency public struct MapScaleView: View { nonisolated public init(anchorEdge: HorizontalEdge = .leading, scope: Namespace.ID? = nil) {}; public var body: some View { gap("MapScaleView"); return EmptyView() } }
