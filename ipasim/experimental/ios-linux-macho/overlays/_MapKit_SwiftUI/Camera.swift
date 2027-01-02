// Where a map looks.
import CoreLocation
import Foundation
import MapKit
import SwiftUI

public struct MapCamera: Equatable {
    public var centerCoordinate: CLLocationCoordinate2D, distance: Double, heading: Double, pitch: Double
    public init(centerCoordinate: CLLocationCoordinate2D, distance: Double, heading: Double = 0, pitch: Double = 0) { self.centerCoordinate = centerCoordinate; self.distance = distance; self.heading = heading; self.pitch = pitch }
    public static func == (a: Self, b: Self) -> Bool { same(a.centerCoordinate, b.centerCoordinate) && a.distance == b.distance && a.heading == b.heading && a.pitch == b.pitch }
    /// UNDOCUMENTED: the camera's angle, for which 30 degrees are taken.
    static let height = 2 * tan(15 * Double.pi / 180)
    var region: MKCoordinateRegion { MKCoordinateRegion(center: centerCoordinate, latitudinalMeters: distance * Self.height, longitudinalMeters: 0) }
    init(framing r: MKCoordinateRegion) { self.init(centerCoordinate: r.center, distance: r.span.latitudeDelta * 111_320 / Self.height) }
}
func same(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Bool { a.latitude == b.latitude && a.longitude == b.longitude }
func same(_ a: MKCoordinateRegion, _ b: MKCoordinateRegion) -> Bool { same(a.center, b.center) && a.span.latitudeDelta == b.span.latitudeDelta && a.span.longitudeDelta == b.span.longitudeDelta }

public struct MapCameraPosition: Equatable {
    indirect enum Kind { case automatic, camera(MapCamera), region(MKCoordinateRegion), rect(MKMapRect), item(MKMapItem, Bool), user(Bool, MapCameraPosition), byUser }
    let kind: Kind
    public static var automatic: Self { Self(kind: .automatic) }
    public static func camera(_ camera: MapCamera) -> Self { Self(kind: .camera(camera)) }
    public static func region(_ region: MKCoordinateRegion) -> Self { Self(kind: .region(region)) }
    public static func rect(_ rect: MKMapRect) -> Self { Self(kind: .rect(rect)) }
    public static func item(_ item: MKMapItem, allowsAutomaticPitch: Bool = true) -> Self { Self(kind: .item(item, allowsAutomaticPitch)) }
    public static func userLocation(followsHeading: Bool = false, fallback: MapCameraPosition) -> Self { Self(kind: .user(followsHeading, fallback)) }

    public var camera: MapCamera? { if case .camera(let c) = kind { return c }; return nil }
    public var region: MKCoordinateRegion? { if case .region(let r) = kind { return r }; return nil }
    public var rect: MKMapRect? { if case .rect(let r) = kind { return r }; return nil }
    public var item: MKMapItem? { if case .item(let i, _) = kind { return i }; return nil }
    public var fallbackPosition: MapCameraPosition? { if case .user(_, let f) = kind { return f }; return nil }
    public var followsUserLocation: Bool { if case .user = kind { return true }; return false }
    public var followsUserHeading: Bool { if case .user(true, _) = kind { return true }; return false }
    public var allowsAutomaticPitch: Bool { if case .item(_, let p) = kind { return p }; return false }
    public var positionedByUser: Bool { if case .byUser = kind { return true }; return false }

    public static func == (a: Self, b: Self) -> Bool {
        switch (a.kind, b.kind) {
        case (.automatic, .automatic), (.byUser, .byUser): return true
        case (.camera(let x), .camera(let y)): return x == y
        case (.region(let x), .region(let y)): return same(x, y)
        case (.rect(let x), .rect(let y)): return x.origin.x == y.origin.x && x.origin.y == y.origin.y && x.size.width == y.size.width && x.size.height == y.size.height
        case (.item(let x, let p), .item(let y, let q)): return x === y && p == q
        case (.user(let x, let p), .user(let y, let q)): return x == y && p == q
        default: return false
        }
    }
}
public struct MapCameraBounds {
    let center: MKCoordinateRegion?, rect: MKMapRect?, minimum: Double?, maximum: Double?
    public init(centerCoordinateBounds: MKCoordinateRegion, minimumDistance: Double? = nil, maximumDistance: Double? = nil) { center = centerCoordinateBounds; rect = nil; minimum = minimumDistance; maximum = maximumDistance }
    public init(centerCoordinateBounds: MKMapRect, minimumDistance: Double? = nil, maximumDistance: Double? = nil) { center = nil; rect = centerCoordinateBounds; minimum = minimumDistance; maximum = maximumDistance }
    public init(minimumDistance: Double? = nil, maximumDistance: Double? = nil) { center = nil; rect = nil; minimum = minimumDistance; maximum = maximumDistance }
}
public struct MapCameraUpdateContext { public let camera: MapCamera, region: MKCoordinateRegion, rect: MKMapRect }
public struct MapCameraUpdateFrequency: Sendable {
    let isContinuous: Bool
    public static var onEnd: Self { Self(isContinuous: false) }
    public static var continuous: Self { Self(isContinuous: true) }
}
public struct MapInteractionModes: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let pan = Self(rawValue: 1)
    public static let zoom = Self(rawValue: 2)
    public static let pitch = Self(rawValue: 4)
    public static let rotate = Self(rawValue: 8)
    public static let all: Self = [.pan, .zoom, .pitch, .rotate]
}
public struct PointOfInterestCategories: ExpressibleByArrayLiteral {
    public init(arrayLiteral elements: MKPointOfInterestCategory...) { self = .including(elements) }
    private init(isAll: Bool, names: [MKPointOfInterestCategory]) { self.isAll = isAll; self.names = names }
    var isEverything: Bool { isAll && names.isEmpty }
    let isAll: Bool, names: [MKPointOfInterestCategory]
    public static var all: Self { Self(isAll: true, names: []) }
    public static var excludingAll: Self { Self(isAll: false, names: []) }
    public static func including(_ categories: [MKPointOfInterestCategory]) -> Self { Self(isAll: false, names: categories) }
    public static func including(_ categories: MKPointOfInterestCategory...) -> Self { including(categories) }
    public static func excluding(_ categories: [MKPointOfInterestCategory]) -> Self { Self(isAll: true, names: categories) }
    public static func excluding(_ categories: MKPointOfInterestCategory...) -> Self { excluding(categories) }
}
public struct MapStyle {
    public struct Elevation: Sendable {
        let name: String
        public static var automatic: Self { Self(name: "automatic") }
        public static var flat: Self { Self(name: "flat") }
        public static var realistic: Self { Self(name: "realistic") }
    }
    public struct StandardEmphasis: Sendable {
        let isMuted: Bool
        public static var automatic: Self { Self(isMuted: false) }
        public static var muted: Self { Self(isMuted: true) }
    }
    let type: MKMapType, traffic: Bool
    init(_ t: MKMapType, _ e: Elevation, _ p: PointOfInterestCategories, _ traffic: Bool) {
        type = t; self.traffic = traffic
        if e.name == "realistic" { gap("realistic elevation") }
        if !p.isEverything { gap("choosing points of interest") }
    }
    public static var standard: Self { standard() }
    public static func standard(elevation: Elevation = .automatic, emphasis: StandardEmphasis = .automatic, pointsOfInterest: PointOfInterestCategories = .all, showsTraffic: Bool = false) -> Self { Self(emphasis.isMuted ? .mutedStandard : .standard, elevation, pointsOfInterest, showsTraffic) }
    public static var imagery: Self { imagery() }
    public static func imagery(elevation: Elevation = .automatic) -> Self { Self(.satellite, elevation, .all, false) }
    public static var hybrid: Self { hybrid() }
    public static func hybrid(elevation: Elevation = .automatic, pointsOfInterest: PointOfInterestCategories = .all, showsTraffic: Bool = false) -> Self { Self(.hybrid, elevation, pointsOfInterest, showsTraffic) }
}
