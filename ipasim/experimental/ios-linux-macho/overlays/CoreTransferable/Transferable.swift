// The module CoreTransferable: how a value is given to other programs, by the documentation. A representation can be asked for its data
// and make the value again (`_apx...`): item providers do (Providers.swift), and through them what drags, pastes and picks.
import Combine
import Foundation
import UniformTypeIdentifiers

@preconcurrency public protocol Transferable: Sendable {
  associatedtype Representation: TransferRepresentation
  @TransferRepresentationBuilder<Self> static var transferRepresentation: Representation { get }
}
public protocol TransferRepresentation<Item>: Sendable {
  associatedtype Item: Transferable
  associatedtype Body: TransferRepresentation
  @TransferRepresentationBuilder<Item> var body: Body { get }
  /// Ours: the types of content that it can give and take, in order. An app's own representation is asked for its `body`.
  func _apxParts() -> [_ApxTransferPart<Item>]
}
extension TransferRepresentation {
  public func _apxParts() -> [_ApxTransferPart<Item>] {
    if Body.self == Never.self { return [] }
    return body._apxParts() as Any as? [_ApxTransferPart<Item>] ?? []
  }
}
public struct _ApxTransferPart<Item>: Sendable {
  public let type: UTType
  public var export: (@Sendable (Item) async throws -> Data)?
  public var `import`: (@Sendable (Data) async throws -> Item)?
  public var suggestedName: (@Sendable (Item) -> String?)?
  /// Files as such, where the representation is of one: the item is there as a file, and is made of one.
  var exportFile: (@Sendable (Item) async throws -> SentTransferredFile)?, importFile: (@Sendable (ReceivedTransferredFile) async throws -> Item)?
  var opensInPlace = false
  var condition: (@Sendable (Item) -> Bool)?
  var visibility = TransferRepresentationVisibility.all
  public func isOffered(_ item: Item) -> Bool { condition?(item) ?? true }
  /// It may leave this app.
  public var _apxIsForOthers: Bool { visibility != .ownProcess }
}
/// Who may have an item, or one of its representations.
public struct TransferRepresentationVisibility: Sendable, Equatable {
  /// How narrow it is.
  let rank: Int
  public static let all = Self(rank: 0)
  public static let team = Self(rank: 1)
  public static let ownProcess = Self(rank: 3)
}
public enum _ApxTransferError: Error { case noSuchContent }

extension Never: Transferable {
  public static var transferRepresentation: Never { fatalError() }
}
extension Never: TransferRepresentation {
  public typealias Item = Never
  public typealias Body = Never
  public var body: Never { return fatalError() }
}

