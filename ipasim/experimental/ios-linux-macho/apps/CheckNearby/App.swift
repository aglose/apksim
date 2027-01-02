// Finds other copies of itself with Network's browser and with NSNetService, and talks to them.
import Network
import UIKit

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    window = UIWindow(frame: UIScreen.main.bounds)
    window!.rootViewController = Screen()
    window!.makeKeyAndVisible()
    return true
  }
}

final class Screen: UIViewController, NetServiceDelegate, NetServiceBrowserDelegate, StreamDelegate {
  let stack = UIStackView()
  var labels: [String: UILabel] = [:]
  var browser: NWBrowser?, listener: NWListener?, connection: NWConnection?, peers: [NWConnection] = []
  var old: NetService?, oldBrowser: NetServiceBrowser?, found: [NetService] = [], streams: [Stream] = []

  func show(_ what: String, _ text: String) {
    if labels[what] == nil {
      let l = UILabel()
      l.numberOfLines = 0
      l.font = .systemFont(ofSize: 14)
      labels[what] = l
      stack.addArrangedSubview(l)
    }
    labels[what]!.text = "\(what): \(text)"
  }
  func button(_ title: String, _ act: @escaping () -> Void) {
    let b = UIButton(type: .system, primaryAction: UIAction(title: title) { _ in act() })
    b.contentHorizontalAlignment = .leading
    stack.addArrangedSubview(b)
  }
  override func viewDidLoad() {
    view.backgroundColor = .systemBackground
    stack.axis = .vertical
    stack.spacing = 2
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)
    NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                                 stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)])
    button("Browse") { self.browse("_apxtest._tcp") }
    button("Browse unlisted") { self.browse("_apxelse._tcp") }
    button("Advertise") { self.advertise(["color": "red"]) }
    button("Repaint") { self.listener?.service = NWListener.Service(name: "Desk", type: "_apxtest._tcp", txtRecord: NWTXTRecord(["color": "blue"])) }
    button("Connect") { self.connect() }
    button("Stop") { self.listener?.cancel() }
    button("Old publish") { self.publish() }
    button("Old browse") { self.oldBrowse() }
    button("Old stop") { self.old?.stop() }
    button("Inspect TXT") {
      let endpoint = NWEndpoint.service(name: "Desk", type: "_apxtest._tcp", domain: "local.", interface: nil)
      self.show("record", endpoint.txtRecord?["color"] ?? "none")
    }
  }

  // ---- Network ----
  func browse(_ type: String) {
    browser?.cancel()
    let b = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: .tcp)
    b.stateUpdateHandler = { [weak self, weak b] state in if b === self?.browser { self?.show("browser", "\(state)") } }
    b.browseResultsChangedHandler = { [weak self] results, changes in
      let names = results.map { r -> String in
        guard case .service(let name, let type, let domain, _) = r.endpoint, case .bonjour(let txt) = r.metadata else { return "?" }
        return "\(name) \(type) \(domain) \(txt["Color"] ?? "-")"
      }
      let how = changes.map { c -> String in
        switch c {
        case .added: return "added"
        case .removed: return "removed"
        case .changed(_, _, let flags): return flags.contains(.metadataChanged) ? "changed" : "?"
        case .identical: return "same"
        @unknown default: return "?"
        }
      }
      self?.show("near", names.sorted().joined(separator: ", ") + " | " + how.sorted().joined(separator: ","))
    }
    browser = b
    b.start(queue: .main)
  }
  func advertise(_ record: [String: String]) {
    guard let l = try? NWListener(using: .tcp) else { return show("listener", "none") }
    l.service = NWListener.Service(name: "Desk", type: "_apxtest._tcp", txtRecord: NWTXTRecord(record))
    l.stateUpdateHandler = { [weak self] in self?.show("listener", "\($0)") }
    l.serviceRegistrationUpdateHandler = { [weak self] change in
      if case .add(.service(let name, _, _, _)) = change { self?.show("registered", name) }
      if case .remove(.service(let name, _, _, _)) = change { self?.show("withdrawn", name) }
    }
    l.newConnectionHandler = { [weak self] c in
      self?.peers.append(c)
      c.start(queue: .main)
      c.receive(minimumIncompleteLength: 1, maximumLength: 100) { data, _, _, _ in
        c.send(content: Data("hello \(String(decoding: data ?? Data(), as: UTF8.self))".utf8), completion: .idempotent)
      }
    }
    listener = l
    l.start(queue: .main)
  }
  func connect() {
    guard let r = browser?.browseResults.first(where: { _ in true }) else { return show("answer", "nobody there") }
    let c = NWConnection(to: r.endpoint, using: .tcp)
    connection = c
    c.stateUpdateHandler = { [weak self] in if case .failed(let e) = $0 { self?.show("answer", "\(e)") } }
    c.start(queue: .main)
    c.send(content: Data("neighbour".utf8), completion: .idempotent)
    c.receive(minimumIncompleteLength: 1, maximumLength: 100) { [weak self] data, _, _, _ in
      if let data { self?.show("answer", String(decoding: data, as: UTF8.self)) }
    }
  }

  // ---- NSNetService ----
  func publish() {
    let s = NetService(domain: "", type: "_apxold._tcp.", name: "Lamp", port: 0)
    s.delegate = self
    s.setTXTRecord(NetService.data(fromTXTRecord: ["k": Data("v".utf8)]))
    old = s
    s.publish(options: .listenForConnections)
  }
  func oldBrowse() {
    let b = NetServiceBrowser()
    b.delegate = self
    oldBrowser = b
    b.searchForServices(ofType: "_apxold._tcp.", inDomain: "")
  }
  func netServiceDidPublish(_ s: NetService) { show("old", "published \(s.name) \(s.port > 0)") }
  func netService(_ s: NetService, didNotPublish e: [String: NSNumber]) { show("old", "not \(e[NetService.errorCode] ?? 0)") }
  func netServiceDidStop(_ s: NetService) { show("old", "stopped") }
  func netService(_ s: NetService, didAcceptConnectionWith input: InputStream, outputStream: OutputStream) {
    streams += [input, outputStream]
    outputStream.schedule(in: .main, forMode: .default)
    outputStream.open()
    _ = outputStream.write(Array("lit".utf8), maxLength: 3)
  }
  func netServiceBrowser(_ b: NetServiceBrowser, didNotSearch e: [String: NSNumber]) { show("old near", "not \(e[NetService.errorCode] ?? 0)") }
  func netServiceBrowser(_ b: NetServiceBrowser, didFind s: NetService, moreComing: Bool) {
    found.append(s)
    show("old near", found.map(\.name).joined(separator: ", "))
    s.delegate = self
    s.resolve(withTimeout: 5)
  }
  func netServiceBrowser(_ b: NetServiceBrowser, didRemove s: NetService, moreComing: Bool) {
    found.removeAll { $0 == s }
    show("old near", found.isEmpty ? "nobody" : found.map(\.name).joined(separator: ", "))
  }
  func netServiceDidResolveAddress(_ s: NetService) {
    let k = NetService.dictionary(fromTXTRecord: s.txtRecordData() ?? Data())["k"].map { String(decoding: $0, as: UTF8.self) }
    show("resolved", "\(s.name) \(s.type) \(s.domain) \(s.addresses?.count ?? 0) \(k ?? "-")")
    var input: InputStream?
    guard s.getInputStream(&input, outputStream: nil), let input else { return show("light", "no stream") }
    input.delegate = self
    input.schedule(in: .main, forMode: .default)
    input.open()
    streams.append(input)
  }
  func netService(_ s: NetService, didNotResolve e: [String: NSNumber]) { show("resolved", "not \(e[NetService.errorCode] ?? 0)") }
  func stream(_ s: Stream, handle e: Stream.Event) {
    guard e == .hasBytesAvailable, let input = s as? InputStream else { return }
    var b = [UInt8](repeating: 0, count: 10)
    let n = input.read(&b, maxLength: 10)
    show("light", String(decoding: b.prefix(max(0, n)), as: UTF8.self))
  }
}
