// WebSockets as an app uses them, against server.py: URLSessionWebSocketTask, and Network's NWProtocolWebSocket on both sides.
import Foundation
import Network

setvbuf(stdout, nil, _IOLBF, 0)
nonisolated(unsafe) var passed = 0, failed = 0
let counting = NSLock()
func expect<T: Equatable>(_ got: T, _ want: T, _ what: String, line: Int = #line) {
  counting.withLock {
    if got == want { passed += 1 } else { failed += 1; print("FAIL \(line) \(what): got \(got), not \(want)") }
  }
}
let env = ProcessInfo.processInfo.environment
let plain = env["SOCKETS_PLAIN"] ?? "", secure = env["SOCKETS_TLS"] ?? "", untrusted = env["SOCKETS_UNTRUSTED"] ?? "", only = env["SOCKETS_ONLY"] ?? ""
func url(_ base: String, _ path: String) -> URL { URL(string: base + path)! }
func show(_ m: URLSessionWebSocketTask.Message) -> String {
  switch m {
  case .string(let s): return "s:" + s
  case .data(let d): return "d:" + String(decoding: d.prefix(20), as: UTF8.self) + (d.count > 20 ? "(\(d.count))" : "")
  @unknown default: return "?"
  }
}
func show(_ e: any Error) -> String { "\((e as NSError).domain) \((e as NSError).code)" }
func received(_ t: URLSessionWebSocketTask) async -> String { do { return show(try await t.receive()) } catch { return show(error) } }

final class Witness: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private var all: [String] = []
  private func add(_ s: String) { lock.withLock { all.append(s) } }
  var events: [String] { lock.withLock { all } }
  func urlSession(_ s: URLSession, webSocketTask t: URLSessionWebSocketTask, didOpenWithProtocol p: String?) { add("open \(p ?? "-")") }
  func urlSession(_ s: URLSession, webSocketTask t: URLSessionWebSocketTask, didCloseWith c: URLSessionWebSocketTask.CloseCode, reason: Data?) {
    add("close \(c.rawValue) \(reason.map { String(decoding: $0, as: UTF8.self) } ?? "-")")
  }
  func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: (any Error)?) { add("end \(e.map { show($0) } ?? "-")") }
  func atEnd() async -> [String] {
    for _ in 0..<1000 where !(events.last ?? "").hasPrefix("end") { try? await Task.sleep(nanoseconds: 10_000_000) }
    return events
  }
}

func sessions() async {
  let session = URLSession(configuration: .ephemeral)
  func task(_ path: String, _ base: String = plain) -> URLSessionWebSocketTask {
    let t = session.webSocketTask(with: url(base, path))
    t.resume()
    return t
  }
  // Back what was sent, in order, of all sizes a length can be written in
  var t = task("/echo")
  let long = String(repeating: "0123456789", count: 20)
  for m in ["", "hello", "gr\u{fc}\u{df}e \u{1f600}", long] {
    try? await t.send(.string(m))
    expect(await received(t), "s:" + m, "an echo")
  }
  for n in [0, 125, 126, 65535, 65536, 300_000] {
    try? await t.send(.data(Data(repeating: 97, count: n)))
    expect(await received(t), n > 20 ? "d:" + String(repeating: "a", count: 20) + "(\(n))" : "d:", "\(n) bytes")
  }
  let pong: String = await withCheckedContinuation { done in t.sendPing { done.resume(returning: $0.map { show($0) } ?? "pong") } }
  expect(pong, "pong", "a ping's answer")
  t.cancel(with: .goingAway, reason: Data("tired".utf8))
  expect(await received(t), "NSURLErrorDomain -999", "a receive after the end")
  expect(t.closeCode, .goingAway, "its own code")
  // What the server begins with, also in the packet of its answer
  expect(await received(task("/early")), "s:early", "a message with the handshake")
  expect(await received(task("/fragments")), "s:a\u{20ac}!", "fragments with a ping between them")
  t = task("/bytewise")
  expect(await received(t) + " " + received(t), "d:slowly s:done", "byte by byte")
  t = task("/ping")
  expect(await received(t), "s:pong came", "pings are answered")
  t = task("/moved")
  try? await t.send(.string("there"))
  expect(await received(t), "s:there", "a redirection is followed")
  for path in ["/plain", "/forged"] { expect(await received(task(path)), "NSURLErrorDomain -1011", path) }
  expect(await received(task("/reserved")), "NSPOSIXErrorDomain \(EPROTO)", "a bit nobody agreed on")
  expect(await received(task("/badtext")), "NSPOSIXErrorDomain \(EPROTO)", "a text that is no UTF-8")
  expect(await received(task("/drop")), "NSURLErrorDomain -1005", "a connection that ends in a frame")
  t = session.webSocketTask(with: url(plain, "/big"))
  expect(t.maximumMessageSize, 1 << 20, "the limit")
  t.maximumMessageSize = 99_999
  t.resume()
  expect(await received(t), "NSPOSIXErrorDomain \(EMSGSIZE)", "more than the limit")
}

