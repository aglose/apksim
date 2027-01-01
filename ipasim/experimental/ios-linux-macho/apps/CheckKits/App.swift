// Linkboard: keeps links with their titles and pictures, shows its files as thumbnails, and knows of the home, the car and the metrics.
import CarPlay
import HomeKit
import LinkPresentation
import MetricKit
import QuickLookThumbnailing
import SwiftUI

@main struct Linkboard: App {
  @UIApplicationDelegateAdaptor(Delegate.self) private var delegate
  var body: some Scene {
    WindowGroup {
      TabView {
        Links().tabItem { Label("Links", systemImage: "link") }
        Files().tabItem { Label("Files", systemImage: "doc") }
        Around().tabItem { Label("Around", systemImage: "house") }
      }
    }
  }
}

final class Delegate: NSObject, UIApplicationDelegate, MXMetricManagerSubscriber {
  static var payloads = 0
  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    MXMetricManager.shared.add(self)
    return true
  }
  func didReceive(_ payloads: [MXMetricPayload]) { Self.payloads += payloads.count }
  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    for payload in payloads { Self.payloads += (payload.crashDiagnostics ?? []).count + (payload.hangDiagnostics ?? []).count }
  }
}

// MARK: Links

struct Card: UIViewRepresentable {
  let metadata: LPLinkMetadata
  func makeUIView(context: Context) -> LPLinkView { LPLinkView(metadata: metadata) }
  func updateUIView(_ view: LPLinkView, context: Context) { view.metadata = metadata }
}

struct Links: View {
  @State private var address = ""
  @State private var said = "No links"
  @State private var links: [LPLinkMetadata] = []
  @State private var sharing = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 12) {
          HStack {
            TextField("Address", text: $address).textFieldStyle(.roundedBorder).autocorrectionDisabled().textInputAutocapitalization(.never)
            Button("Add") { Task { await add() } }
          }
          Text(said)
          ForEach(links, id: \.self) { Card(metadata: $0) }
          if let last = links.last {
            Button("Share link") { sharing = true }.sheet(isPresented: $sharing) { Sheet(metadata: last) }
          }
        }
        .padding()
      }
      .navigationTitle("Links")
    }
  }

  private func add() async {
    let address = address
    guard let url = URL(string: address) else { return }
    self.address = ""
    said = "Loading"
    if address.hasSuffix("race") {
      for i in 0..<200 {
        let provider = LPMetadataProvider()
        provider.startFetchingMetadata(for: url) { _, _ in }
        try? await Task.sleep(nanoseconds: UInt64(i % 40) * 500_000)
        provider.cancel()
      }
      said = "Raced"
      return
    }
    let provider = LPMetadataProvider()
    if address.hasSuffix("slow") { provider.timeout = 1 }
    if address.hasSuffix("later") { Task { try? await Task.sleep(nanoseconds: 300_000_000); provider.cancel() } }
    if address.hasSuffix("plain") { provider.shouldFetchSubresources = false }
    do {
      var metadata = try await provider.startFetchingMetadata(for: url)
      let kept = try NSKeyedArchiver.archivedData(withRootObject: metadata, requiringSecureCoding: true)
      if let again = try NSKeyedUnarchiver.unarchivedObject(ofClass: LPLinkMetadata.self, from: kept) { metadata = again }
      links = [metadata]
      var has = metadata.title ?? "no title"
      func add(_ name: String, _ provider: NSItemProvider?) {
        guard let type = provider?.registeredTypeIdentifiers.first else { return }
        has += ", \(name)" + (type == "public.png" ? "" : " of \(type)")
      }
      add("image", metadata.imageProvider)
      add("icon", metadata.iconProvider)
      if metadata.url != metadata.originalURL { has += ", moved to \(metadata.url?.lastPathComponent ?? "")" }
      said = has
    } catch let error as LPError {
      switch error.code {
      case .metadataFetchCancelled: said = "Cancelled"
      case .metadataFetchTimedOut: said = "Too slow"
      case .metadataFetchFailed: said = "Failed"
      default: said = "Error \(error.code.rawValue)"
      }
    } catch { said = "\(error)" }
  }
}

final class Source: NSObject, UIActivityItemSource {
  let metadata: LPLinkMetadata
  init(_ metadata: LPLinkMetadata) { self.metadata = metadata }
  func activityViewControllerPlaceholderItem(_ controller: UIViewController) -> Any { metadata.originalURL! }
  func activityViewController(_ controller: UIViewController, itemForActivityType type: UIActivity.ActivityType?) -> Any? { metadata.originalURL }
  func activityViewControllerLinkMetadata(_ controller: UIViewController) -> LPLinkMetadata? { metadata }
}

struct Sheet: UIViewControllerRepresentable {
  let metadata: LPLinkMetadata
  func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [Source(metadata)], applicationActivities: nil) }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: Files

struct Files: View {
  struct Item: Identifiable {
    let id: String
    var image: UIImage?, said = "..."
  }
  @State private var items: [Item] = []
  @State private var saved = ""

  var body: some View {
    NavigationStack {
      List {
        ForEach(items) { item in
          HStack {
            if let image = item.image { Image(uiImage: image).frame(width: 90, height: 90) }
            VStack(alignment: .leading) {
              Text(item.id)
              Text(item.said).font(.footnote).foregroundStyle(.secondary)
            }
          }
        }
        if !saved.isEmpty { Text(saved) }
      }
      .navigationTitle("Files")
      .task { if items.isEmpty { await load() } }
    }
  }

