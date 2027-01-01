// fileExporter for what is Transferable: the item is written as one of its representations, which can take a while, and then goes the way of a document.
#if canImport(UIKit)
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

private struct _ApxItemExport<T: Transferable>: ViewModifier {
  let isPresented: Binding<Bool>, items: [T], types: [UTType], name: String?, done: (Result<[URL], any Error>) -> Void, cancelled: () -> Void
  @State private var files: [URL]?
  func body(content: Content) -> some View {
    let isAsked = isPresented.wrappedValue && !items.isEmpty        // documented: without an item nothing is shown
    return content
      ._apxExports(Binding(get: { files != nil && isPresented.wrappedValue }, set: { if !$0 { files = nil; isPresented.wrappedValue = false } }), true, { files ?? [] }, done, cancelled)
      .task(id: isAsked) {
        guard isAsked else { files = nil; return }
        do { files = try await write() } catch {
          if Task.isCancelled { return }
          done(.failure(error)); isPresented.wrappedValue = false
        }
      }
  }
  /// The first of the types that an item has a form for; without any types its own first form.
  private func write() async throws -> [URL] {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("exports-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var all: [URL] = []
    for item in items {
      let forms = _apxTransferParts(of: T.self).filter { $0.export != nil && $0._apxIsForOthers && $0.isOffered(item) }
      guard let form = types.isEmpty ? forms.first : types.lazy.compactMap({ t in forms.first { $0.type.conforms(to: t) } }).first, let export = form.export else { throw _ApxTransferError.noSuchContent }
      let u = _apxPlace(in: folder, name ?? form.suggestedName?(item) ?? "", form.type)
      try await export(item).write(to: u)
      all.append(u)
    }
    return all
  }
}
extension View {
  nonisolated public func fileExporter<T: Transferable>(isPresented: Binding<Bool>, item: T?, contentTypes: [UTType] = [], defaultFilename: String? = nil, onCompletion: @escaping (Result<URL, any Error>) -> Void, onCancellation: @escaping () -> Void = {}) -> some View {
    modifier(_ApxItemExport(isPresented: isPresented, items: item.map { [$0] } ?? [], types: contentTypes, name: defaultFilename, done: { r in
      switch r { case .success(let u): if let u = u.first { onCompletion(.success(u)) }; case .failure(let e): onCompletion(.failure(e)) }
    }, cancelled: onCancellation))
  }
  nonisolated public func fileExporter<C: Collection>(isPresented: Binding<Bool>, items: C, contentTypes: [UTType] = [], onCompletion: @escaping (Result<[URL], any Error>) -> Void, onCancellation: @escaping () -> Void = {}) -> some View where C.Element: Transferable {
    modifier(_ApxItemExport(isPresented: isPresented, items: Array(items), types: contentTypes, name: nil, done: onCompletion, cancelled: onCancellation))
  }
}
#endif