@resultBuilder public struct TransferRepresentationBuilder<Item: Transferable> {
  public static func buildExpression<Content: TransferRepresentation>(_ content: Content) -> Content where Content.Item == Item { content }
  public static func buildBlock<Content: TransferRepresentation>(_ content: Content) -> Content where Content.Item == Item { content }
  public static func buildExpression<Encoder, Decoder>(_ content: CodableRepresentation<Item, Encoder, Decoder>) -> CodableRepresentation<Item, Encoder, Decoder>
  where Item: Codable, Encoder: TopLevelEncoder, Decoder: TopLevelDecoder, Encoder.Output == Data, Decoder.Input == Data { content }
  public static func buildBlock<C1, C2>(_ c1: C1, _ c2: C2) -> TupleTransferRepresentation<Item, (C1, C2)>
  where C1: TransferRepresentation, C2: TransferRepresentation,
        C1.Item == Item, C2.Item == Item { .init((c1, c2)) }
  public static func buildBlock<C1, C2, C3>(_ c1: C1, _ c2: C2, _ c3: C3) -> TupleTransferRepresentation<Item, (C1, C2, C3)>
  where C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation,
        C1.Item == Item, C2.Item == Item, C3.Item == Item { .init((c1, c2, c3)) }
  public static func buildBlock<C1, C2, C3, C4>(_ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4)>
  where C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation,
        C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item { .init((c1, c2, c3, c4)) }
  public static func buildBlock<C1, C2, C3, C4, C5>(_ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5)>
  where C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation,
        C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item { .init((c1, c2, c3, c4, c5)) }
  public static func buildBlock<C1, C2, C3, C4, C5, C6>(_ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6)>
  where C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation,
        C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item { .init((c1, c2, c3, c4, c5, c6)) }
  public static func buildBlock<C1, C2, C3, C4, C5, C6, C7>(_ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6, C7)>
  where C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation, C7: TransferRepresentation,
        C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item, C7.Item == Item { .init((c1, c2, c3, c4, c5, c6, c7)) }
  public static func buildBlock<C1, C2, C3, C4, C5, C6, C7, C8>(_ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6, C7, C8)>
  where C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation, C7: TransferRepresentation, C8: TransferRepresentation,
        C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item, C7.Item == Item, C8.Item == Item { .init((c1, c2, c3, c4, c5, c6, c7, c8)) }
  public static func buildBlock<C1, C2, C3, C4, C5, C6, C7, C8, C9>(_ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8, _ c9: C9) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6, C7, C8, C9)>
  where C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation, C7: TransferRepresentation, C8: TransferRepresentation, C9: TransferRepresentation,
        C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item, C7.Item == Item, C8.Item == Item, C9.Item == Item { .init((c1, c2, c3, c4, c5, c6, c7, c8, c9)) }
  public static func buildBlock<C1, C2, C3, C4, C5, C6, C7, C8, C9, C10>(_ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8, _ c9: C9, _ c10: C10) -> TupleTransferRepresentation<Item, (C1, C2, C3, C4, C5, C6, C7, C8, C9, C10)>
  where C1: TransferRepresentation, C2: TransferRepresentation, C3: TransferRepresentation, C4: TransferRepresentation, C5: TransferRepresentation, C6: TransferRepresentation, C7: TransferRepresentation, C8: TransferRepresentation, C9: TransferRepresentation, C10: TransferRepresentation,
        C1.Item == Item, C2.Item == Item, C3.Item == Item, C4.Item == Item, C5.Item == Item, C6.Item == Item, C7.Item == Item, C8.Item == Item, C9.Item == Item, C10.Item == Item { .init((c1, c2, c3, c4, c5, c6, c7, c8, c9, c10)) }
}
public struct TupleTransferRepresentation<Item: Transferable, Value: Sendable>: TransferRepresentation {
  public typealias Body = Never
  let parts: [_ApxTransferPart<Item>]
  /// Of a tuple of representations.
  public init(_ value: Value) {
    func of<R: TransferRepresentation>(_ r: R) -> [_ApxTransferPart<Item>] { r._apxParts() as Any as? [_ApxTransferPart<Item>] ?? [] }
    parts = Mirror(reflecting: value).children.flatMap { child in (child.value as? any TransferRepresentation).map { of($0) } ?? [] }
  }
  public var body: Never { return fatalError() }
  public func _apxParts() -> [_ApxTransferPart<Item>] { parts }
}

/// Bytes that the app makes and reads.
public struct DataRepresentation<Item: Transferable>: TransferRepresentation {
  public typealias Body = Never
  var part: _ApxTransferPart<Item>
  public init(contentType: UTType, exporting: @escaping @Sendable (Item) async throws -> Data, importing: @escaping @Sendable (Data) async throws -> Item) {
    part = .init(type: contentType, export: exporting, import: importing)
  }
  public init(exportedContentType: UTType, exporting: @escaping @Sendable (Item) async throws -> Data) { part = .init(type: exportedContentType, export: exporting) }
  public init(importedContentType: UTType, importing: @escaping @Sendable (Data) async throws -> Item) { part = .init(type: importedContentType, import: importing) }
  public var body: Never { return fatalError() }
  public func _apxParts() -> [_ApxTransferPart<Item>] { [part] }
}

/// A Codable value, as JSON unless the app has coders of its own.
@preconcurrency public struct CodableRepresentation<Item: Transferable & Codable, Encoder: TopLevelEncoder & Sendable, Decoder: TopLevelDecoder & Sendable>: TransferRepresentation
where Encoder.Output == Data, Decoder.Input == Data {
  public typealias Body = Never
  var part: _ApxTransferPart<Item>
  public init(for itemType: Item.Type = Item.self, contentType: UTType, encoder: Encoder, decoder: Decoder) {
    part = .init(type: contentType, export: { try encoder.encode($0) }, import: { try decoder.decode(Item.self, from: $0) })
  }
  public init(for itemType: Item.Type = Item.self, contentType: UTType) where Encoder == JSONEncoder, Decoder == JSONDecoder {
    self.init(for: itemType, contentType: contentType, encoder: JSONEncoder(), decoder: JSONDecoder())
  }
  public var body: Never { return fatalError() }
  public func _apxParts() -> [_ApxTransferPart<Item>] { [part] }
}

