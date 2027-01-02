// Link and ShareLink.
#if canImport(UIKit)
import CoreGraphics
import CoreTransferable
import Foundation
import UIKit
import UniformTypeIdentifiers

public struct Link<Label: View>: View {
  let destination: URL, label: Label
  @Environment(\.openURL) private var openURL
  nonisolated public init(destination: URL, @ViewBuilder label: () -> Label) { self.destination = destination; self.label = label() }
  public var body: some View { Button { openURL(destination) } label: { label } }
}
extension Link where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, destination: URL) { self.init(destination: destination) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, destination: URL) { self.init(destination: destination) { Text(title) } }
}

// MARK: ShareLink

/// What a share sheet shows of an item. UIKit's sheet makes its own preview: only the title goes there.
public struct SharePreview<Image: Transferable, Icon: Transferable> { let title: Text, image: Image?, icon: Icon? }
extension SharePreview {
  nonisolated public init(_ titleKey: LocalizedStringKey, image: Image, icon: Icon) { title = Text(titleKey); self.image = image; self.icon = icon }
  nonisolated public init(_ title: Text, image: Image, icon: Icon) { self.title = title; self.image = image; self.icon = icon }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image: Image, icon: Icon) { self.title = Text(title); self.image = image; self.icon = icon }
}
extension SharePreview where Icon == Never {
  nonisolated public init(_ titleKey: LocalizedStringKey, image: Image) { title = Text(titleKey); self.image = image; icon = nil }
  nonisolated public init(_ title: Text, image: Image) { self.title = title; self.image = image; icon = nil }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image: Image) { self.title = Text(title); self.image = image; icon = nil }
}
extension SharePreview where Image == Never {
  nonisolated public init(_ titleKey: LocalizedStringKey, icon: Icon) { title = Text(titleKey); image = nil; self.icon = icon }
  nonisolated public init(_ title: Text, icon: Icon) { self.title = title; image = nil; self.icon = icon }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, icon: Icon) { self.title = Text(title); image = nil; self.icon = icon }
}
extension SharePreview where Image == Never, Icon == Never {
  nonisolated public init(_ titleKey: LocalizedStringKey) { title = Text(titleKey); image = nil; icon = nil }
  nonisolated public init(_ title: Text) { self.title = title; image = nil; icon = nil }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S) { self.title = Text(title); image = nil; icon = nil }
}

public struct ShareLink<Data: RandomAccessCollection, PreviewImage: Transferable, PreviewIcon: Transferable, Label: View>: View where Data.Element: Transferable {
  /// Loads what the items give to others.
  let load: () async -> [Any], subject: Text?, message: Text?, label: Label
  nonisolated init(_ l: @escaping () async -> [Any], _ s: Text?, _ m: Text?, _ label: Label) { load = l; subject = s; message = m; self.label = label }
  public var body: some View { _ApxShareButton(load: load, subject: subject, message: message, label: label) }
}
struct _ApxShareButton<L: View>: View {
  let load: () async -> [Any], subject: Text?, message: Text?, label: L
  var body: some View { _ApxWithNode { n in Button { [weak n] in share(n) } label: { label } } }
  private func share(_ n: _ApxNode?) {
    guard let n else { return }
    let e = n.context.environment
    let subject = subject?.string(e), message = message?.string(e)
    Task { @MainActor in
      var items = await load()
      if items.isEmpty { return }
      if let message { items.insert(message, at: 0) }
      if n.isAlive, let c = n.context.host.controller as? UIViewController { _apxShare(items, subject: subject, from: c) }
    }
  }
}
func _apxShare(_ items: [Any], subject: String?, from c: UIViewController) {
  if items.isEmpty { return }
  var top = c
  while let p = top.presentedViewController { top = p }
  let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
  if let subject { sheet.setValue(subject, forKey: "subject") }
  sheet.completionWithItemsHandler = { _, _, _, _ in _apxOnMain { _ApxPresenter.next() } }        // an alert may have been asked for under it
  top.present(sheet, animated: true)
}
/// Gives the content its node, for what is not in the environment.
struct _ApxWithNode<C: View>: View {
  typealias Body = Never
  let content: (_ApxNode) -> C
  init(@ViewBuilder _ c: @escaping (_ApxNode) -> C) { content = c }
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxGivenNode ?? _ApxGivenNode(cx)
    n.context = cx; n.only(v.content(n), cx); return n
  }
}
final class _ApxGivenNode: _ApxNode {}

