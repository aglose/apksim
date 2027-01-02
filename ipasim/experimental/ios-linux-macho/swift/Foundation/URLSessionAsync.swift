// URLSession's `async` methods as documented. Cancelling the Swift task cancels the transfer.
private final class Transfer: @unchecked Sendable {
  private let lock = NSLock()
  private var task: URLSessionTask?
  private var cancelled = false

  func start(_ task: URLSessionTask, _ delegate: URLSessionTaskDelegate?) {
    if #available(iOS 15.0, *) { task.delegate = delegate }
    lock.lock()
    self.task = task
    let cancelled = self.cancelled
    lock.unlock()
    if cancelled { task.cancel() }
    task.resume()
  }
  func cancel() {
    lock.lock()
    cancelled = true
    let task = self.task
    lock.unlock()
    task?.cancel()
  }
}

@available(iOS 13.0, *)
extension URLSession {
  private func run<Value>(_ delegate: URLSessionTaskDelegate?,
                          _ make: (@escaping @Sendable (Value?, URLResponse?, Error?) -> Void) -> URLSessionTask) async throws -> (Value, URLResponse) {
    let transfer = Transfer()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (done: CheckedContinuation<(Value, URLResponse), Error>) in
        transfer.start(make { value, response, error in
          if let value = value, let response = response, error == nil {
            done.resume(returning: (value, response))
          } else {
            done.resume(throwing: error ?? URLError(.unknown))
          }
        }, delegate)
      }
    } onCancel: {
      transfer.cancel()
    }
  }

  public func data(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
    try await run(delegate) { self.dataTask(with: request, completionHandler: $0) }
  }
  public func data(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
    try await run(delegate) { self.dataTask(with: url, completionHandler: $0) }
  }
  public func upload(for request: URLRequest, fromFile fileURL: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
    try await run(delegate) { self.uploadTask(with: request, fromFile: fileURL, completionHandler: $0) }
  }
  public func upload(for request: URLRequest, from bodyData: Data, delegate: URLSessionTaskDelegate? = nil) async throws -> (Data, URLResponse) {
    try await run(delegate) { self.uploadTask(with: request, from: bodyData, completionHandler: $0) }
  }
  public func download(for request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> (URL, URLResponse) {
    try await run(delegate) { done in self.downloadTask(with: request) { done(kept($0), $1, $2) } }
  }
  public func download(from url: URL, delegate: URLSessionTaskDelegate? = nil) async throws -> (URL, URLResponse) {
    try await run(delegate) { done in self.downloadTask(with: url) { done(kept($0), $1, $2) } }
  }
}

/// The session removes its file as soon as the completion handler returns: the caller gets one that is left to it.
private func kept(_ file: URL?) -> URL? {
  guard let file = file else { return nil }
  let mine = FileManager.default.temporaryDirectory.appendingPathComponent("CFNetworkDownload_\(UUID().uuidString).tmp")
  do { try FileManager.default.moveItem(at: file, to: mine) } catch { return nil }
  return mine
}

@available(iOS 13.0, *)
extension URLSessionWebSocketTask {
  public func send(_ message: Message) async throws {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      send(message) { if let error = $0 { done.resume(throwing: error) } else { done.resume() } }
    }
  }
  public func receive() async throws -> Message {
    try await withCheckedThrowingContinuation { done in receive { done.resume(with: $0) } }
  }
}
