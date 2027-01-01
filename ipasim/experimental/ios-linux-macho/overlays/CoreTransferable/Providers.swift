// Values of Transferable types in item providers, and by themselves: a value as data or as a file, and one made of either.
// UNDOCUMENTED: the errors, and which representation a type stands for that none has exactly; here the first that conforms to it.
import Foundation
import UniformTypeIdentifiers

extension Transferable {
  /// The compiler does not know that the items of a type's representation are of the type.
  public static var _apxTransferParts: [_ApxTransferPart<Self>] { transferRepresentation._apxParts() as Any as? [_ApxTransferPart<Self>] ?? [] }
}
private func chosen<T>(_ parts: [_ApxTransferPart<T>], _ fits: (UTType) -> Bool, _ type: UTType?) throws -> _ApxTransferPart<T> {
  guard let part = type.flatMap({ t in parts.first { $0.type == t } }) ?? parts.first(where: { type == nil || fits($0.type) }) else { throw _ApxTransferError.noSuchContent }
  return part
}
/// A folder of its own for one file.
private func folder() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}
extension _ApxTransferPart {
  /// Writes the item into the folder, under its own name or the suggested one.
  fileprivate func write(_ item: Item, into folder: URL) async throws -> URL {
    let sent = try await exportFile?(item)
    var name = suggestedName?(item)?.replacingOccurrences(of: "/", with: "-") ?? sent?.file.lastPathComponent ?? "Item"
    if (name as NSString).pathExtension.isEmpty, let ending = type.preferredFilenameExtension { name += "." + ending }
    let to = folder.appendingPathComponent(name)
    if let sent { try FileManager.default.copyItem(at: sent.file, to: to) } else { try await export!(item).write(to: to) }
    return to
  }
}

@available(iOS 18.2, *) extension Transferable {
  private func offered(_ type: UTType?) throws -> _ApxTransferPart<Self> {
    try chosen(Self._apxTransferParts.filter { $0.export != nil && $0.isOffered(self) }, { $0.conforms(to: type!) }, type)
  }
  private static func taken(_ type: UTType?) throws -> _ApxTransferPart<Self> {
    try chosen(_apxTransferParts.filter { $0.import != nil }, { type!.conforms(to: $0) }, type)
  }
  public init(importing data: Data, contentType: UTType?) async throws { self = try await Self.taken(contentType).import!(data) }
  public init(importing file: URL, contentType: UTType?) async throws {
    let part = try Self.taken(contentType ?? UTType(filenameExtension: file.pathExtension))
    if let take = part.importFile { self = try await take(ReceivedTransferredFile(file: file, isOriginalFile: true)) }
    else { self = try await part.import!(Data(contentsOf: file)) }
  }
  public func exported(as contentType: UTType?) async throws -> Data { try await offered(contentType).export!(self) }
  public func export(to destinationDirectory: URL, contentType: UTType?) async throws -> URL { try await offered(contentType).write(self, into: destinationDirectory) }
  public func withExportedFile<Result>(contentType: UTType?, fileHandler: (URL) async throws -> Result) async throws -> Result {
    let place = try folder()
    defer { try? FileManager.default.removeItem(at: place) }
    return try await fileHandler(export(to: place, contentType: contentType))
  }
  public var suggestedFilename: String? { Self._apxTransferParts.lazy.filter { $0.isOffered(self) }.compactMap { $0.suggestedName?(self) }.first }
  /// Those that somebody with this visibility gets.
  public func exportedContentTypes(_ visibility: TransferRepresentationVisibility = .all) -> [UTType] {
    Self._apxTransferParts.filter { $0.export != nil && $0.visibility.rank <= visibility.rank && $0.isOffered(self) }.map(\.type)
  }
  public func importedContentTypes() -> [UTType] { Self.importedContentTypes() }
  public static func exportedContentTypes(visibility: TransferRepresentationVisibility = .all) -> [UTType] {
    _apxTransferParts.filter { $0.export != nil && $0.visibility.rank <= visibility.rank }.map(\.type)
  }
  public static func importedContentTypes() -> [UTType] { _apxTransferParts.filter { $0.import != nil }.map(\.type) }
}

private struct Unchecked<T>: @unchecked Sendable { let value: T }
@_silgen_name("ApxItemProviderRegisterFile")
private func registerFile(_ p: NSItemProvider, _ type: NSString, _ inPlace: Bool, _ handler: @escaping @convention(block) (@escaping (URL?, Bool, (any Error)?) -> Void) -> Progress?)