func _apxTransferParts<T: Transferable>(of t: T.Type) -> [_ApxTransferPart<T>] { T._apxTransferParts }
/// As UIKit's sheet takes it: a URL, a string or a picture as such, anything else as a file of its first type that can be written.
private func shared<T: Transferable>(_ v: T, _ folder: URL) async -> Any? {
  switch v {
  case let u as URL: return u
  case let s as String: return s
  case let a as AttributedString: return String(a.characters)
  default: break
  }
  for p in _apxTransferParts(of: T.self) where p._apxIsForOthers {
    guard let export = p.export, p.isOffered(v), let data = try? await export(v) else { continue }
    if p.type.conforms(to: .image), let i = UIImage(data: data) { return i }
    if p.type.conforms(to: .text), let s = String(data: data, encoding: .utf8) { return s }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = _apxPlace(in: folder, p.suggestedName?(v) ?? "Item", p.type)
    if (try? data.write(to: file)) != nil { return file }
  }
  _apxGap("ShareLink: a \(T.self) that gives nothing to others"); return nil
}
private func loader<C: Collection>(_ c: C) -> () async -> [Any] where C.Element: Transferable {
  {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shared-" + UUID().uuidString)
    var all: [Any] = []
    for v in c { if let x = await shared(v, folder) { all.append(x) } }
    return all
  }
}

