// https://developer.apple.com/documentation/tipkit
// What happened to the tips of this app, kept in one JSON file (UNDOCUMENTED: a device's file is another), and which may be shown.
import Foundation
import Observation
import UIKit

@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)

private func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

struct KeptDonation: Codable {
  var date: Date, info: Data
}

final class TipStore: @unchecked Sendable {
  static let shared = TipStore()

  struct Record: Codable {
    var count = 0, seconds: TimeInterval = 0
    var invalidated: String?
  }
  struct Kept: Codable {
    var tips: [String: Record] = [:]
    var events: [String: [KeptDonation]] = [:]
    var parameters: [String: Data] = [:]
    var lastNew: Date?  // when a tip was shown that had not been shown before
  }

  private let lock = NSLock()
  private var kept = Kept()
  private var transient: [String: Data] = [:]
  private var file: URL?  // nil until configure()
  private var resets = false  // the file goes when it is known
  private var frequency: TimeInterval = 0
  private var watchers: [UUID: @Sendable () -> Void] = [:]
  private var shown: [String: TimeInterval] = [:]  // on the screen, and since when: uptime, which a date that is set does not change
  private var longest: [String: TimeInterval] = [:]  // the MaxDisplayDuration of those
  private var asleep = false  // the app is not in front: no time passes for them
  private var next: (id: String, until: TimeInterval)?  // the new tip that is about to come to the screen, and the uptime until which it may
  private var late: Set<String> = []  // those that had that place and did not come: they are in a view that is not seen
  private var showAll = false, hideAll = false, show: [ObjectIdentifier] = [], hide: [ObjectIdentifier] = []