/// Made when it is asked for first, and kept.
private final class Once<T>: @unchecked Sendable {
  private let lock = NSRecursiveLock(), make: @Sendable () -> T
  private var kept: T?
  init(_ make: @escaping @Sendable () -> T) { self.make = make }
  var value: T {
    lock.lock()
    defer { lock.unlock() }
    if kept == nil { kept = make() }
    return kept!
  }
}
/// Runs the work, which cancelling the progress cancels.
private func progress(_ work: @escaping @Sendable () async -> Void) -> Progress {
  let task = Task { await work() }, p = Progress(totalUnitCount: 1)
  p.cancellationHandler = { task.cancel() }
  return p
}
/// One load: its progress, what runs for it, and its only answer. It never comes before the caller has the progress.
private final class Load<T>: @unchecked Sendable {
  let progress = Progress(totalUnitCount: 1)
  private let lock = NSLock()
  private var handler: (@Sendable (Result<T, any Error>) -> Void)?, cancels: [@Sendable () -> Void] = [], isCancelled = false
  init(_ handler: @escaping @Sendable (Result<T, any Error>) -> Void) {
    self.handler = handler
    progress.cancellationHandler = { [self] in
      lock.lock()
      let all = cancels
      (cancels, isCancelled) = ([], true)
      lock.unlock()
      all.forEach { $0() }
      end(.failure(CocoaError(.userCancelled)))
    }
  }
  func add(_ cancel: @escaping @Sendable () -> Void) {
    lock.lock()
    let now = isCancelled
    if !now { cancels.append(cancel) }
    lock.unlock()
    if now { cancel() }
  }
  func add(_ p: Progress) { let p = Unchecked(value: p); add { p.value.cancel() } }
  func end(_ r: Result<T, any Error>) {
    lock.lock()
    let tell = handler
    handler = nil
    let done = !isCancelled
    lock.unlock()
    guard let tell else { return }
    if done { progress.completedUnitCount = 1 }
    let r = Unchecked(value: r)
    DispatchQueue.global().async { [self] in
      tell(r.value)
      progress.cancellationHandler = nil
    }
  }
}

extension NSItemProvider {
  /// Everything that the value's type can give. UNDOCUMENTED: when the value is made; here with the first that is loaded, unless a condition or
  /// a name depends on it, and once.
  @nonobjc public func register<T: Transferable>(_ transferable: @autoclosure @escaping @Sendable () -> T) {
    let given = Once(transferable), all = T._apxTransferParts.filter { $0.export != nil }
    let parts = all.filter { $0.condition == nil || $0.isOffered(given.value) }
    if let name = parts.lazy.compactMap({ $0.suggestedName?(given.value) }).first { suggestedName = name }
    for part in parts {
      let visibility: NSItemProviderRepresentationVisibility = part.visibility == .all ? .all : part.visibility == .team ? .team : .ownProcess
      if let file = part.exportFile {
        registerFile(self, part.type.identifier as NSString, part.opensInPlace) { done in
          let done = Unchecked(value: done)
          return progress {
            do {
              let sent = try await file(given.value)
              done.value(sent.file, sent.allowAccessingOriginalFile, nil)
            } catch { done.value(nil, false, error) }
          }
        }
      } else {
        registerDataRepresentation(forTypeIdentifier: part.type.identifier, visibility: visibility) { done in
          let done = Unchecked(value: done)
          return progress { do { done.value(try await part.export!(given.value), nil) } catch { done.value(nil, error) } }
        }
      }
    }
  }

  /// The first of the type's representations that the provider has something for. UNDOCUMENTED: where the handler is called, and that a load that
  /// is cancelled ends with an error.
  @nonobjc public func loadTransferable<T: Transferable>(type transferableType: T.Type, completionHandler: @escaping @Sendable (Result<T, any Error>) -> Void) -> Progress {
    let load = Load(completionHandler)
    let unavailable: @Sendable () -> any Error = { NSError(domain: NSItemProvider.errorDomain, code: NSItemProvider.ErrorCode.itemUnavailableError.rawValue) }
    guard let part = T._apxTransferParts.first(where: { $0.import != nil && hasItemConformingToTypeIdentifier($0.type.identifier) }) else {
      load.end(.failure(unavailable()))
      return load.progress
    }
    /// Makes the value, and takes the folder away after it.
    let make: @Sendable (@escaping @Sendable () async throws -> T, URL?) -> Void = { work, place in
      let task = Task {
        let r: Result<T, any Error>
        do { r = .success(try await work()) } catch { r = .failure(error) }
        if let place { try? FileManager.default.removeItem(at: place) }
        load.end(r)
      }
      load.add { task.cancel() }
    }
    if let take = part.importFile {
      let use: @Sendable (URL?, Bool, (any Error)?) -> Void = { url, isOriginal, error in
        guard let url else { return load.end(.failure(error ?? unavailable())) }
        do {
          // A copy is gone when this returns, which is before the app has done with it.
          let place = isOriginal ? nil : try folder(), file = place?.appendingPathComponent(url.lastPathComponent) ?? url
          if place != nil { try FileManager.default.copyItem(at: url, to: file) }
          make({ try await take(ReceivedTransferredFile(file: file, isOriginalFile: isOriginal)) }, place)
        } catch { load.end(.failure(error)) }
      }
      if part.opensInPlace { load.add(loadInPlaceFileRepresentation(forTypeIdentifier: part.type.identifier, completionHandler: use)) }
      else { load.add(loadFileRepresentation(forTypeIdentifier: part.type.identifier) { use($0, false, $1) }) }
    } else {
      load.add(loadDataRepresentation(forTypeIdentifier: part.type.identifier) { data, error in
        guard let data else { return load.end(.failure(error ?? unavailable())) }
        make({ try await part.import!(data) }, nil)
      })
    }
    return load.progress
  }
}