/// What `body` gives, or "nothing" when it takes too long: a wait that never ends would say less.
func within(_ seconds: Double, _ body: @escaping @Sendable () async -> String) async -> String {
  await withCheckedContinuation { done in
    let once = Once()
    Task { let s = await body(); if once.first() { done.resume(returning: s) } }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { if once.first() { done.resume(returning: "nothing") } }
  }
}
final class Once: @unchecked Sendable {
  private let lock = NSLock()
  private var done = false
  func first() -> Bool { lock.withLock { defer { done = true }; return !done } }
}
/// Servers that never pause: the app is still heard, and what nobody takes does not pile up.
func floods() async {
  let session = URLSession(configuration: .ephemeral)
  for path in ["/pings", "/empties"] {
    let t = session.webSocketTask(with: url(plain, path))
    t.resume()
    expect(await within(10) { do { try await t.send(.string("hello")); return "sent" } catch { return show(error) } }, "sent", "URLSession sends, \(path)")
    if path == "/pings" {
      expect(await within(10) { await received(t) }, "s:pong seen", "URLSession answered during the flood")
    }
    if path == "/empties" {
      try? await Task.sleep(nanoseconds: 4_000_000_000)  // the server finds that no more is taken
      expect(await within(10) { await received(t) }, "s:", "an empty message")
    }
    let started = Date()
    async let end = within(10) { while true { let s = await received(t); if s != "s:" { return s } } }
    t.cancel(with: .normalClosure, reason: nil)
    expect(await end, "NSURLErrorDomain -999", "URLSession ends, \(path)")
    expect(Date().timeIntervalSince(started) < 8, true, "in time")

    let l = connect(path)
    expect(await within(10) { await l.send(.text, "hello").map { "\($0)" } ?? "sent" }, "sent", "Network sends, \(path)")
    if path == "/empties" {
      try? await Task.sleep(nanoseconds: 4_000_000_000)
      expect(await within(10) { await l.line() }, "text ", "an empty message")
    }
    if path == "/pings" {
      expect(await within(10) { await l.line() }, "text pong seen", "Network answered during the flood")
    }
    expect(await l.settled(), "ready", "it is there")
    l.connection.cancel()
    expect(await within(10) { await l.settled() }, "cancelled", "Network ends, \(path)")
  }
  // The same without a web socket
  let parts = plain.split(separator: ":"), c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(String(parts.last!))!, using: .tcp), l = Line(c)
  c.send(content: Data("GET /stream HTTP/1.1\r\n\r\n".utf8), completion: .idempotent)
  async let all = within(10) { await withCheckedContinuation { done in c.receiveMessage { _, _, _, e in done.resume(returning: e.map { "\($0)" } ?? "all") } } }
  expect(await l.settled(), "ready", "a stream")
  try? await Task.sleep(nanoseconds: 300_000_000)
  c.cancel()
  expect(await all, "\(NWError.posix(.ECANCELED))", "a stream without an end")
}

