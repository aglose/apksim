import CryptoKit
import Network
import StoreKit
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WidgetKit
import os

@MainActor func checkData() async throws {
  codes(Schema.Version(1, 2, 3)); expect(Schema.Version(1, 2, 3) < Schema.Version(1, 10, 0)); describes(Schema.Version(1, 0, 0))
  tells(Schema.Attribute(.unique), Schema.Attribute(.externalStorage)); describes(Schema.Attribute(.unique, originalName: "a"))
  codes(Schema.Attribute.Option.unique)

  expect(IPv4Address("127.0.0.1")!.isLoopback && IPv6Address("ff02::1")!.isMulticast)
  expect(IPv4Address.mdnsGroup.isMulticast && !IPv4Address.broadcast.isMulticast)
  expect(IPv6Address.linkLocalRouters.isMulticast && IPv6Address.any.isAny)
  expect(IPv6Address.loopback.asIPv4 == nil && IPv6Address.any.asIPv4 == nil)
  expect(IPv6Address("::ffff:192.0.2.1")!.asIPv4, IPv4Address("192.0.2.1"))
  expect(IPv6Address("::192.0.2.1")!.isIPv4Compatabile)
  expect(IPv6Address("2002:c000:201::")!.is6to4 && IPv6Address("2002:c000:201::")!.asIPv4 == nil)
  expect(IPv6Address("fc00::")!.isUniqueLocal && IPv6Address("fdff::")!.isUniqueLocal && !IPv6Address("fe80::")!.isUniqueLocal)
  expect([NWEndpoint.Port.ssh, .smtp, .pop, .imap, .imaps, .socks].map(\.rawValue), [22, 25, 110, 143, 993, 1080])
  expect(IPv6Address("ff12::1")?.multicastScope == .linkLocal && IPv6Address.loopback.multicastScope == nil)
  let old = NWEndpoint.hostPort(host: "localhost", port: .http)
  expect(NWEndpoint(copying: old, newPort: .https) == .hostPort(host: "localhost", port: .https))
  expect(NWEndpoint(copying: .unix(path: "/file"), newPort: 80) == nil)
  let params = NWParameters.tcp
  params.requiredInterfaceType = .loopback
  params.prohibitedInterfaceTypes = [.cellular]
  params.prohibitExpensivePaths = true
  params.attribution = .user
  params.multipathServiceType = .interactive
  params.expiredDNSBehavior = .prohibit
  let copy = params.copy()
  params.prohibitedInterfaceTypes = nil
  expect(copy.requiredInterfaceType == .loopback && copy.prohibitedInterfaceTypes == [.cellular] && copy.prohibitExpensivePaths)
  expect(copy.attribution == .user && copy.multipathServiceType == .interactive && copy.expiredDNSBehavior == .prohibit)
  let any: [any IPAddress] = [IPv4Address("192.0.2.1")!, IPv6Address("::1")!]
  expect(any.map(\.rawValue.count), [4, 16])
  for v in [NWEndpoint.hostPort(host: "a.example", port: 80), NWError.posix(.ECONNREFUSED), NWInterface.InterfaceType.wifi, NWParameters.tcp] as [Any] { expect(!String(reflecting: v).isEmpty) }
  expect(NWProtocolWebSocket.definition == NWProtocolWebSocket.definition)
  expect((NWError.posix(.ECONNREFUSED) as NSError).code, Int(ECONNREFUSED))
  expect(NWProtocolWebSocket.Opcode(rawValue: 9), .ping)
  expect(try NWProtocolWebSocket.CloseCode(rawValue: 1000) == .protocolCode(.normalClosure))
  expect(try NWProtocolWebSocket.CloseCode(rawValue: 3012) == .applicationCode(3012))
  expect(try NWProtocolWebSocket.CloseCode(rawValue: 4999) == .privateCode(4999))
  expect((try? NWProtocolWebSocket.CloseCode(rawValue: 5000)) == nil)
  expect(Set<NWTXTRecord.Entry>([.empty, .none, .empty]).count == 2)
  var txt = NWTXTRecord()
  expect(txt.setEntry(.none, for: "flag") && txt.setEntry(.empty, for: "empty"))
  expect(txt.setEntry(.data(Data([0, 255, 61])), for: "binary"))
  txt["name"] = "a=b"
  let decoded = NWTXTRecord(txt.data)
  expect(decoded == txt && decoded.getEntry(for: "FLAG") == NWTXTRecord.Entry.none)
  expect(decoded.getEntry(for: "empty") == .empty && decoded["binary"] == nil)
  expect(decoded.dataDictionary["binary"] == Data([0, 255, 61]) && decoded["NAME"] == "a=b")
  expect(!txt.setEntry(.empty, for: "a=b") && !txt.setEntry(.empty, for: "") && !txt.setEntry(.empty, for: "é"))
  expect(txt.setEntry(.data(Data(count: 253)), for: "a"))
  expect(!txt.setEntry(.data(Data(count: 254)), for: "a") && txt.dataDictionary["a"]?.count == 253)
  expect(txt.removeEntry(key: "A") && !txt.removeEntry(key: "A"))
  let malformed = NWTXTRecord(Data([3, 97, 61, 49, 3, 65, 61, 50, 8, 98, 61]))
  expect(malformed["A"] == "1" && malformed.getEntry(for: "b") == nil)
  let service = NWListener.Service(type: "_apxtest._tcp", txtRecord: txt)
  expect(service.txtRecordObject == txt && service.txtRecord == txt.data)
  let listener = try NWListener(service: service, using: .tcp)
  expect(listener.service == service && listener.newConnectionLimit == NWListener.InfiniteConnectionLimit)
  listener.cancel()
  expect(NWBrowser.Result.Change(between: nil, nil) == .identical)
  let monitor = NWPathMonitor()
  for await path in monitor { describes(path); break }

  func agree<K: DiffieHellmanKeyAgreement>(_ a: K, _ b: K) throws -> Bool { try a.sharedSecretFromKeyAgreement(with: b.publicKey) == b.sharedSecretFromKeyAgreement(with: a.publicKey) }
  expect(try agree(P256.KeyAgreement.PrivateKey(), P256.KeyAgreement.PrivateKey()))
  expect(try agree(Curve25519.KeyAgreement.PrivateKey(), Curve25519.KeyAgreement.PrivateKey()))
  describes(HMAC<SHA256>.authenticationCode(for: Data("a".utf8), using: SymmetricKey(size: .bits128)))
  tells(CryptoKitError.authenticationFailure, .incorrectKeySize)
}