  private init() {
    let center = NotificationCenter.default
    // The app may be ended without a word once it is not in front.
    for name in [UIApplication.willResignActiveNotification, UIApplication.willTerminateNotification] {
      _ = center.addObserver(forName: name, object: nil, queue: nil) { [unowned self] _ in sleep(true) }
    }
    _ = center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [unowned self] _ in sleep(false) }
  }

  private func locked<T>(_ body: () throws -> T) rethrows -> T {
    lock.lock()
    defer { lock.unlock() }
    return try body()
  }

  private func change(_ body: () -> Void) {
    let told: [@Sendable () -> Void] = locked {
      body()
      if let file, let data = try? JSONEncoder().encode(kept) { try? data.write(to: file, options: .atomic) }
      return Array(watchers.values)
    }
    for one in told { one() }
  }

  // MARK: The file

  func configure(at folder: URL, frequency seconds: TimeInterval) throws {
    let url = folder.appendingPathComponent(".tipkit.json")
    try locked {
      if file != nil { throw TipKitError.tipsDatastoreAlreadyConfigured }
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      if resets { try? FileManager.default.removeItem(at: url) }
      resets = false
      if let data = try? Data(contentsOf: url), let old = try? JSONDecoder().decode(Kept.self, from: data) { kept = old }
      file = url
      frequency = seconds
    }
    change {}
  }

  // "Must be called before configure": which folder it is about is known then.
  func resetFile() throws {
    try locked {
      if file != nil { throw TipKitError.tipsDatastoreAlreadyConfigured }
      kept = Kept()
      resets = true
    }
  }

  // MARK: Those who want to know

  func watch(_ body: @escaping @Sendable () -> Void) -> UUID {
    let id = UUID()
    locked { watchers[id] = body }
    return id
  }
  func unwatch(_ id: UUID) { _ = locked { watchers.removeValue(forKey: id) } }

  /// The value now, and each time it is another after a change.
  func updates<T: Equatable & Sendable>(_ value: @escaping @Sendable () -> T) -> AsyncStream<T> { updates(value) { $0 == $1 } }

  func updates<T: Sendable>(_ value: @escaping @Sendable () -> T, same: @escaping @Sendable (T, T) -> Bool) -> AsyncStream<T> {
    AsyncStream { continuation in
      let last = Last<T>()
      let tell: @Sendable () -> Void = {
        let now = value()
        if last.take(now, same) { continuation.yield(now) }
      }
      let id = watch(tell)
      continuation.onTermination = { [weak self] _ in self?.unwatch(id) }
      tell()
    }
  }

  private final class Last<T>: @unchecked Sendable {
    private var value: T?
    private let lock = NSLock()
    func take(_ new: T, _ same: (T, T) -> Bool) -> Bool {
      lock.lock()
      defer { lock.unlock() }
      if let value, same(value, new) { return false }
      value = new
      return true
    }
  }

  // MARK: Parameters and events

  // "Tips must be configured before a parameter's value will be updated."
  func value(of id: String, transient short: Bool) -> Data? { locked { short ? transient[id] : kept.parameters[id] } }
  func set(_ data: Data, for id: String, transient short: Bool) {
    guard locked({ file != nil }) else { return }
    change { if short { transient[id] = data } else { kept.parameters[id] = data } }
  }

  func donations(to event: String) -> [KeptDonation] { locked { kept.events[event] ?? [] } }
  func donate(_ info: Data, to event: String, limit: Tips.DonationLimit?) {
    guard locked({ file != nil }) else { return }
    change {
      var all = kept.events[event] ?? []
      all.append(KeptDonation(date: Date(), info: info))
      if let age = limit?.maximumAge?.seconds { all.removeAll { $0.date < Date().addingTimeInterval(-age) } }
      if let most = limit?.maximumCount, all.count > most { all.removeFirst(all.count - most) }
      kept.events[event] = all
    }
  }
  func forget(event: String) { change { kept.events[event] = nil } }

  // MARK: Tips

  // The order of the four is documented.
  func override(showAll: Bool? = nil, hideAll: Bool? = nil, show: [any Tip.Type] = [], hide: [any Tip.Type] = []) {
    change {
      if let showAll { self.showAll = showAll }
      if let hideAll { self.hideAll = hideAll }
      self.show += show.map { ObjectIdentifier($0) }
      self.hide += hide.map { ObjectIdentifier($0) }
    }
  }

  /// Whether a view may show it now. Of several new tips that could come in one pass only the first may, unless there is no display frequency.
  func mayShow(_ tip: any Tip) -> Bool {
    guard status(of: tip) == .available else { return false }
    let tip = (tip as? AnyTip)?.wrapped ?? tip
    let id = tip.id, kind = ObjectIdentifier(type(of: tip))
    let ignores = tip.options.contains { ($0 as? Tips.IgnoresDisplayFrequency)?.value == true }
    return locked {
      if frequency <= 0 || ignores || showAll || show.contains(kind) || shown[id] != nil || kept.tips[id]?.count ?? 0 > 0 || late.contains(id) { return true }
      let now = uptime()
      if let next, next.id != id, next.until > now { return false }
      if next?.id != id {
        next = (id, now + 1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.01) { [self] in
          guard locked({ next?.id == id }) else { return }
          change {
            next = nil
            late.insert(id)
          }
        }
      }
      return true
    }
  }

  func status(of tip: any Tip) -> Tips.Status {
    let tip = (tip as? AnyTip)?.wrapped ?? tip
    let id = tip.id, kind = ObjectIdentifier(type(of: tip))
    var most = Int.max, longest = TimeInterval.infinity, ignores = false
    for option in tip.options {
      switch option {
      case let o as Tips.MaxDisplayCount: most = o.value
      case let o as Tips.MaxDisplayDuration: longest = o.value
      case let o as Tips.IgnoresDisplayFrequency: ignores = o.value
      default: break
      }
    }
    let early: Tips.Status? = locked {
      if show.contains(kind) { return .available }
      if hide.contains(kind) { return .pending }
      if file == nil { return .pending }
      let record = kept.tips[id] ?? Record()
      if let reason = record.invalidated.flatMap(Tips.InvalidationReason.init(kept:)) { return .invalidated(reason) }
      if showAll { return .available }
      if hideAll { return .pending }
      if shown[id] == nil, record.count >= most { return .invalidated(.displayCountExceeded) }
      if record.seconds + (shown[id].map { asleep ? 0 : uptime() - $0 } ?? 0) >= longest { return .invalidated(.displayDurationExceeded) }
      // "Display frequency only applies to tips that have not appeared."
      if record.count == 0, !ignores, let last = kept.lastNew, Date().timeIntervalSince(last) < frequency { return .pending }
      return nil
    }
    if let early { return early }
    return tip.rules.allSatisfy { $0.holds() } ? .available : .pending
  }

  func invalidate(_ id: String, _ reason: Tips.InvalidationReason) {
    change { kept.tips[id, default: Record()].invalidated = reason.kept }
  }
  func reset(_ id: String) {
    change { kept.tips[id] = nil }
  }

  // A tip counts as displayed each time that it comes to the screen.
  func appeared(_ tip: any Tip) {
    let id = tip.id
    change {
      if kept.tips[id, default: Record()].count == 0 { kept.lastNew = Date() }
      kept.tips[id, default: Record()].count += 1
      shown[id] = uptime()
      longest[id] = tip.options.lazy.compactMap { ($0 as? Tips.MaxDisplayDuration)?.value }.last
      if next?.id == id { next = nil }
      late.remove(id)
    }
    wait(for: id)
  }
  private func wait(for id: String) {
    guard let left = locked({ longest[id].map { $0 - (kept.tips[id]?.seconds ?? 0) } }) else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + max(left, 0) + 0.01) { [self] in change {} }
  }
  private func sleep(_ now: Bool) {
    guard locked({ asleep != now && !shown.isEmpty }) else { return locked { asleep = now } }
    change {
      for (id, since) in shown {
        if now { kept.tips[id, default: Record()].seconds += uptime() - since }
        shown[id] = uptime()
      }
      asleep = now
    }
    if !now { for id in locked({ Array(shown.keys) }) { wait(for: id) } }
  }
  func disappeared(_ id: String) {
    change {
      longest[id] = nil
      if let since = shown.removeValue(forKey: id), !asleep { kept.tips[id, default: Record()].seconds += uptime() - since }
    }
  }
}

