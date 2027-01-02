// DocumentGroup: an app whose windows are files. The kit's UIDocument reads, saves and undoes; the browser in front of it is a list of ours.
#if canImport(UIKit)
import Combine
import CoreGraphics
import Foundation
import UIKit
import UniformTypeIdentifiers

/// A document with an identity of its own: it is saved from a snapshot, and an undo that the app registers says that it changed.
@preconcurrency public protocol ReferenceFileDocument: ObservableObject, Sendable {
  associatedtype Snapshot
  typealias ReadConfiguration = FileDocumentReadConfiguration
  typealias WriteConfiguration = FileDocumentWriteConfiguration
  static var readableContentTypes: [UTType] { get }
  static var writableContentTypes: [UTType] { get }
  init(configuration: ReadConfiguration) throws
  func snapshot(contentType: UTType) throws -> Snapshot
  func fileWrapper(snapshot: Snapshot, configuration: WriteConfiguration) throws -> FileWrapper
}
extension ReferenceFileDocument { public static var writableContentTypes: [UTType] { readableContentTypes } }

public struct FileDocumentConfiguration<Document: FileDocument> {
  @Binding public var document: Document
  public var fileURL: URL?
  public var isEditable: Bool
}
public struct ReferenceFileDocumentConfiguration<Document: ReferenceFileDocument> {
  @ObservedObject public var document: Document
  public var fileURL: URL?
  public var isEditable: Bool
}
/// What a view inside asks for with `\.documentConfiguration`.
public struct DocumentConfiguration: Sendable {
  public var fileURL: URL?
  public var isEditable: Bool
}
extension EnvironmentValues {
  private enum Document {}
  private enum Undo {}
  public internal(set) var documentConfiguration: DocumentConfiguration? { get { self[_ApxKey(Document.self, nil)] } set { self[_ApxKey(Document.self, nil)] = newValue } }
  /// That of the document around: `undoManager` answers with it before it asks the window.
  var documentUndo: UndoManager? { get { self[_ApxKey(Undo.self, nil)] } set { self[_ApxKey(Undo.self, nil)] = newValue } }
}

public struct DocumentGroup<Document, Content: View>: Scene {
  public typealias Body = Never
  let kind: _ApxDocumentKind
  public static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxWindowPart ?? _ApxWindowPart(cx)
    n.context = cx; n.content = { AnyView(_ApxWindowRoot { _ApxDocumentBrowser(kind: s.kind) }) }
    return n
  }
}
extension DocumentGroup where Document: FileDocument {
  nonisolated public init(newDocument: @autoclosure @escaping () -> Document, @ViewBuilder editor: @escaping (FileDocumentConfiguration<Document>) -> Content) { kind = Self.kind(newDocument, editor) }
  nonisolated public init(viewing documentType: Document.Type, @ViewBuilder viewer: @escaping (FileDocumentConfiguration<Document>) -> Content) { kind = Self.kind(nil, viewer) }
  nonisolated private static func kind(_ new: (() -> Document)?, _ editor: @escaping (FileDocumentConfiguration<Document>) -> Content) -> _ApxDocumentKind {
    _ApxDocumentKind(reads: Document.readableContentTypes, writes: Document.writableContentTypes, isEditable: new != nil) { file, isNew in
      var now = isNew ? new?() : nil
      file.read = { now = try Document(configuration: $0) }
      file.write = { try now?.fileWrapper(configuration: $0) }
      // A binding outlives the page, and with it the file, when the app keeps one: `file` stays weak in it. The undo manager is the file's own.
      file.show = { [weak file] in
        guard let first = now, let shown = file else { return AnyView(EmptyView()) }
        // The value before is what an undo goes back to, and an undo of that comes here again.
        func set(_ v: Document) {
          guard let file, file.isEditable, let was = now else { return }
          now = v
          file.undoManager.registerUndo(withTarget: file) { _ in set(was) }
          file.updateChangeCount(.done)                       // the group of the undo closes only with the turn, and the document may close before
          file.objectWillChange.send()
        }
        return AnyView(editor(.init(document: Binding(get: { now ?? first }, set: { set($0) }), fileURL: shown.fileURL, isEditable: shown.isEditable)))
      }
    }
  }
}
extension DocumentGroup where Document: ReferenceFileDocument {
  nonisolated public init(newDocument: @escaping () -> Document, @ViewBuilder editor: @escaping (ReferenceFileDocumentConfiguration<Document>) -> Content) { kind = Self.kind(newDocument, editor) }
  nonisolated public init(viewing documentType: Document.Type, @ViewBuilder viewer: @escaping (ReferenceFileDocumentConfiguration<Document>) -> Content) { kind = Self.kind(nil, viewer) }
  nonisolated private static func kind(_ new: (() -> Document)?, _ editor: @escaping (ReferenceFileDocumentConfiguration<Document>) -> Content) -> _ApxDocumentKind {
    _ApxDocumentKind(reads: Document.readableContentTypes, writes: Document.writableContentTypes, isEditable: new != nil) { file, isNew in
      var now = isNew ? new?() : nil
      file.read = { now = try Document(configuration: $0) }
      file.write = { c in try now.map { try $0.fileWrapper(snapshot: $0.snapshot(contentType: c.contentType), configuration: c) } }
      file.show = { [weak file] in
        guard let now, let file else { return AnyView(EmptyView()) }
        return AnyView(_ApxReferenceEditor(document: now) { editor(.init(document: $0, fileURL: file.fileURL, isEditable: file.isEditable)) })
      }
    }
  }
}
/// The editor's closure reads the document: it runs again when that changes.
private struct _ApxReferenceEditor<Document: ReferenceFileDocument, Content: View>: View {
  @ObservedObject var document: Document
  let editor: (Document) -> Content
  var body: some View { editor(document) }
}