@MainActor func checkKits() async throws {
  codes(UTType.png); codes(UTTagClass.mimeType); expect("\(UTTagClass.filenameExtension)", "public.filename-extension")
  expect(UTType.png as NSObject is NSCopying)
  describes(WidgetFamily.systemSmall)
  expect(Set([Product.SubscriptionPeriod.Unit.day, .week, .month, .year].map { "\($0)" }).count, 4)
  describes(Product.SubscriptionPeriod.weekly)
  expect(TimelineReloadPolicy.atEnd != .never)
  codes(TimelineEntryRelevance(score: 2, duration: 3))

  var list = UIListContentConfiguration.cell()
  list.text = "Bread"
  expect(list.description.contains("Bread") && list.debugDescription.contains("Bread"))
  expect(Mirror(reflecting: list).children.contains { $0.label == "text" && $0.value as? String == "Bread" })
  for v in [UIBackgroundConfiguration.clear(), list.textProperties, list.imageProperties, UICellConfigurationState(traitCollection: UITraitCollection()),
            UIContentUnavailableConfiguration.empty(), UIListSeparatorConfiguration(listAppearance: .plain)] as [Any] {
    describes(v); expect(!Mirror(reflecting: v).children.isEmpty)
  }
  let wait = await sends(DispatchTimeInterval.seconds(3))
  expect(wait == .seconds(3))
  _ = await sends(OSSignpostID.exclusive); _ = await sends(#selector(UIView.layoutSubviews)); _ = await sends(IndexSet(integer: 1))
}

@MainActor func checkFormats() async throws {
  let start = Date(timeIntervalSinceReferenceDate: 0), utc = TimeZone(identifier: "UTC")!
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = utc
  let style = Date.ComponentsFormatStyle(style: .abbreviated, locale: Locale(identifier: "en_US"), calendar: calendar, fields: [.minute, .second])
  let range = start ..< start + 61.5
  func after<S: DiscreteFormatStyle>(_ s: S, _ v: S.FormatInput) -> S.FormatInput? { s.discreteInput(after: v) }
  func before<S: DiscreteFormatStyle>(_ s: S, _ v: S.FormatInput) -> S.FormatInput? { s.discreteInput(before: v) }
  expect(after(style, range)?.upperBound, start + 62)
  expect(before(style, range).map { style.format($0) }, style.format(start ..< start + 60))
  describes(URL.FormatStyle.Component.host)
  expect(AttributedString.MarkdownParsingOptions.InterpretedSyntax(rawValue: AttributedString.MarkdownParsingOptions.InterpretedSyntax.full.rawValue), .full)
  _ = await sends(URLRequest(url: URL(string: "https://a.example")!)); _ = await sends(PersonNameComponents()); _ = await sends(CharacterSet.letters)
}
