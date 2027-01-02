// Core Location's new half and its regions: the runner's `location` moves the phone, and the app says what it hears.
import CoreLocation
import SwiftUI
import UserNotifications

@main struct Places: App { var body: some Scene { WindowGroup { Page() } } }

@MainActor final class Regions: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
  let manager = CLLocationManager()
  @Published var said = ["regions"]
  static let home = CLCircularRegion(center: CLLocationCoordinate2D(latitude: 10, longitude: 20), radius: 1000, identifier: "home")
  override init() { super.init(); manager.delegate = self }
  func start() {
    let silent = CLCircularRegion(center: Self.home.center, radius: 1000, identifier: "silent")
    silent.notifyOnEntry = false; silent.notifyOnExit = false
    said.append("\(CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self))")
    manager.startMonitoring(for: Self.home); manager.startMonitoring(for: silent)
  }
  func many() { for i in 0..<20 { manager.startMonitoring(for: CLCircularRegion(center: Self.home.center, radius: 1, identifier: "\(i)")) } }
  func stop() { for r in manager.monitoredRegions { manager.stopMonitoring(for: r) }; said = ["stopped"] }
  func locationManager(_ m: CLLocationManager, didStartMonitoringFor r: CLRegion) { if r.identifier == "home" { said.append("started"); m.requestState(for: r) } }
  func locationManager(_ m: CLLocationManager, didDetermineState s: CLRegionState, for r: CLRegion) { said.append(s == .inside ? "inside" : s == .outside ? "outside" : "unknown") }
  func locationManager(_ m: CLLocationManager, didEnterRegion r: CLRegion) { said.append("in \(r.identifier)") }
  func locationManager(_ m: CLLocationManager, didExitRegion r: CLRegion) { said.append("out \(r.identifier)") }
  func locationManager(_ m: CLLocationManager, monitoringDidFailFor r: CLRegion?, withError e: any Error) { said.append("failed \(r?.identifier ?? "none") \((e as NSError).code)") }
}

struct Page: View {
  @StateObject private var regions = Regions()
  @State private var live = "live"
  @State private var watched = ["monitor"]
  @State private var session = "session"
  @State private var kept: CLServiceSession?
  @State private var background: CLBackgroundActivitySession?
  @State private var reader: Task<Void, Never>?
  @State private var monitor: CLMonitor?
  private func name(_ s: CLMonitor.Event.State) -> String { switch s { case .satisfied: "satisfied"; case .unsatisfied: "unsatisfied"; case .unmonitored: "unmonitored"; default: "unknown" } }
  var body: some View {
    VStack(spacing: 10) {
      Text(regions.said.joined(separator: " "))
      Text(live)
      Text(watched.joined(separator: " "))
      Text(session)
      Button("Ask") {
        let s = CLServiceSession(authorization: .whenInUse)
        kept = s
        Task {
          for try await d in s.diagnostics { session = d.authorizationRequestInProgress ? "asking" : d.authorizationDenied ? "denied" : "allowed" }
        }
      }
      Button("Go live") {
        reader = Task {
          var count = 0
          do {
            for try await u in CLLocationUpdate.liveUpdates(.fitness) where u.stationary || u.location == nil {
              count += 1
              live = u.location.map { "\(count) at \($0.coordinate.latitude),\($0.coordinate.longitude)" } ?? "\(count) nowhere \(u.authorizationDenied) \(u.locationUnavailable)"
            }
            live += " over"
          } catch { live = "\(error)" }
        }
      }
      Button(background == nil ? "Stay" : "Leave") {
        if let b = background { b.invalidate(); background = nil; return }
        let b = CLBackgroundActivitySession()
        background = b
        Task { for try await d in b.diagnostics { session = "stays \(d.authorizationDenied)"; break } }
      }
      Button("Stop live") { reader?.cancel() }
      Button("Watch") {
        Task {
          let m = await CLMonitor("mine")
          monitor = m
          await m.add(CLMonitor.BeaconIdentityCondition(uuid: UUID()), identifier: "beacon")
          let c = CLMonitor.CircularGeographicCondition(center: CLLocationCoordinate2D(latitude: 10, longitude: 20), radius: 1000)
          await m.add(c, identifier: "work")
          for try await e in await m.events {
            let last = await m.record(for: e.identifier)?.lastEvent.state
            watched.append("\(e.identifier) \(name(e.state))\(e.conditionUnsupported ? "!" : "")\(last == e.state ? "" : "?")")
          }
        }
      }
      Button("Remove") { Task { await monitor?.remove("work"); session = "left \(await monitor?.identifiers.joined(separator: ",") ?? "none")" } }
      Button("Start regions") { regions.start() }
      Button("Many") { regions.many() }
      Button("Stop regions") { regions.stop() }
      Button("Notify") {
        let c = UNMutableNotificationContent()
        c.title = "Welcome home"
        let door = CLCircularRegion(center: Regions.home.center, radius: 1000, identifier: "door")
        door.notifyOnExit = false
        let t = UNLocationNotificationTrigger(region: door, repeats: false)
        Task {
          _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
          try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "home", content: c, trigger: t))
          session = "waits \(await UNUserNotificationCenter.current().pendingNotificationRequests().count)"
        }
      }
      Button("Waiting") { Task { session = "waiting \(await UNUserNotificationCenter.current().pendingNotificationRequests().count)" } }
    }
  }
}
