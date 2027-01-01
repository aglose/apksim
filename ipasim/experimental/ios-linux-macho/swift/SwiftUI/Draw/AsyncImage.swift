// An image from a URL.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public enum AsyncImagePhase {
  case empty, success(Image), failure(any Error)
  public var image: Image? { if case .success(let i) = self { return i }; return nil }
  public var error: (any Error)? { if case .failure(let e) = self { return e }; return nil }
}
@usableFromInline final class _ApxAsyncImage<Content> {
  let url: URL?, scale: CGFloat, transaction: Transaction, content: (AsyncImagePhase) -> Content
  init(_ u: URL?, _ s: CGFloat, _ t: Transaction, _ c: @escaping (AsyncImagePhase) -> Content) { url = u; scale = s; transaction = t; content = c }
}
public struct AsyncImage<Content: View>: View {                                  // LAYOUT: probed; not @frozen (tests/layouts.py)
  public typealias Body = Never
  @usableFromInline var _apx: _ApxAsyncImage<Content>
  nonisolated public init(url: URL?, scale: CGFloat = 1, transaction: Transaction = Transaction(), @ViewBuilder content: @escaping (AsyncImagePhase) -> Content) { _apx = _ApxAsyncImage(url, scale, transaction, content) }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxAsyncNode<Content> ?? _ApxAsyncNode<Content>(cx)
    let was = n.image
    n.context = cx; n.image = v._apx
    if n !== old || was?.url != v._apx.url || was?.scale != v._apx.scale { n.load() }
    n.update(); return n
  }
}
extension AsyncImage {
  /// UNDOCUMENTED: the color of the standard placeholder.
  nonisolated public init(url: URL?, scale: CGFloat = 1) where Content == Image {
    self.init(url: url, scale: scale) { p in
      p.image ?? Image(uiImage: UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { c in UIColor.systemGray5.setFill(); c.fill(CGRect(x: 0, y: 0, width: 1, height: 1)) }).resizable()
    }
  }
}
extension AsyncImage {
  nonisolated public init<I: View, P: View>(url: URL?, scale: CGFloat = 1, @ViewBuilder content: @escaping (Image) -> I, @ViewBuilder placeholder: @escaping () -> P) where Content == _ConditionalContent<I, P> {
    self.init(url: url, scale: scale) { if let image = $0.image { content(image) } else { placeholder() } }
  }
}
final class _ApxAsyncNode<Content: View>: _ApxNode {
  var image: _ApxAsyncImage<Content>?
  private var phase = AsyncImagePhase.empty, task: URLSessionDataTask?, turn = 0
  override func update() { if let image { only(_apxTracking(self) { image.content(phase) }, context) } }
  func load() {
    task?.cancel(); task = nil; phase = .empty; turn += 1
    guard let url = image?.url else { return }
    let mine = turn, scale = image!.scale
    // `URLSession.shared` keeps what the server lets it keep.
    let t = URLSession.shared.dataTask(with: url) { [weak self] data, answer, error in
      let i = data.flatMap { UIImage(data: $0, scale: scale) }
      let code = (answer as? HTTPURLResponse)?.statusCode ?? 200
      _apxOnMain {
        guard let self, self.isAlive, self.turn == mine else { return }
        self.task = nil
        self.phase = if let i, code < 400 { .success(Image(uiImage: i)) } else { .failure(error ?? URLError(.cannotDecodeContentData)) }
        self.invalidate(self.image?.transaction)
      }
    }
    task = t; t.resume()
  }
  override func end() { task?.cancel(); super.end() }
}
#endif