/// A kind of document without its type. `fill` gives a file the closures that know the type; true: for a new one.
struct _ApxDocumentKind {
  let reads: [UTType], writes: [UTType], isEditable: Bool, fill: (_ApxDocumentFile, Bool) -> Void
  nonisolated init(reads: [UTType], writes: [UTType], isEditable: Bool, fill: @escaping (_ApxDocumentFile, Bool) -> Void) { self.reads = reads; self.writes = writes; self.isEditable = isEditable; self.fill = fill }
  func type(of u: URL) -> UTType? { UTType(filenameExtension: u.pathExtension).flatMap { t in reads.contains { t.conforms(to: $0) } ? t : nil } }
}
final class _ApxDocumentFile: UIDocument, ObservableObject {
  let objectWillChange = ObservableObjectPublisher()
  var read: (FileDocumentReadConfiguration) throws -> Void = { _ in }, write: (FileDocumentWriteConfiguration) throws -> FileWrapper? = { _ in nil }, show: () -> AnyView = { AnyView(EmptyView()) }, ends: () -> Void = {}
  var type = UTType.data, isEditable = false
  /// As it was read or written last: the app may keep parts of it.
  private var existing: FileWrapper?
  private(set) var failure: (any Error)?
  /// Its pages that are on the screen, and what waits for the last of them to be gone: they may write to the document as they go.
  var pages = 0, left: (() -> Void)?
  /// While it is open: a save failed. Told once, until one works again.
  var failed: (() -> Void)?
  private var isTold = false
  var isScoped = false, isClosing = false
  override func load(fromContents contents: Any, ofType typeName: String?) throws {
    let w = contents as? FileWrapper ?? FileWrapper(regularFileWithContents: contents as? Data ?? Data())
    if w.filename == nil { w.filename = fileURL.lastPathComponent }
    do { try read(.init(contentType: type, file: w)) } catch { failure = error; throw error }
    existing = w; objectWillChange.send()
  }
  override func contents(forType typeName: String) throws -> Any {
    guard let w = try write(.init(contentType: type, existingFile: existing)) else { throw CocoaError(.fileWriteUnknown) }
    existing = w; return w
  }
  override func close(completionHandler: ((Bool) -> Void)? = nil) { ends(); super.close(completionHandler: completionHandler) }
  override var savingFileType: String? { type.identifier }
  override func handleError(_ error: any Error, userInteractionPermitted: Bool) {
    super.handleError(error, userInteractionPermitted: userInteractionPermitted)
    if documentState.contains(.savingError), !isTold, let failed { isTold = true; failed() }
  }
  override func updateChangeCount(withToken token: Any, for operation: UIDocumentSaveOperation) { super.updateChangeCount(withToken: token, for: operation); isTold = false }
}
/// Around the page of a document.
private struct _ApxDocumentUse: ViewModifier {
  typealias Body = Never
  let file: _ApxDocumentFile
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxDocumentUseNode ?? _ApxDocumentUseNode(m.file, cx)
    n.context = cx; n.only(c, cx); return n
  }
}
private final class _ApxDocumentUseNode: _ApxNode {
  let file: _ApxDocumentFile
  init(_ f: _ApxDocumentFile, _ cx: _ApxContext) { file = f; f.pages += 1; super.init(cx) }
  override func end() {
    if !isAlive { return }
    super.end()
    // After the actions of all in it, and what they lead to in the same turn.
    context.host.after(.disappear) { [file] in _apxOnMain { file.pages -= 1; if file.pages == 0, let f = file.left { file.left = nil; f() } } }
  }
}