func delegates() async {
  func run(_ path: String, _ protocols: [String] = [], _ body: (URLSessionWebSocketTask) async -> Void) async -> [String] {
    let w = Witness(), session = URLSession(configuration: .ephemeral, delegate: w, delegateQueue: nil)
    let t = protocols.isEmpty ? session.webSocketTask(with: url(plain, path)) : session.webSocketTask(with: url(plain, path), protocols: protocols)
    t.resume()
    await body(t)
    let all = await w.atEnd()
    session.invalidateAndCancel()
    return all
  }
  expect(await run("/close", ["v1", "v2"]) { t in
    expect(await received(t), "s:last", "what came before the close")
    expect(await received(t), "NSPOSIXErrorDomain \(ENOTCONN)", "after the close")
    expect(t.closeCode.rawValue, 4001, "the server's code")
    expect(t.closeReason, Data("enough".utf8), "the server's reason")
  }, ["open v2", "close 4001 enough", "end -"], "closed by the server")
  expect(await run("/nocode") { _ = await received($0) }, ["open -", "close 1005 ", "end -"], "closed without a code")
  expect(await run("/echo") { t in
    try? await t.send(.string("x"))
    _ = await received(t)
    t.cancel(with: .normalClosure, reason: nil)
  }, ["open -", "close 1000 -", "end -"], "closed by the app")
  let start = Date()
  expect(await run("/deaf") { t in
    try? await t.send(.string("x"))
    t.cancel(with: .normalClosure, reason: nil)
  }.last, "end NSURLErrorDomain -999", "closed by the app, and nobody answers")
  expect(Date().timeIntervalSince(start) < 4.5, true, "the wait for an answer has an end")

  var r = URLRequest(url: url(plain.replacingOccurrences(of: "ws:", with: "http:"), "/headers"))
  r.setValue("yes", forHTTPHeaderField: "X-App")
  r.setValue("https://a.test", forHTTPHeaderField: "Origin")
  r.setValue("sid=7", forHTTPHeaderField: "Cookie")
  let t = URLSession.shared.webSocketTask(with: r)
  t.resume()
  expect(await received(t), "s:https://a.test yes sid=7 None", "headers of the app's request")
  expect((t.response as? HTTPURLResponse)?.statusCode, 101, "the answer")
  expect((t.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Server"), "ours", "a header of the answer")
  t.cancel()
}
func secureSessions() async {
  let session = URLSession(configuration: .ephemeral)
  let t = session.webSocketTask(with: url(secure, "/echo"))
  t.resume()
  try? await t.send(.string("secret"))
  expect(await received(t), "s:secret", "over TLS")
  t.cancel(with: .normalClosure, reason: nil)
  let bad = session.webSocketTask(with: url(untrusted, "/echo"))
  bad.resume()
  expect(await received(bad), "NSURLErrorDomain -1202", "a certificate nobody trusts")
}

// ---- Network ----
/// A connection whose events come one after the other.
final class Line: @unchecked Sendable {
  let connection: NWConnection
  private let queue = DispatchQueue(label: "line"), states: AsyncStream<NWConnection.State>
  init(_ c: NWConnection) {
    connection = c
    var out: AsyncStream<NWConnection.State>.Continuation!
    states = AsyncStream { out = $0 }
    let sink = out!
    c.stateUpdateHandler = { sink.yield($0) }
    c.start(queue: queue)
  }
  func settled() async -> String {
    for await s in states {
      switch s {
      case .ready: return "ready"
      case .failed(let e): return "failed \(e)"
      case .cancelled: return "cancelled"
      default: continue
      }
    }
    return "?"
  }
  func next() async -> (Data?, NWProtocolWebSocket.Metadata?, NWError?) {
    await withCheckedContinuation { done in
      connection.receiveMessage { data, context, complete, error in
        done.resume(returning: (data, context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata, error))
      }
    }
  }
  func line() async -> String {
    let (data, m, error) = await next()
    if let error { return "\(error)" }
    guard let m, let data else { return "?" }
    return "\(m.opcode) \(String(decoding: data.prefix(20), as: UTF8.self))" + (m.opcode == .close ? " \(m.closeCode)" : "")
  }
  func send(_ opcode: NWProtocolWebSocket.Opcode, _ text: String, complete: Bool = true, _ set: (NWProtocolWebSocket.Metadata) -> Void = { _ in }) async -> NWError? {
    let m = NWProtocolWebSocket.Metadata(opcode: opcode)
    set(m)
    let context = NWConnection.ContentContext(identifier: "m", metadata: [m])
    return await withCheckedContinuation { done in
      connection.send(content: Data(text.utf8), contentContext: context, isComplete: complete, completion: .contentProcessed { done.resume(returning: $0) })
    }
  }
}
func parameters(tls: Bool = false, _ set: (NWProtocolWebSocket.Options) -> Void = { _ in }) -> NWParameters {
  let p: NWParameters = tls ? .tls : .tcp, o = NWProtocolWebSocket.Options()
  o.autoReplyPing = true
  set(o)
  p.defaultProtocolStack.applicationProtocols.insert(o, at: 0)
  return p
}
func connect(_ path: String, _ base: String = plain, _ set: (NWProtocolWebSocket.Options) -> Void = { _ in }) -> Line {
  Line(NWConnection(to: .url(url(base, path)), using: parameters(tls: base.hasPrefix("wss"), set)))
}
func establishment(_ connection: NWConnection) async -> NWConnection.EstablishmentReport? {
  await withCheckedContinuation { done in
    connection.requestEstablishmentReport(queue: .global()) { done.resume(returning: $0) }
  }
}
func collect(_ pending: NWConnection.PendingDataTransferReport) async -> NWConnection.DataTransferReport {
  await withCheckedContinuation { done in pending.collect(queue: .global()) { done.resume(returning: $0) } }
}
func connections() async {
  let l = connect("/echo") { $0.setSubprotocols(["v1", "v2"]) }
  expect(await l.send(.text, "early"), nil, "a message from before it is ready")
  expect(await l.settled(), "ready", "a connection")
  let (data, m, _) = await l.next()
  expect(data, Data("early".utf8), "its echo")
  expect(m?.opcode, .text, "its kind")
  expect(m?.selectedSubprotocol, "v2", "the protocol")
  expect(m?.additionalServerHeaders?.first { $0.0 == "X-Server" }?.1, "ours", "a header of the answer")
  _ = await l.send(.binary, "a", complete: false)
  _ = await l.send(.cont, "b", complete: false)
  _ = await l.send(.cont, "c")
  expect(await l.line(), "binary abc", "a message in parts")
  let pong: NWError? = await withCheckedContinuation { done in
    Task { _ = await l.send(.ping, "hey") { $0.setPongHandler(.global()) { done.resume(returning: $0) } } }
  }
  expect(pong, nil, "a pong")
  _ = await l.send(.close, "bye") { $0.closeCode = .protocolCode(.goingAway) }
  expect(await l.line(), "close  protocolCode(Network.NWProtocolWebSocket.CloseCode.Defined.goingAway)", "the answer to a close")
  expect(await l.line(), "\(NWError.posix(.ENOTCONN))", "after the close")
  l.connection.cancel()
  expect(await l.settled(), "cancelled", "the end")

  expect(await connect("/fragments").line(), "text a\u{20ac}!", "fragments")
  let deaf = connect("/ping") { $0.autoReplyPing = false }
  expect(await deaf.line(), "ping there?", "a ping that the app answers")
  _ = await deaf.send(.pong, "there?")
  expect(await deaf.line(), "text pong came", "its answer")
  let closed = connect("/close")
  expect(await closed.line(), "text last", "before a close")
  expect(await closed.line(), "close enough privateCode(4001)", "a close")
  expect(await closed.send(.text, "late"), .posix(.ENOTCONN), "a message after the server's close")
  let left = connect("/echo")
  _ = await left.send(.close, "")
  expect(await left.send(.text, "late"), .posix(.ENOTCONN), "a message after its own close")
  for path in ["/plain", "/forged"] { expect(await connect(path).settled(), "failed \(NWError.posix(.ECONNABORTED))", path) }
  for path in ["/reserved", "/badtext"] {
    let bad = connect(path)
    expect(await bad.settled(), "ready", path)
    expect(await bad.settled(), "failed \(NWError.posix(.EPROTO))", path)
  }
  let big = connect("/big") { $0.maximumMessageSize = 99_999 }
  expect(await big.line(), "\(NWError.posix(.EMSGSIZE))", "more than the limit")
  let safe = connect("/echo", secure)
  let encrypted = await establishment(safe.connection)
  expect(encrypted?.handshakes.map { $0.definition }, [NWProtocolTCP.definition, NWProtocolTLS.definition,
                                                    NWProtocolWebSocket.definition], "handshakes in order")
  expect(encrypted?.resolutions.first?.endpointCount ?? 0 > 0, true, "resolved localhost")
  let interval = safe.connection.startDataTransferReport()
  _ = await safe.send(.text, "secret")
  expect(await safe.line(), "text secret", "over TLS")
  let ws = await collect(interval).aggregatePathReport
  expect(ws.sentApplicationByteCount, 6, "web socket counts payload only")
  expect(ws.receivedApplicationByteCount, 6, "web socket counts delivered bytes")
  expect(ws.sentTransportByteCount, 12, "web socket counts client header and mask")
  expect(ws.receivedTransportByteCount, 8, "web socket counts server header")
  expect(await connect("/echo", untrusted).settled(), "failed \(NWError.tls(-9807))", "a certificate nobody trusts")
}
/// The app as a server: for itself by both of its ways in.
func listeners() async throws {
  let p = parameters { o in
    o.setClientRequestHandler(.global()) { protocols, headers in
      let ok = headers.contains { $0.name == "X-Key" && $0.value == "7" }
      return .init(status: ok ? .accept : .reject, subprotocol: protocols.last, additionalHeaders: [("X-Server", "app")])
    }
  }
  let listener = try NWListener(using: p), queue = DispatchQueue(label: "server")
  listener.newConnectionLimit = 3
  listener.newConnectionHandler = { peer in
    func pass() {
      peer.receiveMessageDiscontiguous { bytes, context, _, error in
        let data = bytes.map { Data($0) }
        guard error == nil, let m = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata, m.opcode != .close else { return }
        if data == Data("go".utf8) {
          let close = NWProtocolWebSocket.Metadata(opcode: .close)
          close.closeCode = .applicationCode(3000)
          peer.send(content: Data("gone".utf8), contentContext: .init(identifier: "close", metadata: [close]), completion: .idempotent)
        } else { peer.send(content: data, contentContext: .init(identifier: "echo", metadata: [m]), completion: .idempotent) }
        pass()
      }
    }
    pass()
    peer.start(queue: queue)
  }
  let port: UInt16 = await withCheckedContinuation { done in
    listener.stateUpdateHandler = { if case .ready = $0 { done.resume(returning: listener.port!.rawValue) } }
    listener.start(queue: queue)
  }
  let base = "ws://127.0.0.1:\(port)"
  let l = connect("/", base) { $0.setSubprotocols(["a", "b"]); $0.setAdditionalHeaders([("X-Key", "7")]) }
  _ = await l.send(.text, "to myself")
  let (data, m, _) = await l.next()
  expect(data, Data("to myself".utf8), "a server of the app's")
  expect(m?.selectedSubprotocol, "b", "the protocol it chose")
  expect(m?.additionalServerHeaders?.first?.1, "app", "a header it added")
  _ = await l.send(.text, "go")
  expect(await l.line(), "close gone applicationCode(3000)", "a close of its")
  expect(await connect("/", base).settled(), "failed \(NWError.posix(.ECONNABORTED))", "a client it refuses")
  var r = URLRequest(url: url(base, "/"))
  r.setValue("7", forHTTPHeaderField: "X-Key")
  let t = URLSession.shared.webSocketTask(with: r)
  t.resume()
  try await t.send(.string("both"))
  expect(await received(t), "s:both", "URLSession to Network")
  t.cancel(with: .normalClosure, reason: nil)
  expect(listener.newConnectionLimit, 0, "three incoming connections consumed the limit")
  listener.cancel()
}

// A length-prefixed byte stream. A large body has to survive multiple socket reads.
final class LengthFrame: NWProtocolFramerImplementation {
  static let label = "length-prefix"
  static let definition = NWProtocolFramer.Definition(implementation: LengthFrame.self)
  required init(framer: NWProtocolFramer.Instance) {}
  func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
    expect(framer.options["marker"] as? Int, 42, "copied framer options")
    expect(framer.local != nil && framer.remote != nil, true, "endpoints during handshake")
    framer.scheduleWakeup(wakeupTime: .milliseconds(1))
    return .willMarkReady
  }
  func wakeup(framer: NWProtocolFramer.Instance) {
    framer.async { framer.markReady() }
  }
  func handleInput(framer: NWProtocolFramer.Instance) -> Int {
    var length: Int?
    _ = framer.parseInput(minimumIncompleteLength: 4, maximumLength: 4) { bytes, _ in
      guard let bytes, bytes.count == 4 else { return 0 }
      length = bytes.reduce(0) { $0 * 256 + Int($1) }
      return 4
    }
    guard let length else { return 4 }
    if length == Int(UInt32.max) { framer.markFailed(error: nil); return 4 }
    let message = NWProtocolFramer.Message(instance: framer)
    message["size"] = length
    if length == 0 { framer.deliverInput(data: Data(), message: message, isComplete: true) }
    else { _ = framer.deliverInputNoCopy(length: length, message: message, isComplete: true) }
    return 4
  }
  func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message, messageLength n: Int, isComplete: Bool) {
    var length = (message["close"] as? Bool == true ? UInt32.max : UInt32(n)).bigEndian
    withUnsafeBytes(of: &length) { framer.writeOutput(data: Array($0)) }
    if n > 0 {
      _ = framer.parseOutput(minimumIncompleteLength: 1, maximumLength: 1) { bytes, _ in
        expect(bytes?.count, 1, "inspect outgoing first byte")
        return 0
      }
    }
    do { try framer.writeOutputNoCopy(length: n) }
    catch { framer.markFailed(error: .posix(.EINVAL)) }
  }
  func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
  func cleanup(framer: NWProtocolFramer.Instance) {}
}