public struct SentTransferredFile: Sendable {
  public let file: URL
  public let allowAccessingOriginalFile: Bool
  public init(_ file: URL, allowAccessingOriginalFile: Bool = false) { self.file = file; self.allowAccessingOriginalFile = allowAccessingOriginalFile }
}
public struct ReceivedTransferredFile: Sendable {
  public let file: URL
  public let isOriginalFile: Bool
}
/// A file: here its bytes travel, in a file of its own at the other end.
public struct FileRepresentation<Item: Transferable>: TransferRepresentation {
  public typealias Body = Never
  var part: _ApxTransferPart<Item>
  public init(contentType: UTType, shouldAttemptToOpenInPlace: Bool = false, exporting: @escaping @Sendable (Item) async throws -> SentTransferredFile,
              importing: @escaping @Sendable (ReceivedTransferredFile) async throws -> Item) {
    part = .init(type: contentType, export: Self.bytes(exporting), import: Self.file(contentType, importing), exportFile: exporting, importFile: importing, opensInPlace: shouldAttemptToOpenInPlace)
  }
  public init(exportedContentType: UTType, shouldAllowToOpenInPlace: Bool = false, exporting: @escaping @Sendable (Item) async throws -> SentTransferredFile) {
    part = .init(type: exportedContentType, export: Self.bytes(exporting), exportFile: exporting, opensInPlace: shouldAllowToOpenInPlace)
  }
  public init(importedContentType: UTType, shouldAttemptToOpenInPlace: Bool = false, importing: @escaping @Sendable (ReceivedTransferredFile) async throws -> Item) {
    part = .init(type: importedContentType, import: Self.file(importedContentType, importing), importFile: importing, opensInPlace: shouldAttemptToOpenInPlace)
  }
  private static func bytes(_ f: @escaping @Sendable (Item) async throws -> SentTransferredFile) -> @Sendable (Item) async throws -> Data { { try Data(contentsOf: await f($0).file) } }
  private static func file(_ type: UTType, _ f: @escaping @Sendable (ReceivedTransferredFile) async throws -> Item) -> @Sendable (Data) async throws -> Item {
    { data in
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(type.preferredFilenameExtension ?? "data")
      try data.write(to: url)
      defer { try? FileManager.default.removeItem(at: url) }
      return try await f(ReceivedTransferredFile(file: url, isOriginalFile: false))
    }
  }
  public var body: Never { return fatalError() }
  public func _apxParts() -> [_ApxTransferPart<Item>] { [part] }
}