/// What the user is told about a document. `unsaved`: it was left, and is still in memory with its changes.
enum _ApxDocumentNews {
  case unopened(String), uncreated(String), failing(_ApxDocumentFile), unsaved(_ApxDocumentFile)
  var file: _ApxDocumentFile? { switch self { case .failing(let f), .unsaved(let f): return f; default: return nil } }
  var words: String {
    func name(_ f: _ApxDocumentFile) -> String { f.fileURL.deletingPathExtension().lastPathComponent }
    switch self {
    case .unopened(let n): return "The document “\(n)” could not be opened."
    case .uncreated(let n): return "The document “\(n)” could not be created."
    case .failing(let f), .unsaved(let f): return "The document “\(name(f))” could not be saved."
    }
  }
}
/// Which document is open.
final class _ApxOpenDocument: ObservableObject {
  @Published var file: _ApxDocumentFile?
  @Published var isShown = false
  @Published var files: [URL] = []
  /// One alert after the other: the first is on the screen, or on its way out of it.
  @Published private(set) var news: [_ApxDocumentNews] = []
  @Published var tells = false
  private let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
  func look(_ kind: _ApxDocumentKind) {
    let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    files = all.filter { kind.type(of: $0) != nil }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
  }
  private func tell(_ n: _ApxDocumentNews) { news.append(n); if news.count == 1 { tells = true } }
  /// The alert is gone, by one of its buttons.
  func told() {
    if !tells { return }
    tells = false
    _apxOnMain { if !self.news.isEmpty { self.news.removeFirst() }; if !self.news.isEmpty { self.tells = true } }
  }
  func open(_ u: URL, _ kind: _ApxDocumentKind) {
    func isThis(_ f: _ApxDocumentFile?) -> Bool { f?.fileURL.standardizedFileURL == u.standardizedFileURL }
    if isShown, isThis(file) { return }
    guard let type = kind.type(of: u) else { tell(.unopened(u.lastPathComponent)); return }
    // One that could not be saved is still here, with more in it than the file has.
    if let f = news.lazy.compactMap(\.file).first(where: isThis), !f.isClosing, !f.documentState.contains(.closed) { show(f, kind); return }
    let f = _ApxDocumentFile(fileURL: u)
    f.type = type; f.isEditable = kind.isEditable && kind.writes.contains { type.conforms(to: $0) }
    kind.fill(f, false)
    f.isScoped = u.startAccessingSecurityScopedResource()
    f.open { ok in MainActor.assumeIsolated { if ok { self.show(f, kind) } else { self.letGo(f); self.tell(.unopened(u.lastPathComponent)) } } }
  }
  /// UNDOCUMENTED: the name of a new one.
  func create(_ kind: _ApxDocumentKind) {
    let type = kind.writes.first ?? .data
    var n = 1, u: URL
    repeat {
      u = folder.appendingPathComponent(n == 1 ? "Untitled" : "Untitled \(n)")
      if let e = type.preferredFilenameExtension { u.appendPathExtension(e) }
      n += 1
    } while FileManager.default.fileExists(atPath: u.path)
    let f = _ApxDocumentFile(fileURL: u)
    f.type = type; f.isEditable = true
    kind.fill(f, true)
    f.save(to: u, for: .forCreating) { ok in MainActor.assumeIsolated { if ok { self.show(f, kind) } else { self.tell(.uncreated(u.lastPathComponent)) } } }
  }
  func show(_ f: _ApxDocumentFile, _ kind: _ApxDocumentKind) {
    let was = isShown && file !== f ? file : nil
    f.left = nil
    f.failed = { [weak self, weak f] in if let self, let f { self.tell(.failing(f)) } }
    file = f; isShown = true
    if let was { leave(was, kind) }
  }
  /// The user went back. The page goes on showing the document while it moves away.
  func close(_ kind: _ApxDocumentKind) { isShown = false; if let f = file { leave(f, kind) } }
  /// Its page may write to it in `onDisappear`, and a field what was typed: it is closed once they did.
  private func leave(_ f: _ApxDocumentFile, _ kind: _ApxDocumentKind) {
    f.failed = nil
    f.left = { [weak f] in if let f { self.save(f, kind) } }
    if f.pages == 0 { f.left = nil; save(f, kind) }
  }
  /// Closing saves. UNDOCUMENTED: what a phone does when that fails. Nothing is lost here before the user says so.
  func save(_ f: _ApxDocumentFile, _ kind: _ApxDocumentKind) {
    if f.undoManager.groupingLevel > 0 { f.updateChangeCount(.done) }       // an undo registered in this turn: its group counts only when it closes
    f.isClosing = true
    f.close { ok in MainActor.assumeIsolated {
      f.isClosing = false
      if ok { self.letGo(f); self.look(kind) } else { self.tell(.unsaved(f)) }
    } }
  }
  func discard(_ f: _ApxDocumentFile, _ kind: _ApxDocumentKind) { f.updateChangeCount(.cleared); save(f, kind) }
  private func letGo(_ f: _ApxDocumentFile) { if f.isScoped { f.isScoped = false; f.fileURL.stopAccessingSecurityScopedResource() } }
}
/// UNDOCUMENTED how it looks: a phone shows its own browser of files. The app's documents, a new one, and those elsewhere through the kit's browser;
/// the open one is a page above the list, with its name as the title.
struct _ApxDocumentBrowser: View {
  let kind: _ApxDocumentKind
  @StateObject private var open = _ApxOpenDocument()
  @State private var picks = false
  var body: some View {
    NavigationStack {
      List {
        if kind.isEditable { Button("Create Document") { open.create(kind) } }
        ForEach(open.files, id: \.self) { u in Button(u.deletingPathExtension().lastPathComponent) { open.open(u, kind) } }
      }
      .navigationTitle("Documents")
      .toolbar { ToolbarItem(placement: .primaryAction) { Button("Browse") { picks = true } } }
      .navigationDestination(isPresented: Binding(get: { open.isShown }, set: { if !$0 { open.close(kind) } })) { if let f = open.file { _ApxDocumentPage(file: f).id(ObjectIdentifier(f)) } }
    }
    .onAppear { open.look(kind) }
    .onOpenURL { if $0.isFileURL { open.open($0, kind) } }
    .fileImporter(isPresented: $picks, allowedContentTypes: kind.reads) { if case .success(let u) = $0 { open.open(u, kind) } }
    .alert(open.news.first?.words ?? "", isPresented: Binding(get: { open.tells }, set: { if !$0 { open.told() } })) {
      if case .unsaved(let f) = open.news.first {
        Button("Try Again") { open.save(f, kind) }
        Button("Keep Editing", role: .cancel) { open.show(f, kind) }
        Button("Discard Changes", role: .destructive) { open.discard(f, kind) }
      } else { Button("OK", role: .cancel) {} }
    }
  }
}
private struct _ApxDocumentPage: View {
  @ObservedObject var file: _ApxDocumentFile
  var body: some View {
    file.show()
      .environment(\.documentConfiguration, DocumentConfiguration(fileURL: file.fileURL, isEditable: file.isEditable))
      .environment(\.documentUndo, file.undoManager)
      .navigationTitle(file.fileURL.deletingPathExtension().lastPathComponent).navigationBarTitleDisplayMode(.inline)
      .modifier(_ApxDocumentUse(file: file))
  }
}