func framingChecks() async throws {
  let options = NWProtocolFramer.Options(definition: LengthFrame.definition)
  options["marker"] = 42
  let p = NWParameters.tcp
  p.defaultProtocolStack.applicationProtocols = [options]
  let server = try NWListener(using: p)
  let queue = DispatchQueue(label: "framer test")
  defer { server.cancel() }
  server.newConnectionHandler = { peer in
    peer.start(queue: queue)
    for index in 0..<3 {
      peer.receiveMessage { bytes, context, complete, error in
        guard let bytes, let context, error == nil else { peer.cancel(); return }
        expect(complete, true, "one complete message")
        let m = context.protocolMetadata(definition: LengthFrame.definition) as? NWProtocolFramer.Message
        expect(m?["size"] as? Int, bytes.count, "received frame metadata")
        peer.send(content: bytes, completion: .idempotent)
        if index == 2 {
          let end = NWProtocolFramer.Message(definition: LengthFrame.definition)
          end["close"] = true
          peer.send(content: Data(), contentContext: .init(identifier: "close", metadata: [end]), completion: .idempotent)
        }
      }
    }
  }
  let port: NWEndpoint.Port = await withCheckedContinuation { done in
    server.stateUpdateHandler = { if case .ready = $0 { done.resume(returning: server.port!) } }
    server.start(queue: queue)
  }
  let client = NWConnection(host: "127.0.0.1", port: port, using: p)
  options["marker"] = 0
  let full = client.startDataTransferReport()
  client.start(queue: queue)
  defer { client.cancel() }
  let messages = [Data([0, 1, 2]), Data(), Data(repeating: 123, count: 70000)]
  for payload in messages { client.send(content: payload, completion: .idempotent) }
  for payload in messages {
    let reply: Data? = await withCheckedContinuation { done in
      client.receiveMessage { data, _, _, _ in done.resume(returning: data) }
    }
    expect(reply == payload, true, "framed echo of \(payload.count) bytes")
  }
  let graceful: Bool = await withCheckedContinuation { done in
    client.receiveMessage { bytes, context, complete, error in
      done.resume(returning: bytes == nil && context?.isFinal == true && complete && error == nil)
    }
  }
  expect(graceful, true, "protocol close after buffered messages")
  let completed = await collect(full)
  let path = completed.aggregatePathReport
  expect(completed.pathReports.count, 1, "single interface")
  expect(path.interface.type, .loopback, "reported transfer path")
  expect(path.sentApplicationByteCount, 70003, "payload excludes headers")
  expect(path.receivedApplicationByteCount, 70003, "received payload excludes headers")
  expect(path.sentTransportByteCount, 70015, "three length prefixes")
  expect(path.receivedTransportByteCount, 70019, "echoes and close marker")
  expect(completed.duration > 0, true, "monotonic interval")
  expect(await collect(full).duration, completed.duration, "collection stops interval")
  let later = client.startDataTransferReport()
  expect(await collect(later).aggregatePathReport.sentApplicationByteCount, 0, "independent interval")
}