  private func load() async {
    let folder = FileManager.default.temporaryDirectory
    let bounds = CGRect(x: 0, y: 0, width: 400, height: 200)
    try? UIGraphicsImageRenderer(bounds: bounds).pngData { context in
      UIColor.systemTeal.setFill()
      context.fill(bounds)
      UIColor.systemOrange.setFill()
      context.fill(CGRect(x: 150, y: 50, width: 100, height: 100))
    }.write(to: folder.appendingPathComponent("photo.png"))
    try? UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { context in
      context.beginPage()
      UIColor.systemRed.setFill()
      UIBezierPath(ovalIn: CGRect(x: 50, y: 20, width: 100, height: 100)).fill()
      "Plan of the pier".draw(at: CGPoint(x: 40, y: 200), withAttributes: [.font: UIFont.systemFont(ofSize: 28)])
    }.write(to: folder.appendingPathComponent("plan.pdf"))
    try? String(repeating: "Tide tables for the week. ", count: 40).write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
    try? Data([1, 2, 3]).write(to: folder.appendingPathComponent("chart.tide"))
    for name in ["photo.png", "plan.pdf", "notes.txt", "chart.tide", "lost.png"] {
      items.append(Item(id: name))
      let at = items.count - 1
      let request = QLThumbnailGenerator.Request(fileAt: folder.appendingPathComponent(name), size: CGSize(width: 80, height: 80), scale: 2, representationTypes: .thumbnail)
      do {
        let made = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        items[at].image = made.uiImage
        items[at].said = "\(made.type == .thumbnail ? "thumbnail" : "other") \(made.cgImage.width)x\(made.cgImage.height)"
      } catch let error as QLThumbnailError {
        let icon = QLThumbnailGenerator.Request(fileAt: folder.appendingPathComponent(name), size: CGSize(width: 80, height: 80), scale: 2, representationTypes: .all)
        let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: icon)
        items[at].image = made?.uiImage
        items[at].said = (error.code == .generationFailed ? "generation failed" : "\(error)") + (made?.type == .icon ? ", icon" : ", nothing")
      } catch { items[at].said = "\(error)" }
    }
    let target = folder.appendingPathComponent("small.jpg")
    let request = QLThumbnailGenerator.Request(fileAt: folder.appendingPathComponent("photo.png"), size: CGSize(width: 40, height: 40), scale: 1, representationTypes: .thumbnail)
    try? await QLThumbnailGenerator.shared.saveBestRepresentation(for: request, to: target, as: .jpeg)
    if let image = UIImage(contentsOfFile: target.path) { saved = "Saved \(Int(image.size.width))x\(Int(image.size.height))" }
  }
}

// MARK: The home, the car, the metrics

final class Home: NSObject, ObservableObject, HMHomeManagerDelegate {
  @Published var said = "Home not asked"
  private var manager: HMHomeManager?
  func start() {
    let manager = HMHomeManager()
    manager.delegate = self
    self.manager = manager
  }
  func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
    let allowed = manager.authorizationStatus.contains(.authorized)
    said = "\(manager.homes.count) homes, \(allowed ? "allowed" : "not allowed")"
  }
  func add() {
    manager?.addHome(withName: "Pier 4") { [weak self] home, error in
      let code = (error as? HMError)?.code
      self?.said = home != nil ? "Added" : code == .notSignedIntoiCloud ? "Sign in to iCloud first" : code == .homeAccessNotAuthorized ? "Home is not allowed" : "\(String(describing: error))"
    }
  }
}

struct Around: View {
  @StateObject private var home = Home()
  @State private var car = ""
  @State private var metrics = ""

  var body: some View {
    NavigationStack {
      List {
        Section("Home") {
          Text(home.said)
          Button("Find homes") { home.start() }
          Button("Add home") { home.add() }
        }
        Section("Car") {
          Text(car)
          Button("Prepare car") { prepare() }
        }
        Section("Metrics") {
          Text(metrics)
          Button("Measure") { measure() }
        }
      }
      .navigationTitle("Around")
    }
  }

  private func prepare() {
    let first = CPListItem(text: "Tide", detailText: "14:20"), second = CPListItem(text: "Wind", detailText: nil)
    first.handler = { _, done in done() }
    let list = CPListTemplate(title: "Harbour", sections: [CPListSection(items: [first]), CPListSection(items: [second], header: "Later", sectionIndexTitle: "L")])
    let tabs = CPTabBarTemplate(templates: [list, CPNowPlayingTemplate.shared])
    CPNowPlayingTemplate.shared.updateNowPlayingButtons([CPNowPlayingShuffleButton(handler: { _ in }), CPNowPlayingRepeatButton(handler: { _ in })])
    let connected = UIApplication.shared.connectedScenes.contains { $0 is CPTemplateApplicationScene }
    car = "\(list.itemCount) items in \(tabs.templates.count) tabs, wind in section \(list.indexPath(for: second)?.section ?? -1), \(connected ? "in a car" : "no car")"
  }

  private func measure() {
    let log = MXMetricManager.makeLogHandle(category: "Links")
    mxSignpost(.begin, log: log, name: "measure")
    mxSignpost(.end, log: log, name: "measure")
    var tasks = ""
    do {
      try MXMetricManager.extendLaunchMeasurement(forTaskID: MXLaunchTaskID("feed"))
      try MXMetricManager.finishExtendedLaunchMeasurement(forTaskID: MXLaunchTaskID("feed"))
      tasks = "feed measured"
      try MXMetricManager.finishExtendedLaunchMeasurement(forTaskID: MXLaunchTaskID("none"))
    } catch { tasks += (error as? MXError)?.code == .launchTaskUnknown ? ", none unknown" : ", \(error)" }
    metrics = "\(MXMetricManager.shared.pastPayloads.count + Delegate.payloads) payloads, \(tasks)"
  }
}