// MARK: Exporting one

/// To the exporter for values: it asks once, when the browser comes.
private struct _ApxReferenceExport<D: ReferenceFileDocument>: FileDocument {
  static var readableContentTypes: [UTType] { D.readableContentTypes }
  static var writableContentTypes: [UTType] { D.writableContentTypes }
  nonisolated(unsafe) let document: D
  init(_ d: D) { document = d }
  init(configuration c: ReadConfiguration) throws { document = try D(configuration: c) }
  func fileWrapper(configuration c: WriteConfiguration) throws -> FileWrapper { try document.fileWrapper(snapshot: document.snapshot(contentType: c.contentType), configuration: c) }
}
extension View {
  nonisolated public func fileExporter<D: ReferenceFileDocument>(isPresented: Binding<Bool>, document: D?, contentType: UTType, defaultFilename: String? = nil, onCompletion: @escaping (Result<URL, any Error>) -> Void) -> some View {
    fileExporter(isPresented: isPresented, document: document.map { _ApxReferenceExport($0) }, contentType: contentType, defaultFilename: defaultFilename, onCompletion: onCompletion)
  }
  nonisolated public func fileExporter<C: Collection>(isPresented: Binding<Bool>, documents: C, contentType: UTType, onCompletion: @escaping (Result<[URL], any Error>) -> Void) -> some View where C.Element: ReferenceFileDocument {
    fileExporter(isPresented: isPresented, documents: documents.map { _ApxReferenceExport($0) }, contentType: contentType, onCompletion: onCompletion)
  }
  nonisolated public func fileExporter<D: ReferenceFileDocument>(isPresented: Binding<Bool>, document: D?, contentTypes: [UTType] = [], defaultFilename: String? = nil, onCompletion: @escaping (Result<URL, any Error>) -> Void, onCancellation: @escaping () -> Void) -> some View {
    fileExporter(isPresented: isPresented, document: document.map { _ApxReferenceExport($0) }, contentTypes: contentTypes, defaultFilename: defaultFilename, onCompletion: onCompletion, onCancellation: onCancellation)
  }
}
#endif
