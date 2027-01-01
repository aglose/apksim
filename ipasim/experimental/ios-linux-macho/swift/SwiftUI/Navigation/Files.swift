// Files, and what the rest of the documentation has for pages.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit
import UniformTypeIdentifiers

// MARK: Files

/// The kit's browser of files over the screen, while a binding says so. The app's file or answer comes before the binding is false again,
/// as documented for `onCompletion`; when nothing is picked only the binding changes, and `cancelled` runs.
private struct _ApxFilesModifier: ViewModifier {
  typealias Body = Never
  let isPresented: Binding<Bool>, make: () throws -> UIDocumentPickerViewController, done: (Result<[URL], any Error>) -> Void, cancelled: (() -> Void)?
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxFilesNode ?? _ApxFilesNode(cx)
    n.context = cx; n.only(c, cx); n.show(m); return n
  }
  fileprivate final class _ApxFilesNode: _ApxNode {
    private var now: _ApxFilesModifier?, isAsked = false
    private var picker: UIDocumentPickerViewController?
    private lazy var answer = Answer { [weak self] u in self?.ended { if let u { self?.now?.done(.success(u)) } else { self?.now?.cancelled?() } } }
    func show(_ m: _ApxFilesModifier) {
      now = m
      let on = m.isPresented.wrappedValue
      if on == isAsked { return }
      isAsked = on
      if on { context.host.after(.presentation) { [weak self] in self?.ask() } } else { _ApxPresenter.forget(self); picker?.dismiss(animated: true) { _ApxPresenter.next() }; picker = nil }
    }
    private func ask() {
      guard isAlive, isAsked else { return }
      _ApxPresenter.present(from: self) { [weak self] c in
        guard let self, let m = self.now, self.isAsked else { return }
        do { let p = try m.make(); if let d = self.context.environment.fileDialogDirectory { p.directoryURL = d }; p.delegate = self.answer; self.picker = p; c.present(p, animated: true) } catch { self.ended { m.done(.failure(error)) } }
      }
    }
    private func ended(_ f: () -> Void) { picker = nil; isAsked = false; f(); now?.isPresented.wrappedValue = false; _apxOnMain { _ApxPresenter.next() } }
    override func end() { if isAlive { _ApxPresenter.forget(self); picker?.dismiss(animated: false) { _ApxPresenter.next() }; picker = nil }; super.end() }
  }
  private final class Answer: NSObject, UIDocumentPickerDelegate {
    let f: ([URL]?) -> Void
    init(_ f: @escaping ([URL]?) -> Void) { self.f = f }
    func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { f(urls) }
    func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { f(nil) }
  }
}
public struct FileDocumentReadConfiguration { public let contentType: UTType, file: FileWrapper }
public struct FileDocumentWriteConfiguration { public let contentType: UTType, existingFile: FileWrapper? }
@preconcurrency public protocol FileDocument: Sendable {
  typealias ReadConfiguration = FileDocumentReadConfiguration
  typealias WriteConfiguration = FileDocumentWriteConfiguration
  static var readableContentTypes: [UTType] { get }
  static var writableContentTypes: [UTType] { get }
  init(configuration: ReadConfiguration) throws
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper
}
extension FileDocument { public static var writableContentTypes: [UTType] { readableContentTypes } }

/// The place in a folder for a file of that name, whatever is in the name. What names no type that is known is no extension ("Dr. No"); a name that is
/// taken gets a number. UNDOCUMENTED: all of it.
func _apxPlace(in folder: URL, _ name: String, _ type: UTType) -> URL {
  var base = name.replacingOccurrences(of: "/", with: "-")
  if ["", ".", ".."].contains(base) { base = "Untitled" }
  var end = (base as NSString).pathExtension
  if !end.isEmpty, let t = UTType(filenameExtension: end), !t.isDynamic || t.conforms(to: type) { base = (base as NSString).deletingPathExtension } else { end = type.preferredFilenameExtension ?? "" }
  if !end.isEmpty { end = "." + end }
  var n = 1, u: URL
  repeat { u = folder.appendingPathComponent(base + (n == 1 ? "" : " \(n)") + end); n += 1 } while FileManager.default.fileExists(atPath: u.path)
  return u
}