extension View {
  nonisolated public func navigationDocument(_ url: URL) -> some View {
    _apxLook { $0.document = _ApxPageDocument(url: url, provider: { url.isFileURL ? NSItemProvider(contentsOf: url) ?? NSItemProvider() : _apxProvider(url) }, load: { [url] }) }
  }
  nonisolated public func navigationDocument<D: Transferable>(_ document: D) -> some View { _apxLook { $0.document = _ApxPageDocument(provider: { _apxProvider(document) }, load: loader(CollectionOfOne(document))) } }
  nonisolated public func navigationDocument<D: Transferable, I1: Transferable, I2: Transferable>(_ document: D, preview: SharePreview<I1, I2>) -> some View {
    _apxLook {
      $0.document = _ApxPageDocument(title: preview.title, picture: { e in (preview.image as? Image)?.picture(e) ?? (preview.icon as? Image)?.picture(e) }, provider: { _apxProvider(document) }, load: loader(CollectionOfOne(document)))
    }
  }
}
extension ShareLink {
  nonisolated public init(items: Data, subject: Text? = nil, message: Text? = nil, preview: @escaping (Data.Element) -> SharePreview<PreviewImage, PreviewIcon>, @ViewBuilder label: () -> Label) { self.init(loader(items), subject, message, label()) }
  nonisolated public init<I: Transferable>(item: I, subject: Text? = nil, message: Text? = nil, preview: SharePreview<PreviewImage, PreviewIcon>, @ViewBuilder label: () -> Label) where Data == CollectionOfOne<I> {
    self.init(loader(CollectionOfOne(item)), subject ?? preview.title, message, label())
  }
}
extension ShareLink where PreviewImage == Never, PreviewIcon == Never, Data.Element == URL {
  nonisolated public init(items: Data, subject: Text? = nil, message: Text? = nil, @ViewBuilder label: () -> Label) { self.init(loader(items), subject, message, label()) }
}
extension ShareLink where PreviewImage == Never, PreviewIcon == Never, Data.Element == String {
  nonisolated public init(items: Data, subject: Text? = nil, message: Text? = nil, @ViewBuilder label: () -> Label) { self.init(loader(items), subject, message, label()) }
}
extension ShareLink where PreviewImage == Never, PreviewIcon == Never {
  nonisolated public init(item: URL, subject: Text? = nil, message: Text? = nil, @ViewBuilder label: () -> Label) where Data == CollectionOfOne<URL> { self.init(loader(CollectionOfOne(item)), subject, message, label()) }
  nonisolated public init(item: String, subject: Text? = nil, message: Text? = nil, @ViewBuilder label: () -> Label) where Data == CollectionOfOne<String> { self.init(loader(CollectionOfOne(item)), subject, message, label()) }
}
/// The arrow, with "Share..." where nothing else is said.
public struct DefaultShareLinkLabel: View {
  let title: Text?
  public var body: some View { SwiftUI.Label { title ?? Text("Share\u{2026}") } icon: { Image(systemName: "square.and.arrow.up") } }
}
extension ShareLink where Label == DefaultShareLinkLabel {
  nonisolated public init<I: Transferable>(item: I, subject: Text? = nil, message: Text? = nil, preview: SharePreview<PreviewImage, PreviewIcon>) where Data == CollectionOfOne<I> { self.init(item: item, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: nil) } }
  nonisolated public init<I: Transferable>(_ titleKey: LocalizedStringKey, item: I, subject: Text? = nil, message: Text? = nil, preview: SharePreview<PreviewImage, PreviewIcon>) where Data == CollectionOfOne<I> { self.init(item: item, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: Text(titleKey)) } }
  nonisolated public init<I: Transferable>(_ title: Text, item: I, subject: Text? = nil, message: Text? = nil, preview: SharePreview<PreviewImage, PreviewIcon>) where Data == CollectionOfOne<I> { self.init(item: item, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: title) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, I: Transferable>(_ title: S, item: I, subject: Text? = nil, message: Text? = nil, preview: SharePreview<PreviewImage, PreviewIcon>) where Data == CollectionOfOne<I> { self.init(item: item, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: Text(title)) } }
  nonisolated public init(items: Data, subject: Text? = nil, message: Text? = nil, preview: @escaping (Data.Element) -> SharePreview<PreviewImage, PreviewIcon>) { self.init(items: items, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: nil) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, items: Data, subject: Text? = nil, message: Text? = nil, preview: @escaping (Data.Element) -> SharePreview<PreviewImage, PreviewIcon>) { self.init(items: items, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: Text(titleKey)) } }
  nonisolated public init(_ title: Text, items: Data, subject: Text? = nil, message: Text? = nil, preview: @escaping (Data.Element) -> SharePreview<PreviewImage, PreviewIcon>) { self.init(items: items, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: title) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, items: Data, subject: Text? = nil, message: Text? = nil, preview: @escaping (Data.Element) -> SharePreview<PreviewImage, PreviewIcon>) { self.init(items: items, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: Text(title)) } }
  @available(iOS 16, *) @_disfavoredOverload nonisolated public init(_ titleResource: LocalizedStringResource, items: Data, subject: Text? = nil, message: Text? = nil, preview: @escaping (Data.Element) -> SharePreview<PreviewImage, PreviewIcon>) { self.init(items: items, subject: subject, message: message, preview: preview) { DefaultShareLinkLabel(title: Text(titleResource)) } }
}
extension ShareLink where PreviewImage == Never, PreviewIcon == Never, Label == DefaultShareLinkLabel {
  nonisolated public init(item: URL, subject: Text? = nil, message: Text? = nil) where Data == CollectionOfOne<URL> { self.init(item: item, subject: subject, message: message) { DefaultShareLinkLabel(title: nil) } }
  nonisolated public init(item: String, subject: Text? = nil, message: Text? = nil) where Data == CollectionOfOne<String> { self.init(item: item, subject: subject, message: message) { DefaultShareLinkLabel(title: nil) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, item: URL, subject: Text? = nil, message: Text? = nil) where Data == CollectionOfOne<URL> { self.init(item: item, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(titleKey)) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, item: String, subject: Text? = nil, message: Text? = nil) where Data == CollectionOfOne<String> { self.init(item: item, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(titleKey)) } }
  nonisolated public init(_ title: Text, item: URL, subject: Text? = nil, message: Text? = nil) where Data == CollectionOfOne<URL> { self.init(item: item, subject: subject, message: message) { DefaultShareLinkLabel(title: title) } }
  nonisolated public init(_ title: Text, item: String, subject: Text? = nil, message: Text? = nil) where Data == CollectionOfOne<String> { self.init(item: item, subject: subject, message: message) { DefaultShareLinkLabel(title: title) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, item: URL, subject: Text? = nil, message: Text? = nil) where Data == CollectionOfOne<URL> { self.init(item: item, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(title)) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, item: String, subject: Text? = nil, message: Text? = nil) where Data == CollectionOfOne<String> { self.init(item: item, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(title)) } }
}
extension ShareLink where PreviewImage == Never, PreviewIcon == Never, Label == DefaultShareLinkLabel, Data.Element == URL {
  nonisolated public init(items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: nil) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(titleKey)) } }
  nonisolated public init(_ title: Text, items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: title) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(title)) } }
  @available(iOS 16, *) @_disfavoredOverload nonisolated public init(_ titleResource: LocalizedStringResource, items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(titleResource)) } }
}
extension ShareLink where PreviewImage == Never, PreviewIcon == Never, Label == DefaultShareLinkLabel, Data.Element == String {
  nonisolated public init(items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: nil) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(titleKey)) } }
  nonisolated public init(_ title: Text, items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: title) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(title)) } }
  @available(iOS 16, *) @_disfavoredOverload nonisolated public init(_ titleResource: LocalizedStringResource, items: Data, subject: Text? = nil, message: Text? = nil) { self.init(items: items, subject: subject, message: message) { DefaultShareLinkLabel(title: Text(titleResource)) } }
}
#endif