// MARK: Configuration

extension Tips {
  public struct ConfigurationOption: Sendable {
    enum Kind: Sendable { case location(URL), frequency(TimeInterval), cloud(Bool) }
    let kind: Kind

    public struct CloudKitContainer: Equatable, Sendable {
      let name: String?
      public static var automatic: CloudKitContainer { CloudKitContainer(name: nil) }
      public static func named(_ containerName: String) -> CloudKitContainer { CloudKitContainer(name: containerName) }
    }
    public struct DatastoreLocation: Equatable, Sendable {
      let url: URL
      public static var applicationDefault: DatastoreLocation {
        DatastoreLocation(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])
      }
      public static func groupContainer(identifier: String) throws -> DatastoreLocation {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
          throw TipKitError.missingGroupContainerEntitlements
        }
        return DatastoreLocation(url: url)
      }
      public static func url(_ url: URL) -> DatastoreLocation { DatastoreLocation(url: url) }
    }
    public struct DisplayFrequency: Equatable, Sendable {
      let seconds: TimeInterval
      public static var immediate: DisplayFrequency { DisplayFrequency(seconds: 0) }
      public static var hourly: DisplayFrequency { DisplayFrequency(seconds: 3600) }
      public static var daily: DisplayFrequency { DisplayFrequency(seconds: 86400) }
      public static var weekly: DisplayFrequency { DisplayFrequency(seconds: 7 * 86400) }
      public static var monthly: DisplayFrequency { DisplayFrequency(seconds: 30 * 86400) }
    }

    public static func cloudKitContainer(_ cloudKitContainer: CloudKitContainer?) -> ConfigurationOption {
      ConfigurationOption(kind: .cloud(cloudKitContainer != nil))
    }
    public static func datastoreLocation(_ storeLocation: DatastoreLocation) -> ConfigurationOption { ConfigurationOption(kind: .location(storeLocation.url)) }
    public static func displayFrequency(_ displayFrequency: DisplayFrequency) -> ConfigurationOption {
      ConfigurationOption(kind: .frequency(displayFrequency.seconds))
    }
  }

  public static func configure(_ configuration: [ConfigurationOption] = []) throws {
    var folder = ConfigurationOption.DatastoreLocation.applicationDefault.url, frequency: TimeInterval = 0
    for option in configuration {
      switch option.kind {
      case .location(let url): folder = url
      case .frequency(let seconds): frequency = seconds
      case .cloud(let wanted): if wanted { gap("TipKit: the datastore is not synced with CloudKit") }
      }
    }
    try TipStore.shared.configure(at: folder, frequency: frequency)
  }

  public static func resetDatastore() throws { try TipStore.shared.resetFile() }
  public static func showAllTipsForTesting() { TipStore.shared.override(showAll: true) }
  public static func hideAllTipsForTesting() { TipStore.shared.override(hideAll: true) }
  public static func showTipsForTesting(_ tips: [any Tip.Type]) { TipStore.shared.override(show: tips) }
  public static func hideTipsForTesting(_ tips: [any Tip.Type]) { TipStore.shared.override(hide: tips) }
}

// MARK: Groups

public final class TipGroup: Observable, @unchecked Sendable {
  public enum Priority: Hashable, Sendable { case firstAvailable, ordered }
  private let tips: [any Tip], priority: Priority
  private let registrar = ObservationRegistrar()
  private var watcher: UUID?
  private var current: (any Tip)?

  public init(_ priority: Priority = .firstAvailable, @Tips.GroupBuilder _ builder: () -> [any Tip]) {
    tips = builder()
    self.priority = priority
    current = Self.pick(tips, priority)
    watcher = TipStore.shared.watch { [weak self] in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
    }
  }
  deinit { if let watcher { TipStore.shared.unwatch(watcher) } }

  private static func pick(_ tips: [any Tip], _ priority: Priority) -> (any Tip)? {
    for tip in tips {
      switch tip.status {
      case .available: return tip
      case .invalidated: continue
      case .pending: if priority == .ordered { return nil }
      }
    }
    return nil
  }

  @MainActor private func refresh() {
    let new = Self.pick(tips, priority)
    guard new?.id != current?.id else { return }
    registrar.withMutation(of: self, keyPath: \.currentTip) { current = new }
  }

  @MainActor public var currentTip: (any Tip)? {
    registrar.access(self, keyPath: \.currentTip)
    // A change is told a moment later; who asks in between gets what is so now.
    if let current, current.shouldDisplay { return current }
    return Self.pick(tips, priority)
  }

  public var currentTipUpdates: some AsyncSequence<any Tip, Never> {
    let tips = tips, priority = priority
    return TipStore.shared.updates({ Self.pick(tips, priority) }) { $0?.id == $1?.id }.compactMap { $0 }
  }
}
