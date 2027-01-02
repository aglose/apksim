// The modules between SwiftUI and other frameworks: a file that imports both gets them. No account, purchase or network is needed.
import AppIntents
import AuthenticationServices
import AVKit
import MapKit
import PhotosUI
import StoreKit
import SwiftUI
import QuickLook
#if canImport(_QuickLook_SwiftUI)
import _QuickLook_SwiftUI  // the compiler does so by itself for a framework in Swift, which QuickLook is not in the SDK of the runner
#endif

struct AddIntent: AppIntent {
  static let title: LocalizedStringResource = "Add"
  static var sum = 0
  var by = 1
  init() {}
  init(by: Int) { self.by = by }
  func perform() async throws -> some IntentResult {
    await MainActor.run { Self.sum += by; print("the sum is \(Self.sum)") }
    return .result()
  }
}

@main
struct CheckUIBridgesApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }
  var body: some Scene { WindowGroup { Pages() } }
}

struct Pages: View {
  @State private var page = "Intents"
  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 10) { ForEach(["Intents", "Media", "Map", "Store", "Web"], id: \.self) { p in Button(p) { page = p } } }
      switch page {
      case "Media": Media()
      case "Map": Places()
      case "Store": Shop()
      case "Web": Web()
      default: Intents()
      }
      Spacer()
    }
  }
}

struct Intents: View {
  @State private var isOn = false
  var body: some View {
    VStack(spacing: 10) {
      Button(intent: AddIntent(by: 2)) { Text("add two") }
      Button("add one", intent: AddIntent())
      Button("add ten", role: .destructive, intent: AddIntent(by: 10))
      Toggle(isOn: isOn, intent: AddIntent(by: 100)) { Text("a hundred") }.padding(.horizontal)
    }
  }
}

struct Media: View {
  @State private var file: URL?
  @State private var picked: PhotosPickerItem?
  @State private var several: [PhotosPickerItem] = []
  @State private var isPicking = false
  @State private var loaded = "nothing"
  private let files = ["one.txt", "two.txt"].map { FileManager.default.temporaryDirectory.appendingPathComponent($0) }
  var body: some View {
    VStack(spacing: 10) {
      VideoPlayer(player: nil).frame(height: 80)
      VideoPlayer(player: nil) { Text("over the video") }.frame(height: 80)
      Button("preview") {
        for f in files { try! Data("inside \(f.lastPathComponent)".utf8).write(to: f) }
        file = files[0]
      }
      .quickLookPreview($file, in: files)
      Text("previews \(file?.lastPathComponent ?? "nothing")")
      PhotosPicker("one photo", selection: $picked, matching: .images)
      PhotosPicker(selection: $several, maxSelectionCount: 3, selectionBehavior: .ordered, matching: .any(of: [.images, .videos])) { Text("several photos") }
      Button("pick") { isPicking = true }.photosPicker(isPresented: $isPicking, selection: $picked)
      Text("picking \(isPicking ? "yes" : "no"), picked \(picked == nil ? "none" : "one"), \(several.count), loaded \(loaded)")
    }
    .onChange(of: picked) { _, item in Task { loaded = (try? await item?.loadTransferable(type: Data.self)).map { "\($0.count) bytes" } ?? "nothing" } }
  }
}