/// Another Transferable value stands for this one.
public struct ProxyRepresentation<Item: Transferable, ProxyRepresentation: Transferable>: TransferRepresentation {
  public typealias Body = Never
  let parts: [_ApxTransferPart<Item>]
  public init(exporting: @escaping @Sendable (Item) throws -> ProxyRepresentation, importing: @escaping @Sendable (ProxyRepresentation) throws -> Item) {
    parts = Self.parts(exporting, importing, now: exporting)
  }
  public init(exporting: @escaping @Sendable (Item) throws -> ProxyRepresentation) { parts = Self.parts(exporting, nil, now: exporting) }
  public init(importing: @escaping @Sendable (ProxyRepresentation) throws -> Item) { parts = Self.parts(nil, importing) }
  @available(iOS 16.1, *) @_disfavoredOverload
  public init(exporting: @escaping @Sendable (Item) async throws -> ProxyRepresentation, importing: @escaping @Sendable (ProxyRepresentation) async throws -> Item) {
    parts = Self.parts(exporting, importing)
  }
  @available(iOS 17.2, *) @_disfavoredOverload
  public init(exporting: @escaping @Sendable (Item) throws -> ProxyRepresentation, importing: @escaping @Sendable (ProxyRepresentation) async throws -> Item) {
    parts = Self.parts(exporting, importing, now: exporting)
  }
  @available(iOS 16.1, *) @_disfavoredOverload
  public init(exporting: @escaping @Sendable (Item) async throws -> ProxyRepresentation) { parts = Self.parts(exporting, nil) }
  @available(iOS 16.1, *) @_disfavoredOverload
  public init(importing: @escaping @Sendable (ProxyRepresentation) async throws -> Item) { parts = Self.parts(nil, importing) }
  /// The other value's conditions and names hold for this one too. They are asked for without waiting: with an exporter that waits (no `now`),
  /// a condition is looked at when the value is there, and a name is not known.
  private static func parts(_ out: (@Sendable (Item) async throws -> ProxyRepresentation)?, _ back: (@Sendable (ProxyRepresentation) async throws -> Item)?,
                            now: (@Sendable (Item) throws -> ProxyRepresentation)? = nil) -> [_ApxTransferPart<Item>] {
    ProxyRepresentation._apxTransferParts.compactMap { p in
      var part = _ApxTransferPart<Item>(type: p.type)
      part.visibility = p.visibility
      part.opensInPlace = p.opensInPlace
      if let out {
        let allowed: @Sendable (Item) async throws -> ProxyRepresentation = {
          let value = try await out($0)
          guard p.isOffered(value) else { throw _ApxTransferError.noSuchContent }
          return value
        }
        if let give = p.export { part.export = { try await give(allowed($0)) } }
        if let give = p.exportFile { part.exportFile = { try await give(allowed($0)) } }
        if let now {  // one that fails is offered, and says why when it is asked for
          if p.condition != nil { part.condition = { (try? now($0)).map(p.isOffered) ?? true } }
          if let name = p.suggestedName { part.suggestedName = { (try? now($0)).flatMap(name) } }
        }
      }
      if let back {
        if let take = p.import { part.import = { try await back(take($0)) } }
        if let take = p.importFile { part.importFile = { try await back(take($0)) } }
      }
      return part.export == nil && part.import == nil ? nil : part
    }
  }
  public var body: Never { return fatalError() }
  public func _apxParts() -> [_ApxTransferPart<Item>] { parts }
}

/// One that is there for some items only.
public struct _ConditionalTransferRepresentation<Content: TransferRepresentation>: TransferRepresentation {
  public typealias Item = Content.Item
  public typealias Body = Never
  let parts: [_ApxTransferPart<Item>]
  public var body: Never { return fatalError() }
  public func _apxParts() -> [_ApxTransferPart<Item>] { parts }
}
/// A representation with a changed part.
public struct _ApxChangedRepresentation<Item: Transferable>: TransferRepresentation {
  public typealias Body = Never
  let parts: [_ApxTransferPart<Item>]
  public var body: Never { return fatalError() }
  public func _apxParts() -> [_ApxTransferPart<Item>] { parts }
}
extension TransferRepresentation {
  private func with(_ f: (inout _ApxTransferPart<Item>) -> Void) -> _ApxChangedRepresentation<Item> { .init(parts: _apxParts().map { var p = $0; f(&p); return p }) }
  public func suggestedFileName(_ fileName: String) -> some TransferRepresentation<Item> { with { $0.suggestedName = { _ in fileName } } }
  public func suggestedFileName(_ fileName: @escaping @Sendable (Item) -> String?) -> some TransferRepresentation<Item> { with { $0.suggestedName = fileName } }
  public func exportingCondition(_ condition: @escaping @Sendable (Item) -> Bool) -> _ConditionalTransferRepresentation<Self> {
    .init(parts: with { p in let was = p.condition; p.condition = { was?($0) ?? true && condition($0) } }.parts)
  }
  public func visibility(_ visibility: TransferRepresentationVisibility) -> some TransferRepresentation<Item> { with { $0.visibility = visibility } }
}

extension String: Transferable {
  public static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(contentType: .utf8PlainText, exporting: { Data($0.utf8) }, importing: { String(decoding: $0, as: UTF8.self) })
  }
}
extension Data: Transferable {
  public static var transferRepresentation: some TransferRepresentation { DataRepresentation(contentType: .data, exporting: { $0 }, importing: { $0 }) }
}
extension URL: Transferable {
  public static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(contentType: .url, exporting: { Data($0.absoluteString.utf8) },
                       importing: { if let u = URL(string: String(decoding: $0, as: UTF8.self)) { return u }; throw _ApxTransferError.noSuchContent })
  }
}
extension AttributedString: Transferable {
  public static var transferRepresentation: some TransferRepresentation { ProxyRepresentation(exporting: { String($0.characters) }, importing: { AttributedString($0) }) }
}