// The listening socket must route replies and further datagrams by sender, even when the app
// takes the first message later. Keep one peer alive while its sibling and the listener stop.
func datagramListener(_ host: NWEndpoint.Host) async throws {
  let queue = DispatchQueue(label: "datagram listener")
  let p = NWParameters.udp
  p.requiredLocalEndpoint = .hostPort(host: host, port: .any)
  (p.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.shouldCalculateReceiveTime = true
  let server = try NWListener(using: p)
  let (states, state) = AsyncStream<NWListener.State>.makeStream()
  let (arrivals, accepted) = AsyncStream<NWConnection>.makeStream()
  var events = states.makeAsyncIterator(), peers = arrivals.makeAsyncIterator()
  server.newConnectionLimit = 2
  server.stateUpdateHandler = { state.yield($0) }
  server.newConnectionHandler = { accepted.yield($0) }
  server.start(queue: queue)
  defer { server.cancel() }
  expect(await events.next(), .ready, "UDP listener ready on \(host)")
  guard let port = server.port else { return }
  let bound = NWParameters.udp
  let source: NWEndpoint.Host = host == "127.0.0.1" ? "127.0.0.2" : "::1"
  bound.requiredLocalEndpoint = .hostPort(host: source, port: .any)
  let a = NWConnection(host: host, port: port, using: bound)
  let b = NWConnection(host: host, port: port, using: .udp)
  a.start(queue: queue)
  b.start(queue: queue)
  defer { a.cancel(); b.cancel() }
  a.send(content: Data(), completion: .idempotent)
  a.send(content: Data([2]), completion: .idempotent)
  guard let first = await peers.next() else { return }
  b.send(content: Data([3]), completion: .idempotent)
  guard let second = await peers.next() else { return }
  let report = first.startDataTransferReport()
  first.start(queue: queue)
  second.start(queue: queue)
  defer { first.cancel(); second.cancel() }
  func read(_ c: NWConnection, _ want: Data, inbound: Bool = true) async {
    let payload: Data? = await withCheckedContinuation { done in
      c.receiveMessage { data, context, complete, error in
        expect(context?.protocolMetadata(definition: NWProtocolUDP.definition) is NWProtocolUDP.Metadata, true, "datagram metadata")
        if inbound {
          let ip = context?.protocolMetadata(definition: NWProtocolIP.definition) as? NWProtocolIP.Metadata
          expect((ip?.receiveTime ?? 0) > 0, true, "datagram arrival time")
        }
        done.resume(returning: complete && error == nil ? data : nil)
      }
    }
    expect(payload, want, "UDP message from \(c.endpoint)")
  }
  await read(second, Data([3]))
  await read(first, Data())
  await read(first, Data([2]))
  expect(first.endpoint, a.currentPath?.localEndpoint, "sender A")
  if case .hostPort(let address, _) = first.endpoint { expect(address, source, "bound UDP source") }
  expect(second.endpoint, b.currentPath?.localEndpoint, "sender B")
  expect(first.currentPath?.remoteEndpoint, first.endpoint, "accepted remote endpoint")
  expect(first.currentPath?.localEndpoint, a.currentPath?.remoteEndpoint, "listener port")
  expect(server.newConnectionLimit, 0, "only new peers consume the limit")
  first.send(content: Data([4]), completion: .idempotent)
  second.send(content: Data(), completion: .idempotent)
  await read(b, Data(), inbound: false)
  await read(a, Data([4]), inbound: false)
  let path = await collect(report).aggregatePathReport
  expect(path.receivedIPPacketCount, 2, "separate UDP peer counters")
  expect(path.sentIPPacketCount, 1, "UDP reply counter")
  func send(_ c: NWConnection, _ data: Data?, _ context: NWConnection.ContentContext, complete: Bool) async -> NWError? {
    await withCheckedContinuation { done in
      c.send(content: data, contentContext: context, isComplete: complete,
             completion: .contentProcessed { done.resume(returning: $0) })
    }
  }
  let left = NWConnection.ContentContext(identifier: "left")
  let right = NWConnection.ContentContext(identifier: "right")
  let large = Data(repeating: 42, count: 32768)
  let grouped = first.startDataTransferReport()
  expect(await send(first, large, left, complete: false), nil, "buffer first fragment")
  expect(await send(first, Data([8]), right, complete: false), nil, "interleaved fragment")
  expect(await send(first, Data([9]), right, complete: true), nil, "finish second message first")
  await read(a, Data([8, 9]), inbound: false)
  expect(await send(first, nil, left, complete: true), nil, "nil ends a datagram")
  await read(a, large, inbound: false)
  let traffic = await collect(grouped).aggregatePathReport
  expect(traffic.sentIPPacketCount, 2, "count complete datagrams, not fragments")
  expect(traffic.sentApplicationByteCount, 32770, "all fragment bytes")
  let oversized = Data(repeating: 0, count: a.maximumDatagramSize + 1)
  expect(await send(a, oversized, .defaultMessage, complete: true), .posix(.EMSGSIZE), "reject oversized datagram")
  expect(await send(a, large, .defaultMessage, complete: true), nil, "send after oversized datagram")
  await read(first, large)
  let rejected = a.startDataTransferReport()
  expect(await send(a, large, left, complete: false), nil, "start multipart datagram")
  expect(await send(a, large, left, complete: false), .posix(.EMSGSIZE), "reject combined size")
  expect(await send(a, Data([1]), left, complete: false), .posix(.EMSGSIZE), "reject intermediate piece")
  expect(await send(a, Data([2]), left, complete: true), .posix(.EMSGSIZE), "discard final piece")
  expect(await collect(rejected).aggregatePathReport.sentIPPacketCount, 0, "no truncated packet sent")
  expect(await send(a, Data([3]), left, complete: true), nil, "reuse context after failed message")
  await read(first, Data([3]))
  let slots = (0..<64).map { _ in NWConnection.ContentContext(identifier: "same label") }
  for slot in slots {
    expect(await send(a, Data([4]), slot, complete: false), nil, "reserve a message slot")
  }
  expect(await send(a, Data([5]), right, complete: false), .posix(.ENOBUFS), "no free slots")
  expect(await send(a, nil, slots[0], complete: true), nil, "free one slot")
  await read(first, Data([4]))
  expect(await send(a, Data([6]), right, complete: true), .posix(.ENOBUFS), "reject tail even with space")
  expect(await send(a, Data([7]), right, complete: true), nil, "reuse after slot rejection")
  await read(first, Data([7]))
  let (cancelled, sink) = AsyncStream<NWError?>.makeStream()
  var pending = cancelled.makeAsyncIterator()
  first.receiveMessage { _, _, _, error in sink.yield(error) }
  first.forceCancel()
  expect(await pending.next() ?? nil, .posix(.ECANCELED), "pending receive cancelled")
  server.newConnectionLimit = 1
  a.send(content: Data([7]), completion: .idempotent)
  guard let replacement = await peers.next() else { return }
  replacement.start(queue: queue)
  await read(replacement, Data([7]))
  expect(replacement !== first && replacement.endpoint == first.endpoint, true, "new flow after cancellation")
  expect(server.newConnectionLimit, 0, "replacement consumes the new slot")
  replacement.cancel()
  server.cancel()
  expect(await events.next(), .cancelled, "UDP listener stopped")
  b.send(content: Data([5]), completion: .idempotent)
  await read(second, Data([5]))
  second.send(content: Data([6]), completion: .idempotent)
  await read(b, Data([6]), inbound: false)
}

func datagramChecks() async {
  let port = NWEndpoint.Port(rawValue: UInt16(env["SOCKETS_UDP"]!)!)!
  let client = NWConnection(host: "127.0.0.1", port: port, using: .udp)
  let both = client.startDataTransferReport()
  client.start(queue: DispatchQueue(label: "datagram test"))
  defer { client.cancel() }
  let report = await establishment(client)
  expect(report?.handshakes.count, 0, "UDP has no transport handshake")
  for payload in [Data([1, 2, 3]), Data()] {
    let one = client.startDataTransferReport()
    client.send(content: payload, completion: .idempotent)
    let echo: Data? = await withCheckedContinuation { done in
      client.receiveMessage { bytes, _, complete, error in
        done.resume(returning: complete && error == nil ? bytes : nil)
      }
    }
    expect(echo, payload, "UDP reply including empty datagram")
    let path = await collect(one).aggregatePathReport
    expect(path.sentIPPacketCount, 1, "one datagram sent")
    expect(path.receivedIPPacketCount, 1, "one datagram received")
    expect(path.receivedApplicationByteCount, UInt64(payload.count), "UDP payload")
  }
  let total = await collect(both).aggregatePathReport
  expect(total.sentTransportByteCount, 3, "UDP transport byte total")
  expect(total.receivedIPPacketCount, 2, "overlapping report includes both packets")
}

func streamChecks() async throws {
  let queue = DispatchQueue(label: "stream checks")
  var idle: NWConnection? = NWConnection(host: "localhost", port: 1234, using: .tcp)
  weak var watched = idle
  let idleReport = idle!.startDataTransferReport()
  _ = await collect(idle!.startDataTransferReport()) // let the first snapshot finish on the serial queue
  idle = nil
  expect(watched == nil, true, "observing traffic does not keep a connection alive")
  expect(await collect(idleReport).pathReports.count, 0, "no path before start")
  let stopped = NWConnection(host: "localhost", port: 1234, using: .tcp)
  let cancelled: Bool = await withCheckedContinuation { done in
    stopped.requestEstablishmentReport(queue: queue) { done.resume(returning: $0 == nil) }
    stopped.cancel()
  }
  expect(cancelled, true, "cancel before ready resolves pending request")
  let blocked = NWParameters.tcp
  blocked.prohibitedInterfaceTypes = [.loopback]
  let refused = try NWListener(using: blocked)
  let denied: Bool = await withCheckedContinuation { done in
    refused.stateUpdateHandler = { state in
      switch state {
      case .failed(let e): done.resume(returning: e == .posix(.ENETUNREACH))
      case .ready: done.resume(returning: false)
      default: break
      }
    }
    refused.start(queue: queue)
  }
  expect(denied, true, "prohibited interface")
  refused.cancel()
  let p = NWParameters.tcp
  p.requiredInterfaceType = .loopback
  let listener = try NWListener(using: p)
  listener.newConnectionHandler = { peer in
    peer.start(queue: queue)
    peer.batch {
      peer.send(content: Data([1, 2]), completion: .idempotent)
      peer.batch { peer.send(content: Data([3]), completion: .contentProcessed { _ in peer.cancel() }) }
    }
  }
  let port: NWEndpoint.Port = await withCheckedContinuation { done in
    listener.stateUpdateHandler = { if case .ready = $0 { done.resume(returning: listener.port!) } }
    listener.start(queue: queue)
  }
  p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
  let conflict = NWConnection(host: "127.0.0.1", port: port, using: p)
  let failed: Bool = await withCheckedContinuation { done in
    conflict.stateUpdateHandler = { state in
      switch state {
      case .failed(let e): done.resume(returning: e == .posix(.EADDRINUSE))
      case .ready, .waiting: done.resume(returning: false)
      default: break
      }
    }
    conflict.start(queue: queue)
  }
  expect(failed, true, "required source port already in use")
  conflict.cancel()
  p.requiredLocalEndpoint = .hostPort(host: "127.0.0.2", port: .any)
  let client = NWConnection(host: "127.0.0.1", port: port, using: p)
  let (events, sink) = AsyncStream<Bool>.makeStream()
  client.viabilityUpdateHandler = { sink.yield($0) }
  client.pathUpdateHandler = { path in
    expect(path.usesInterfaceType(.loopback), true, "reported local path")
    expect(path.linkQuality, .unknown, "no radio metrics")
  }
  let pending = client.startDataTransferReport()
  let started: NWConnection.EstablishmentReport? = await withCheckedContinuation { done in
    client.requestEstablishmentReport(queue: queue) { done.resume(returning: $0) }
    client.start(queue: queue)
  }
  if case .hostPort(let source, _) = client.currentPath?.localEndpoint {
    expect(source, "127.0.0.2", "bound TCP source")
  }
  expect(started?.previousAttemptCount, 0, "first attempt")
  expect(started?.resolutions.count, 0, "numeric host needs no DNS")
  expect(started?.handshakes.first?.definition, NWProtocolTCP.definition, "direct TCP")
  let result: Data? = await withCheckedContinuation { done in
    client.receiveDiscontiguous(minimumIncompleteLength: 3, maximumLength: 3) { bytes, _, _, _ in
      done.resume(returning: bytes.map { Data($0) })
    }
  }
  expect(result, Data([1, 2, 3]), "nested batch to dispatch data")
  client.forceCancel()
  var seen: [Bool] = []
  for await value in events { seen.append(value); if !value { break } }
  expect(seen, [true, false], "viability from ready to cancellation")
  let stoppedReport = await collect(pending).aggregatePathReport
  expect(stoppedReport.receivedApplicationByteCount, 3, "counts survive cancellation")
  expect(stoppedReport.receivedTransportByteCount, 3, "TCP transport bytes survive close")
  if env["SOCKETS_TCP_INFO_SIZE"] == "4" {
    expect(stoppedReport.receivedIPPacketCount, 0, "four-byte TCP_INFO has no segment counts")
    expect(stoppedReport.transportSmoothedRTT, 0, "four-byte TCP_INFO has no RTT")
  } else {
    expect(stoppedReport.receivedIPPacketCount > 0, true, "TCP socket stats survive close")
  }
  listener.cancel()
}

setvbuf(stdout, nil, _IOLBF, 0)
Task {
  do {
    switch only {
    case "udp":
      try await datagramListener("127.0.0.1")
      try await datagramListener("::1")
    case "offline": expect(await received({ let t = URLSession.shared.webSocketTask(with: url(plain, "/echo")); t.resume(); return t }()), "NSURLErrorDomain -1009", "offline")
    case "proxy":
      await secureSessions()
      let t = URLSession.shared.webSocketTask(with: url("ws://allowed.test:" + plain.split(separator: ":").last!, "/echo"))
      t.resume()
      try await t.send(.string("through"))
      expect(await received(t), "s:through", "by the proxy")
      t.cancel()
      let port = plain.split(separator: ":").last!
      let l = connect("/echo", "ws://network.test:\(port)")
      expect(await within(10) { await l.settled() }, "ready", "Network by the proxy")
      let viaProxy = await establishment(l.connection)
      expect(viaProxy?.proxyConfigured, true, "configured proxy")
      expect(viaProxy?.usedProxy, true, "proxy tunnel")
      expect(viaProxy?.proxyEndpoint != nil, true, "proxy endpoint")
      expect(viaProxy?.resolutions.count, 0, "proxy resolves the name remotely")
      _ = await l.send(.text, "through")
      expect(await within(10) { await l.line() }, "text through", "a message of Network by the proxy")
      l.connection.cancel()
      let near = connect("/echo")
      expect(await within(10) { await near.settled() }, "ready", "loopback has no proxy")
      let bypass = await establishment(near.connection)
      expect(bypass?.proxyConfigured, true, "configured proxy on loopback")
      expect(bypass?.usedProxy, false, "loopback bypass")
      near.connection.cancel()
      let none = connect("/", "ws://none.test:\(port)")
      expect(await within(10) { await none.settled() }, "failed \(NWError.posix(.ECONNREFUSED))", "a place that the proxy refuses")
      let safe = connect("/echo", secure.replacingOccurrences(of: "localhost", with: "named.test"))
      expect(await within(20) { await safe.settled() }, "ready", "TLS by the proxy")
      _ = await safe.send(.text, "within")
      expect(await within(10) { await safe.line() }, "text within", "a message in TLS by the proxy")
      safe.connection.cancel()
      let untrusted = connect("/", secure.replacingOccurrences(of: "localhost", with: "other.test"))
      expect(await within(20) { await untrusted.settled() }, "failed \(NWError.tls(-9807))", "TLS by the proxy, for a name that is not in the certificate")
    case "flood": await floods()
    default:
      await sessions()
      await delegates()
      await secureSessions()
      await connections()
      try await listeners()
      await datagramChecks()
      try await streamChecks()
      try await framingChecks()
    }
  } catch { expect("\(error)", "", "no error") }
  print("DONE \(passed) passed, \(failed) failed")
  exit(0)
}
dispatchMain()