struct Town: Identifiable { let id: String, latitude: Double, longitude: Double; var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) } }
struct Places: View {
  @State private var position: MapCameraPosition = .region(MKCoordinateRegion(center: .init(latitude: 52.5, longitude: 13.4), latitudinalMeters: 40_000, longitudinalMeters: 40_000))
  @State private var chosen: String?
  @State private var changes = 0
  private let towns = [Town(id: "Berlin", latitude: 52.52, longitude: 13.40), Town(id: "Potsdam", latitude: 52.40, longitude: 13.06)]
  var body: some View {
    VStack(spacing: 10) {
      MapReader { proxy in
        VStack(spacing: 10) {
          map
          Button("where") {
            let c = proxy.convert(CGPoint(x: 0, y: 0), from: .local), p = proxy.convert(towns[0].coordinate, to: .local)
            print("the corner is \(c.map { $0.latitude > 52.5 && $0.longitude < 13.4 } == true ? "north west" : "elsewhere"), Berlin \(p.map { $0.x > 0 && $0.y > 0 } == true ? "seen" : "not seen")")
          }
        }
      }
      Text("chosen \(chosen ?? "none"), moved \(changes > 0 ? "yes" : "no")")
      Button("choose Berlin") { chosen = "Berlin" }
      Button("go south") { position = .region(MKCoordinateRegion(center: .init(latitude: 48.1, longitude: 11.6), latitudinalMeters: 40_000, longitudinalMeters: 40_000)) }
      Button("show all") { position = .automatic }
    }
  }
  private var map: some View {
    Map(position: $position, interactionModes: [.pan, .zoom], selection: $chosen) {
      ForEach(towns) { t in Marker(t.id, systemImage: "house", coordinate: t.coordinate).tint(.green).tag(t.id) }
      Annotation("An own view", coordinate: .init(latitude: 52.45, longitude: 13.25)) { Color.orange.frame(width: 20, height: 20) }
      MapCircle(center: towns[0].coordinate, radius: 4000).foregroundStyle(.blue.opacity(0.3)).stroke(.blue, lineWidth: 2)
      MapPolyline(coordinates: towns.map(\.coordinate)).stroke(.red, lineWidth: 3)
      if chosen != nil { MapPolygon(coordinates: [.init(latitude: 52.4, longitude: 13.3), .init(latitude: 52.4, longitude: 13.5), .init(latitude: 52.35, longitude: 13.4)]) }
    }
    .mapStyle(.standard)
    .mapControls { MapUserLocationButton(); MapCompass() }
    .onMapCameraChange { changes += 1; if abs($0.region.center.latitude - 52.5) > 0.5 { print("the camera is elsewhere") } }
    .frame(height: 400)
  }
}

struct Bare: ProductViewStyle {
  func makeBody(configuration: Configuration) -> some View {
    switch configuration.state {
    case .loading: Text("asking")
    case .success(let p): Button(p.displayName) { configuration.purchase() }
    default: HStack { configuration.icon; Text("not for sale") }
    }
  }
}
struct Shop: View {
  @State private var state = "nothing"
  @State private var isManaging = false
  @State private var subscription = false
  var body: some View {
    VStack(spacing: 10) {
      Text("task \(state)")
      Button("manage") { isManaging = true }.manageSubscriptionsSheet(isPresented: $isManaging)
      Text(isManaging ? "managing" : "not managing")
      Button(subscription ? "one time" : "subscription") { subscription.toggle() }
      if subscription {
        SubscriptionStoreView(productIDs: ["org.example.month", "org.example.year"]) { Text("Everything, every month") }
          .storeButton(.visible, for: .restorePurchases, .policies)
          .subscriptionStorePolicyDestination(url: URL(string: "https://example.org/terms")!, for: .termsOfService)
      } else {
        ProductView(id: "org.example.coins") { Image(systemName: "star") }.productViewStyle(Bare())
        ProductView(id: "org.example.coins").productViewStyle(.compact)
        StoreView(ids: ["org.example.coins"], prefersPromotionalIcon: false)
      }
    }
    .onInAppPurchaseStart { p in print("this buys \(p.id)") }
    .storeProductTask(for: "org.example.coins") { s in
      switch s { case .loading: state = "loading"; case .success: state = "found"; case .unavailable: state = "unavailable"; case .failure: state = "failed"; @unknown default: state = "new" }
    }
  }
}

struct Web: View {
  @Environment(\.webAuthenticationSession) private var session
  @State private var answer = "not asked"
  var body: some View {
    VStack(spacing: 10) {
      Button("sign in") {
        Task {
          do { answer = try await session.authenticate(using: URL(string: "https://example.org/in")!, callbackURLScheme: "checkuibridges").absoluteString }
          catch let e as ASWebAuthenticationSessionError { answer = "error \(e.code.rawValue)" } catch { answer = "other error" }
        }
      }
      Text(answer)
      SignInWithAppleButton(.continue) { $0.requestedScopes = [.email]; $0.nonce = "n" } onCompletion: { r in
        switch r { case .success: answer = "signed in"; case .failure(let e): answer = "not signed in, \((e as NSError).domain)" }
      }
      .signInWithAppleButtonStyle(.whiteOutline)
      .frame(width: 240, height: 44)
    }
  }
}
