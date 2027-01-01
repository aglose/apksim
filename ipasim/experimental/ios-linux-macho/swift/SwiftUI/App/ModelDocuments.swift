// A DocumentGroup whose files something else keeps up: a store of SwiftData, for overlays/_SwiftData_SwiftUI. UIDocument brings the file into being and
// knows where it is; it neither reads nor saves it.
#if canImport(UIKit)
import Foundation
import UniformTypeIdentifiers

extension DocumentGroup {
  /// create: a new file in a folder of its own. open: the store at a place, which may be written to. The document keeps it as long as it is open, also while
  /// other pages cover its own; `close` comes with the document's end, not with the page's going from sight.
  nonisolated public init<Store, Editor: View>(_apxStores type: UTType, isEditable: Bool, create: @escaping (URL) throws -> Void, open: @escaping (URL) -> Store, close: @escaping (Store) -> Void, @ViewBuilder editor: @escaping (Store) -> Editor) {
    kind = _ApxDocumentKind(reads: [type], writes: [type], isEditable: isEditable) { file, isNew in
      file.write = { c in
        if !isNew || c.existingFile != nil { return try FileWrapper(url: file.fileURL, options: .immediate) }
        let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try create(place)
        defer { try? FileManager.default.removeItem(at: place) }
        return FileWrapper(regularFileWithContents: try Data(contentsOf: place))
      }
      var store: Store?
      file.show = { [weak file] in
        guard let file else { return AnyView(EmptyView()) }
        let now = store ?? open(file.fileURL)
        store = now
        return AnyView(editor(now))
      }
      file.ends = { if let store { close(store) } }          // the page shows it while it moves away
    }
  }
}
#endif
