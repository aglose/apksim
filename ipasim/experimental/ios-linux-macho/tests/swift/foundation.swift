// URLSession, notifications, files, JSON, defaults, dates and queues.
import Foundation
import UIKit
import os.log

struct Item: Codable, Equatable { var id: Int; var name: String; var date: Date? }

enum LoadError: Error { case status(Int), empty }

final class Client: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate {
  static let shared = Client()
  private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
  private let queue = DispatchQueue(label: "client", qos: .userInitiated, attributes: .concurrent)
  private var observers: [NSObjectProtocol] = []

  func load(_ url: URL, completion: @escaping (Result<[Item], Error>) -> Void) {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try? JSONEncoder().encode(Item(id: 1, name: "a", date: nil))
    let task = session.dataTask(with: request) { data, response, error in
      if let error = error as? URLError, error.code == .notConnectedToInternet { return completion(.failure(error)) }
      guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), let data = data else {
        return completion(.failure(LoadError.status((response as? HTTPURLResponse)?.statusCode ?? 0)))
      }
      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601
      decoder.keyDecodingStrategy = .convertFromSnakeCase
      let result = Result { try decoder.decode([Item].self, from: data) }
      DispatchQueue.main.async { completion(result) }
    }
    task.priority = URLSessionTask.highPriority
    task.resume()
  }

  func load(_ url: URL) async throws -> [Item] {
    let (data, response) = try await URLSession.shared.data(from: url)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LoadError.empty }
    let (more, _) = try await session.data(for: URLRequest(url: url))
    let (file, _) = try await session.download(from: url)
    try? FileManager.default.removeItem(at: file)
    return try JSONDecoder().decode([Item].self, from: data + more)
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let target = documents.appendingPathComponent(downloadTask.originalRequest?.url?.lastPathComponent ?? "file")
    do {
      if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
      try FileManager.default.moveItem(at: location, to: target)
    } catch let error as NSError {
      print(error.domain, error.code, error.localizedDescription)
    }
  }
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                  totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
    print(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
  }
  func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust, let trust = challenge.protectionSpace.serverTrust {
      completionHandler(.useCredential, URLCredential(trust: trust))
    } else {
      completionHandler(.performDefaultHandling, nil)
    }
  }

  func observe() {
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { note in
      print(note.name.rawValue, note.userInfo ?? [:])
    })
    center.post(name: .itemsChanged, object: self, userInfo: ["count": 1])
    queue.async(flags: .barrier) { [weak self] in self?.observers.removeAll() }
    queue.asyncAfter(deadline: .now() + .milliseconds(200)) {}
    let group = DispatchGroup()
    group.enter()
    group.notify(queue: .main) { print("done") }
    group.leave()
    let semaphore = DispatchSemaphore(value: 1)
    _ = semaphore.wait(timeout: .now() + 1)
    semaphore.signal()
    let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { $0.invalidate() }
    RunLoop.main.add(timer, forMode: .common)
    let source = DispatchSource.makeTimerSource(queue: queue)
    source.schedule(deadline: .now(), repeating: .seconds(1))
    source.setEventHandler { source.cancel() }
    source.resume()
  }
}

extension Notification.Name { static let itemsChanged = Notification.Name("itemsChanged") }

func files() throws {
  let manager = FileManager.default
  let caches = try manager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
  try manager.createDirectory(at: caches.appendingPathComponent("a", isDirectory: true), withIntermediateDirectories: true, attributes: nil)
  let names = try manager.contentsOfDirectory(at: caches, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey], options: .skipsHiddenFiles)
  let size = try names.first?.resourceValues(forKeys: [.fileSizeKey]).fileSize
  let attributes = try manager.attributesOfItem(atPath: caches.path)
  _ = (attributes[.modificationDate] as? Date, attributes[.size] as? NSNumber, size)
  try Data("text".utf8).write(to: caches.appendingPathComponent("b"), options: .atomic)
  let json = try JSONSerialization.jsonObject(with: Data(contentsOf: caches), options: [.allowFragments]) as? [String: Any]
  _ = try JSONSerialization.data(withJSONObject: json ?? [:], options: [.prettyPrinted, .sortedKeys])
  let archived = try NSKeyedArchiver.archivedData(withRootObject: "a" as NSString, requiringSecureCoding: true)
  _ = try NSKeyedUnarchiver.unarchivedObject(ofClass: NSString.self, from: archived)
  if let path = Bundle.main.path(forResource: "data", ofType: "json"), let url = Bundle.main.url(forResource: "a", withExtension: nil) {
    _ = try (String(contentsOfFile: path, encoding: .utf8), String(contentsOf: url))
  }
  let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
  let defaults = UserDefaults.standard
  defaults.register(defaults: ["a": true])
  defaults.set(version, forKey: "version")
  _ = (defaults.bool(forKey: "a"), defaults.string(forKey: "version"), defaults.object(forKey: "x") as? [String])
}

func dates() -> String {
  let formatter = DateFormatter()
  formatter.dateStyle = .medium
  formatter.timeStyle = .none
  formatter.locale = Locale(identifier: "en_US_POSIX")
  formatter.timeZone = TimeZone(secondsFromGMT: 0)
  formatter.setLocalizedDateFormatFromTemplate("MMMd")
  var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
  components.day? += 1
  let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
  let days = Calendar(identifier: .gregorian).dateComponents([.day], from: Date(), to: tomorrow).day!
  let number = NumberFormatter()
  number.numberStyle = .currency
  number.maximumFractionDigits = 2
  let relative = RelativeDateTimeFormatter()
  relative.unitsStyle = .full
  let measurement = Measurement(value: 3, unit: UnitLength.kilometers).converted(to: .miles)
  return formatter.string(from: tomorrow) + (number.string(from: 3.5) ?? "") + relative.localizedString(for: tomorrow, relativeTo: Date())
    + ISO8601DateFormatter().string(from: Date()) + MeasurementFormatter().string(from: measurement) + "\(days)"
}

func text(_ string: String) throws -> [String] {
  let expression = try NSRegularExpression(pattern: "[a-z]+", options: .caseInsensitive)
  let all = NSRange(string.startIndex..., in: string)
  let found = expression.matches(in: string, options: [], range: all).compactMap { Range($0.range, in: string).map { String(string[$0]) } }
  let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ",")
  let escaped = string.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
  var components = URLComponents(string: "https://example.com")
  components?.queryItems = [URLQueryItem(name: "q", value: escaped)]
  let predicate = NSPredicate(format: "name CONTAINS[cd] %@", string)
  return (found as NSArray).filtered(using: predicate) as? [String] ?? trimmed
}

final class Model: NSObject {
  @objc dynamic var value = 0
  var token: NSKeyValueObservation?
  func watch() {
    token = observe(\.value, options: [.new, .old]) { model, change in print(model.value, change.newValue ?? 0) }
    let operations = OperationQueue()
    operations.maxConcurrentOperationCount = 2
    let block = BlockOperation { print("ran") }
    block.addDependency(Operation())
    operations.addOperation(block)
    operations.addOperation { }
    let log = OSLog(subsystem: "app", category: "model")
    os_log("value %{public}d", log: log, type: .info, value)
    perform(#selector(NSObject.description), with: nil, afterDelay: 0.1)
    NSObject.cancelPreviousPerformRequests(withTarget: self)
    objc_sync_enter(self)
    objc_sync_exit(self)
  }
  override func isEqual(_ object: Any?) -> Bool { (object as? Model)?.value == value }
  override var hash: Int { value }
}
