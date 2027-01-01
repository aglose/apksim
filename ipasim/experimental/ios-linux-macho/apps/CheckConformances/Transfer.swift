// Values of Transferable types in item providers and by themselves, and the protocols under a connection.
import AppIntents
import AVFoundation
import CoreTransferable
import Darwin
import Foundation
import Network
import UniformTypeIdentifiers

private func same<T: Equatable>(_ got: T, _ want: T, line: Int = #line) { expect(got, want, line: line) }
private struct Note: Transferable, Codable, Equatable {
  var text: String
  static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: .json)
    DataRepresentation(exportedContentType: .html) { Data("<p>\($0.text)</p>".utf8) }.visibility(.ownProcess)
    ProxyRepresentation(exporting: \.text).suggestedFileName { $0.text + ".txt" }.exportingCondition { $0.text != "secret" }
  }
}
/// Its bytes come and go as files, whose names it keeps.
private struct Page: Transferable, Equatable {
  var name: String, text: String
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .plainText) { page in
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(page.name)
      try page.text.write(to: url, atomically: true, encoding: .utf8)
      return SentTransferredFile(url)
    } importing: { got in
      Page(name: got.file.lastPathComponent + (got.isOriginalFile ? " itself" : ""), text: try String(contentsOf: got.file, encoding: .utf8))
    }
  }
}
/// A file that is there already, which others may have or only a copy of.
private struct Kept: Transferable {
  var url: URL, open: Bool
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .plainText, shouldAllowToOpenInPlace: true) { SentTransferredFile($0.url, allowAccessingOriginalFile: $0.open) }
  }
}
/// Notes stand for these, with their conditions and names.
private struct Cover: Transferable {
  var text: String
  static var transferRepresentation: some TransferRepresentation { ProxyRepresentation(exporting: { Note(text: $0.text) }) }
}
private struct LateCover: Transferable {
  var text: String
  static var transferRepresentation: some TransferRepresentation {
    ProxyRepresentation(exporting: { c async throws -> Note in try await Task.sleep(nanoseconds: 1000); return Note(text: c.text) })
  }
}
private struct TwoNames: Transferable {
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .html) { _ in Data() }.suggestedFileName("never").exportingCondition { _ in false }
    DataRepresentation(exportedContentType: .json) { _ in Data() }.suggestedFileName("always")
  }
}
/// Takes for ever, both ways, and says when it was cancelled.
private struct Slow: Transferable {
  nonisolated(unsafe) static var ended = 0
  static func wait() async throws { do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { await MainActor.run { ended += 1 }; throw error } }
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(contentType: .json) { _ in try await wait(); return Data() } importing: { _ in try await wait(); return Slow() }
  }
}
private struct Picky: Transferable {
  static var transferRepresentation: some TransferRepresentation { DataRepresentation(importedContentType: .json) { _ in throw CocoaError(.coderInvalidValue) } }
}
private func load<T: Transferable>(_ type: T.Type, _ p: NSItemProvider) async throws -> T {
  try await withCheckedThrowingContinuation { k in _ = p.loadTransferable(type: type) { k.resume(with: $0) } }
}
private func throwing(_ body: () async throws -> Void, line: Int = #line) async { do { try await body(); fail("did not throw", #fileID, line) } catch { passed += 1 } }

@MainActor func checkProviders() async throws {
  typealias Length = AVAsyncProperty<AVAsset, CMTime>.Status
  expect(Length.loaded(.zero), .loaded(.zero))
  expect(Length.loaded(.zero) != .loaded(.invalid) && Length.loading != .notYetLoaded)
  let object = NSObject()
  expect(AVAsyncProperty<AVAsset, NSObject>.Status.loaded(object), .loaded(object))
  expect(AVPartialAsyncProperty<AVURLAsset>.sidecarURL.backDeployedKey, "sidecarURL")
  expect(AVPartialAsyncProperty<AVAsset>.constituentFileURLs.backDeployedKey, "constituentFileURLs")
  let p = NSItemProvider()
  p.register(Note(text: "hi"))
  expect(p.registeredTypeIdentifiers, ["public.json", "public.html", "public.utf8-plain-text"])
  expect(p.registeredContentTypes, [.json, .html, .utf8PlainText])
  expect(p.registeredContentTypes(conformingTo: .plainText), [.utf8PlainText])
  expect(p.suggestedName, "hi.txt")
  same(try await load(Note.self, p), Note(text: "hi"))
  same(try await load(String.self, p), "hi")
  await throwing { _ = try await load(Picky.self, p) }
  let secret = NSItemProvider()
  secret.register(Note(text: "secret"))
  expect(secret.registeredTypeIdentifiers, ["public.json", "public.html"])
  await throwing { _ = try await load(String.self, secret) }

  let files = NSItemProvider()
  files.register(Page(name: "one.txt", text: "first"))
  same(try await load(Page.self, files), Page(name: "one.txt", text: "first"))
  let html: Data? = await withCheckedContinuation { k in _ = p.loadDataRepresentation(for: .html) { data, _ in k.resume(returning: data) } }
  expect(html, Data("<p>hi</p>".utf8))
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("two.txt")
  try "second".write(to: url, atomically: true, encoding: .utf8)
  let place = NSItemProvider(contentsOf: url, contentType: .plainText, openInPlace: true)
  expect(place.registeredContentTypesForOpenInPlace, [.plainText])
  let inPlace: Bool = await withCheckedContinuation { k in
    _ = place.loadFileRepresentation(for: .plainText, openInPlace: true) { got, inPlace, _ in k.resume(returning: inPlace && got?.lastPathComponent == "two.txt") }
  }
  expect(inPlace)

  // The app's own file, or a copy
  for open in [true, false] {
    let p = NSItemProvider()
    p.register(Kept(url: url, open: open))
    expect(p.registeredContentTypesForOpenInPlace, [.plainText])
    let got: (URL?, Bool, String?) = await withCheckedContinuation { k in
      _ = p.loadFileRepresentation(for: .plainText, openInPlace: true) { u, inPlace, _ in k.resume(returning: (u, inPlace, u.flatMap { try? String(contentsOf: $0, encoding: .utf8) })) }
    }
    expect(got.0?.standardizedFileURL == url.standardizedFileURL, open)
    expect(got.1, open)
    expect(got.2, "second")
    same(try await load(Page.self, p).name, "two.txt")
  }
  // What another type stands for: its conditions, its names
  let cover = NSItemProvider(), hidden = NSItemProvider(), late = NSItemProvider(), names = NSItemProvider()
  cover.register(Cover(text: "hi"))
  hidden.register(Cover(text: "secret"))
  expect(cover.suggestedName, "hi.txt")
  expect(hidden.registeredTypeIdentifiers, ["public.json", "public.html"])
  late.register(LateCover(text: "secret"))
  same(try await load(Note.self, late), Note(text: "secret"))
  await throwing { _ = try await load(String.self, late) }
  names.register(TwoNames())
  expect(names.suggestedName, "always")
  // Made once, and answered somewhere else, however it ends
  nonisolated(unsafe) var made = 0
  let once = NSItemProvider()
  @Sendable func make() -> Page { made += 1; return Page(name: "once.txt", text: "once") }
  once.register(make())
  expect(made, 0)
  for _ in 0..<2 { same(try await load(Page.self, once).text, "once") }
  expect(made, 1)
  let here: Bool = await withCheckedContinuation { k in _ = NSItemProvider().loadTransferable(type: String.self) { _ in k.resume(returning: Thread.isMainThread) } }
  expect(!here)
  let direct = NSItemProvider()
  direct.registerFileRepresentation(for: .plainText, openInPlace: true) { done in done(url, false, nil); return nil }
  for open in [true, false] {
    let here: Bool = await withCheckedContinuation { k in
      _ = direct.loadFileRepresentation(for: .plainText, openInPlace: open) { _, _, _ in k.resume(returning: Thread.isMainThread) }
    }
    expect(!here)
  }
  // Cancelled: while the bytes are made, and while the value is
  let slow = NSItemProvider(), quick = NSItemProvider()
  slow.register(Slow())
  quick.registerDataRepresentation(for: .json) { done in done(Data(), nil); return nil }
  for (n, p) in [slow, quick].enumerated() {
    let failed: Bool = await withCheckedContinuation { k in
      let progress = p.loadTransferable(type: Slow.self) { r in if case .failure = r { k.resume(returning: true) } else { k.resume(returning: false) } }
      DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { progress.cancel() }
    }
    expect(failed)
    for _ in 0..<100 where Slow.ended == n { try await Task.sleep(nanoseconds: 20_000_000) }
    expect(Slow.ended, n + 1)
  }

  // By themselves
  if #available(iOS 18.2, *) {
    let n = Note(text: "a")
    same(try JSONDecoder().decode(Note.self, from: await n.exported(as: nil)), n)
    same(try await n.exported(as: .plainText), Data("a".utf8))
    await throwing { _ = try await n.exported(as: .png) }
    same(try await Note(importing: Data(#"{"text":"b"}"#.utf8), contentType: .json), Note(text: "b"))
    expect(n.suggestedFilename, "a.txt")
    expect(n.exportedContentTypes(), [.json, .utf8PlainText])
    expect(n.exportedContentTypes(.ownProcess), [.json, .html, .utf8PlainText])
    expect(Note(text: "secret").exportedContentTypes(.ownProcess), [.json, .html])
    expect(Note.importedContentTypes(), [.json])
    same(try await Page(importing: url, contentType: .plainText), Page(name: "two.txt itself", text: "second"))
    var gone: URL?
    let text = try await n.withExportedFile(contentType: .plainText) { gone = $0; return try String(contentsOf: $0, encoding: .utf8) }
    expect(text, "a")
    expect(gone.map { $0.lastPathComponent == "a.txt" && !FileManager.default.fileExists(atPath: $0.path) } ?? false)
  }
}

/// A socket of this process that sends each datagram back.
private func echo() -> UInt16 {
  let fd = socket(AF_INET, SOCK_DGRAM, 0)
  var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
  a.sin_family = sa_family_t(AF_INET)
  a.sin_addr.s_addr = inet_addr("127.0.0.1")
  withUnsafeMutablePointer(to: &a) { p in
    p.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(fd, $0, n); _ = getsockname(fd, $0, &n) }
  }
  Thread.detachNewThread {
    var bytes = [UInt8](repeating: 0, count: 2048), from = sockaddr_storage(), n = socklen_t(MemoryLayout<sockaddr_storage>.size)
    withUnsafeMutablePointer(to: &from) { p in
      p.withMemoryRebound(to: sockaddr.self, capacity: 1) { f in
        let got = recvfrom(fd, &bytes, bytes.count, 0, f, &n)
        _ = sendto(fd, bytes, got, 0, f, n)
      }
    }
    close(fd)
  }
  return UInt16(bigEndian: a.sin_port)
}

@MainActor func checkNetwork() async throws {
  let options = NWProtocolUDP.Options(), parameters = NWParameters(dtls: nil, udp: options)
  let ip = parameters.defaultProtocolStack.internetProtocol as! NWProtocolIP.Options
  ip.version = .v4
  ip.hopLimit = 33
  ip.shouldCalculateReceiveTime = true
  let copy = parameters.copy()
  ip.hopLimit = 34
  expect((copy.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.hopLimit, 33)
  let c = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: echo())!, using: copy)
  expect(c.metadata(definition: NWProtocolUDP.definition) == nil)
  await withCheckedContinuation { k in
    c.stateUpdateHandler = { if $0 == .ready { k.resume() } }
    c.start(queue: .global())
  }
  expect(c.metadata(definition: NWProtocolUDP.definition) is NWProtocolUDP.Metadata)
  expect(c.metadata(definition: NWProtocolTCP.definition) == nil)
  expect((Int32(3)..<256).contains { fd in
    var v: Int32 = 0, n = socklen_t(4)
    return getsockopt(fd, IPPROTO_IP, IP_TTL, &v, &n) == 0 && v == 33
  })
  c.send(content: Data("hello".utf8), completion: .idempotent)
  let (data, context): (Data?, NWConnection.ContentContext?) = await withCheckedContinuation { k in
    c.receiveMessage { data, context, _, _ in nonisolated(unsafe) let r = (data, context); k.resume(returning: r) }
  }
  expect(data, Data("hello".utf8))
  let got = context?.protocolMetadata(definition: NWProtocolIP.definition) as? NWProtocolIP.Metadata
  expect(got.map { $0.receiveTime > 0 && $0.receiveTime <= clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) } ?? false)
  let ipMeta = NWProtocolIP.Metadata()
  expect(ipMeta.ecn(.ect1) === ipMeta && ipMeta.ecn == .ect1)
  expect(ipMeta.serviceClass(.signaling) === ipMeta && ipMeta.serviceClass == .signaling)
  c.cancel()
  // The size of segments is agreed on when a connection begins: the other side sees it.
  let listener = socket(AF_INET, SOCK_STREAM, 0)
  var a = sockaddr_in(), n = socklen_t(MemoryLayout<sockaddr_in>.size)
  a.sin_family = sa_family_t(AF_INET)
  a.sin_addr.s_addr = inet_addr("127.0.0.1")
  withUnsafeMutablePointer(to: &a) { p in
    p.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(listener, $0, n); _ = getsockname(listener, $0, &n) }
  }
  expect(listen(listener, 1), 0)
  let tcp = NWProtocolTCP.Options()
  tcp.maximumSegmentSize = 600
  let small = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(bigEndian: a.sin_port))!, using: NWParameters(tls: nil, tcp: tcp))
  await withCheckedContinuation { k in
    small.stateUpdateHandler = { if $0 == .ready { k.resume() } }
    small.start(queue: .global())
  }
  let other = accept(listener, nil, nil)
  var size: Int32 = 0, four = socklen_t(4)
  expect(getsockopt(other, IPPROTO_TCP, TCP_MAXSEG, &size, &four), 0)
  expect((1...600).contains(size))
  let tcpMeta = small.metadata(definition: NWProtocolTCP.definition) as? NWProtocolTCP.Metadata
  expect(tcpMeta != nil)
  tcpMeta?.setMaximumPacingRateBytesPerSecond(1_000_000)
  tcpMeta?.setMaximumPacingRateBytesPerSecond(nil)
  small.cancel()
  close(other)
  close(listener)
}
