// What an app from Xcode hands over in registers: plain enumerations and small structures that Apple's interface fixes. If ours are free, or the
// other way round, each side looks for them in another place, which an app compiled with our own module never shows. The reader's cursor and Core
// Location's sequences, which use such values, come with it.
import CoreLocation
import SwiftUI

@main struct CheckReaderApp: App { var body: some Scene { WindowGroup { Page() } } }

struct Line: Shape {
  static var role: ShapeRole { .stroke }
  func path(in r: CGRect) -> Path { Path(r) }
}
func name(_ r: ShapeRole) -> String { switch r { case .fill: "fill"; case .stroke: "stroke"; case .separator: "separator"; @unknown default: "?" } }
func role<S: Shape>(of s: S) -> String { name(S.role) }

extension View {
  @ViewBuilder func readerStarts(_ place: AccessibilityFocusState<Int?>.Binding, _ value: Int) -> some View {
    #if compiler(>=6.2)
    if #available(iOS 26, *) { accessibilityDefaultFocus(place, value) } else { self }
    #else
    self
    #endif
  }
}

struct Page: View {
  @AccessibilityFocusState private var isThere: Bool
  @AccessibilityFocusState private var place: Int?
  @Namespace private var names
  @State private var scale = 1
  @State private var said = "nothing"
  @State private var live = "live"
  @State private var seen: Set<Double> = []
  @State private var background: CLBackgroundActivitySession?
  @State private var monitor: CLMonitor?
  var body: some View {
    VStack(spacing: 10) {
      Text("there \(isThere ? "yes" : "no"), place \(place ?? 0)")
      Text(said)
      Text(live)
      Text("roles \(role(of: Rectangle())) \(role(of: Line()))")
      Text("target").accessibilityFocused($isThere)
      Text("three").accessibilityFocused($place, equals: 3).accessibilityHeading(.h2).foregroundStyle(.link)
      Button("To three") { place = 3 }
      HStack {
        Text("Speed").accessibilityLabeledPair(role: .label, id: 1, in: names)
        Text("42").accessibilityLabeledPair(role: .content, id: 1, in: names).accessibilityIdentifier("content")
      }
      Text("map").accessibilityZoomAction { a in
        scale += a.direction == .zoomIn ? 1 : -1
        said = "scale \(scale)"
      }
      ScrollView {
        VStack { ForEach(0..<20) { Text("row \($0)").frame(height: 40).scrollTransition { c, phase in c.opacity(phase.isIdentity ? 1 : 0.5 + abs(phase.value) / 10) } } }
      }.frame(height: 100)
      MeshGradient(width: 2, height: 2, locations: .bezierPoints([point(0, 0), point(1, 0), point(0, 1), point(1, 1)]), colors: .colors([.red, .green, .blue, .yellow])).frame(height: 40)
      Button("Go") {
        background = CLBackgroundActivitySession()
        Task { for try await u in CLLocationUpdate.liveUpdates() where u.stationary { live = "at \(Int(u.location?.coordinate.latitude ?? -1))" } }
      }
      HStack {
        Button("Members") { Task { await members() } }
        Button("Session") { Task { try? await session() } }
      }.accessibilityScrollAction { said = "\($0 == .top)" }.accessibilityActivationPoint(.center).accessibilitySortPriority(-1).readerStarts($place, 9)
      Button("Watch") {
        Task {
          let m = await CLMonitor("reader")
          monitor = m
          await m.add(CLMonitor.CircularGeographicCondition(center: .init(latitude: 10, longitude: 20), radius: 100), identifier: "home")
          for try await e in await m.events { said = "\(e.identifier) \(e.state == .satisfied ? "in" : e.state == .unsatisfied ? "out" : "unknown")" }
        }
      }
    }
  }
  /// The members that nothing above calls: an app from Xcode has to find each, by itself or through the class.
  private func members() async {
    let m = await CLMonitor("members"), c = CLMonitor.CircularGeographicCondition(center: .init(latitude: 1, longitude: 2), radius: 5)
    for n in 1...20 { await m.add(c, identifier: "c\(n)", assuming: .unsatisfied) }
    for _ in 0..<2 { await m.add(c, identifier: "late", assuming: .unsatisfied) }  // one too many, also when it is said again
    let late = await m.record(for: "late"), first = await m.record(for: "c1"), n = await m.identifiers.count
    await m.remove("c1")
    let e = late?.lastEvent, o = first?.condition as? CLMonitor.CircularGeographicCondition
    let flags = e.map { [$0.conditionLimitExceeded, $0.conditionUnsupported, $0.authorizationDenied, $0.authorizationDeniedGlobally, $0.authorizationRestricted, $0.insufficientlyInUse, $0.accuracyLimited, $0.persistenceUnavailable, $0.serviceSessionRequired] } ?? []
    let gone = await m.record(for: "c1") == nil
    said = "members \(n) \(first?.lastEvent.identifier ?? "-") \(Int(o?.radius ?? 0)) \(o?.center.longitude ?? 0) \(flags.map { $0 ? "1" : "0" }.joined()) \(gone) \((e?.date ?? .distantPast) > .distantPast) \(e?.refinement == nil)"
  }
  private func session() async throws {
    let s = CLServiceSession(authorization: .whenInUse), full = CLServiceSession(authorization: .whenInUse, fullAccuracyPurposeKey: "Why")
    var d: CLServiceSession.Diagnostic?
    for try await x in s.diagnostics { d = x; if !x.authorizationRequestInProgress { break } }
    let flags = d.map { [$0.authorizationDenied, $0.authorizationDeniedGlobally, $0.authorizationRestricted, $0.alwaysAuthorizationDenied, $0.fullAccuracyDenied, $0.insufficientlyInUse, $0.serviceSessionRequired] } ?? []
    s.invalidate(); full.invalidate()
    var u: CLLocationUpdate?
    do { for try await x in CLLocationUpdate.liveUpdates(.fitness) { u = x; if x.location != nil { break } } } catch {}
    let more = u.map { [$0.authorizationDenied, $0.authorizationDeniedGlobally, $0.authorizationRestricted, $0.insufficientlyInUse, $0.locationUnavailable, $0.accuracyLimited, $0.serviceSessionRequired, $0.authorizationRequestInProgress] } ?? []
    said = "session \((flags + more).map { $0 ? "1" : "0" }.joined())"
  }
  private func point(_ x: Float, _ y: Float) -> MeshGradient.BezierPoint {
    let p = SIMD2<Float>(x, y)
    return .init(position: p, leadingControlPoint: p, topControlPoint: p, trailingControlPoint: p, bottomControlPoint: p)
  }
}