/// The documents, written to a folder of their own, from where the browser copies them. UNDOCUMENTED: the name of one without any.
private func _apxWritten<D: FileDocument>(_ all: [D], _ t: UTType?, _ name: String?) throws -> [URL] {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent("exports-" + UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return try all.map { d in
    let type = t ?? D.writableContentTypes.first ?? .data, w = try d.fileWrapper(configuration: .init(contentType: type, existingFile: nil))
    let u = _apxPlace(in: folder, name ?? w.preferredFilename ?? "", type)
    try w.write(to: u, options: .atomic, originalContentsURL: nil)
    return u
  }
}
private func _apxOne(_ f: @escaping (Result<URL, any Error>) -> Void) -> (Result<[URL], any Error>) -> Void {
  { r in switch r { case .success(let u): if let u = u.first { f(.success(u)) }; case .failure(let e): f(.failure(e)) } }
}
extension EnvironmentValues { private enum Directory_ {}; var fileDialogDirectory: URL? { get { self[_ApxKey(Directory_.self, nil)] } set { self[_ApxKey(Directory_.self, nil)] = newValue } } }
extension View {
  nonisolated public func fileDialogDefaultDirectory(_ defaultDirectory: URL?) -> some View { environment(\.fileDialogDirectory, defaultDirectory) }
  nonisolated private func _apxOpens(_ p: Binding<Bool>, _ t: [UTType], _ many: Bool, _ done: @escaping (Result<[URL], any Error>) -> Void, _ cancelled: (() -> Void)? = nil) -> some View {
    modifier(_ApxFilesModifier(isPresented: p, make: { let c = UIDocumentPickerViewController(forOpeningContentTypes: t); c.allowsMultipleSelection = many; return c }, done: done, cancelled: cancelled))
  }
  nonisolated func _apxExports(_ p: Binding<Bool>, _ copies: Bool, _ files: @escaping () throws -> [URL], _ done: @escaping (Result<[URL], any Error>) -> Void, _ cancelled: (() -> Void)? = nil) -> some View {
    modifier(_ApxFilesModifier(isPresented: p, make: { UIDocumentPickerViewController(forExporting: try files(), asCopy: copies) }, done: done, cancelled: cancelled))
  }
  nonisolated public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool, onCompletion: @escaping (Result<[URL], any Error>) -> Void) -> some View { _apxOpens(isPresented, allowedContentTypes, allowsMultipleSelection, onCompletion) }
  nonisolated public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], onCompletion: @escaping (Result<URL, any Error>) -> Void) -> some View { _apxOpens(isPresented, allowedContentTypes, false, _apxOne(onCompletion)) }
  nonisolated public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool, onCompletion: @escaping (Result<[URL], any Error>) -> Void, onCancellation: @escaping () -> Void) -> some View {
    _apxOpens(isPresented, allowedContentTypes, allowsMultipleSelection, onCompletion, onCancellation)
  }
  nonisolated public func fileMover(isPresented: Binding<Bool>, file: URL?, onCompletion: @escaping (Result<URL, any Error>) -> Void) -> some View { _apxExports(_apxHaving(isPresented, file != nil), false, { file.map { [$0] } ?? [] }, _apxOne(onCompletion)) }
  nonisolated public func fileMover<C: Collection>(isPresented: Binding<Bool>, files: C, onCompletion: @escaping (Result<[URL], any Error>) -> Void) -> some View where C.Element == URL { _apxExports(_apxHaving(isPresented, !files.isEmpty), false, { Array(files) }, onCompletion) }
  nonisolated public func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?, contentType: UTType, defaultFilename: String? = nil, onCompletion: @escaping (Result<URL, any Error>) -> Void) -> some View {
    _apxExports(_apxHaving(isPresented, document != nil), true, { try _apxWritten(document.map { [$0] } ?? [], contentType, defaultFilename) }, _apxOne(onCompletion))
  }
  nonisolated public func fileExporter<C: Collection>(isPresented: Binding<Bool>, documents: C, contentType: UTType, onCompletion: @escaping (Result<[URL], any Error>) -> Void) -> some View where C.Element: FileDocument {
    _apxExports(_apxHaving(isPresented, !documents.isEmpty), true, { try _apxWritten(Array(documents), contentType, nil) }, onCompletion)
  }
  nonisolated public func fileExporter<D: FileDocument>(isPresented: Binding<Bool>, document: D?, contentTypes: [UTType] = [], defaultFilename: String? = nil, onCompletion: @escaping (Result<URL, any Error>) -> Void, onCancellation: @escaping () -> Void) -> some View {
    _apxExports(_apxHaving(isPresented, document != nil), true, { try _apxWritten(document.map { [$0] } ?? [], contentTypes.first, defaultFilename) }, _apxOne(onCompletion), onCancellation)
  }
}
/// Documented: without a file nothing is shown.
private func _apxHaving(_ p: Binding<Bool>, _ has: Bool) -> Binding<Bool> { has ? p : Binding(get: { false }, set: { p.wrappedValue = $0 }) }

// MARK: Behind the page, and around it

public struct ContainerBackgroundPlacement: _ApxTokened, Hashable {                         // WidgetKit and StoreKit have more of them
  public var _apx: _ApxToken
  public init(_apx: _ApxToken) { self._apx = _apx }
  public static var navigation: ContainerBackgroundPlacement { ContainerBackgroundPlacement(_apx: _ApxToken("navigation")) }
  public static var navigationSplitView: ContainerBackgroundPlacement { ContainerBackgroundPlacement(_apx: _ApxToken("navigationSplitView")) }
  public static var tabView: ContainerBackgroundPlacement { ContainerBackgroundPlacement(_apx: _ApxToken("tabView")) }
  public static var widget: ContainerBackgroundPlacement { ContainerBackgroundPlacement(_apx: _ApxToken("widget")) }
}
extension View {
  /// In an app that of a widget is not there.
  nonisolated public func containerBackground<V: View>(for container: ContainerBackgroundPlacement, alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View {
    let v = content(), isShown = container != .widget
    return background(alignment: alignment) { if isShown { v.ignoresSafeArea() } }
  }
  nonisolated public func containerBackground<S: ShapeStyle>(_ style: S, for container: ContainerBackgroundPlacement) -> some View { containerBackground(for: container) { Rectangle().fill(style) } }
  /// The runner has no gestures of the system at the edges, and draws nothing over the app: both have what they ask for.
  nonisolated public func defersSystemGestures(on edges: Edge.Set) -> some View { self }
  nonisolated public func persistentSystemOverlays(_ visibility: Visibility) -> some View { self }
}
#endif
