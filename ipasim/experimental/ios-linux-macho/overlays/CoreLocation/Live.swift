// Core Location for `async`: live updates, a monitor of conditions, and the sessions that ask for permission. All of it is over the kit's
// CLLocationManager, so the runner's `location` and `permissions` move these too.
@_exported import CoreLocation
import Foundation

/// The sessions that an app holds, and who is told when that is another one. On the main thread.
@MainActor private enum Sessions {
  static var service = Set<ObjectIdentifier>(), background = Set<ObjectIdentifier>()
  static let listeners = NSHashTable<Listener>.weakObjects()
  /// Documented: with this key only a CLServiceSession asks for permission, and nothing is told without one.
  static let areExplicit = Bundle.main.object(forInfoDictionaryKey: "NSLocationRequireExplicitServiceSession") as? Bool ?? false
  static let hasBackgroundMode = (Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String])?.contains("location") ?? false
  static var isMissing: Bool { areExplicit && service.isEmpty }
  static func changed() { for l in listeners.allObjects { l.sessionsChanged() } }
}
/// One session: over when it is told so or when nobody holds it.
private final class Token: @unchecked Sendable {
  let isBackground: Bool
  init(background: Bool) {
    isBackground = background
    let id = ObjectIdentifier(self)
    onMain { if background { Sessions.background.insert(id) } else { Sessions.service.insert(id) }; Sessions.changed() }
  }
  func end() {
    let id = ObjectIdentifier(self), background = isBackground
    onMain { if (background ? Sessions.background.remove(id) : Sessions.service.remove(id)) != nil { Sessions.changed() } }
  }
  deinit { end() }
}
/// In the order of the calls, which tasks do not promise.
private func onMain(_ f: @escaping @MainActor @Sendable () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated(f) } }

/// A manager and its delegate, for one who listens. Lives on the main thread, as the manager tells things there.
@MainActor private final class Listener: NSObject, @preconcurrency CLLocationManagerDelegate {
  let manager = CLLocationManager()
  private let tell: (CLLocation?, Status) -> Void
  private let wantsPlaces: Bool
  init(places: Bool, asks: Bool, _ f: @escaping (CLLocation?, Status) -> Void) {
    wantsPlaces = places; tell = f
    super.init()
    manager.delegate = self
    Sessions.listeners.add(self)
    sessionsChanged()
    // Documented: who reads updates or events has asked for "when in use" by that.
    if asks && !Sessions.areExplicit { manager.requestWhenInUseAuthorization() }
  }
  /// Documented: while there is a background session an app hears of all this in the background too; the mode is needed for it.
  func sessionsChanged() {
    manager.allowsBackgroundLocationUpdates = Sessions.hasBackgroundMode && !Sessions.background.isEmpty
    if !wantsPlaces { return }
    if Sessions.isMissing { manager.stopUpdatingLocation(); say(nil) } else { manager.startUpdatingLocation() }
  }
  func end() { manager.delegate = nil; manager.stopUpdatingLocation(); Sessions.listeners.remove(self) }
  private func say(_ l: CLLocation?) { tell(l, Status(manager.authorizationStatus, isMissing: Sessions.isMissing)) }
  func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) { say(l.last) }
  func locationManager(_ m: CLLocationManager, didFailWithError e: any Error) { say(nil) }
  func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { if !wantsPlaces || m.authorizationStatus == .notDetermined { say(nil) } }
}
/// What keeps the places from an app.
private struct Status: Sendable {
  let isDenied: Bool, isRestricted: Bool, isAsked: Bool, isMissing: Bool, isAlways: Bool
  init(_ s: CLAuthorizationStatus, isMissing: Bool) {
    isDenied = s == .denied; isRestricted = s == .restricted; isAsked = s == .notDetermined && !isMissing; self.isMissing = isMissing; isAlways = s == .authorizedAlways
  }
  var isAllowed: Bool { !isDenied && !isRestricted && !isAsked && !isMissing }
}
/// Holds the listener for as long as the sequence is read.
private final class Hold: @unchecked Sendable {
  private var listener: Listener?, isOver = false       // on the main thread
  func start(places: Bool, asks: Bool, _ f: @escaping @Sendable (CLLocation?, Status) -> Void) {
    onMain { if !self.isOver { self.listener = Listener(places: places, asks: asks, f) } }
  }
  func end() { onMain { self.isOver = true; self.listener?.end(); self.listener = nil } }
}
/// What an iterator reads: it ends with the last copy of the iterator, also when the reader leaves its loop.
private final class Source<T: Sendable> {
  private var stream: AsyncStream<T>.Iterator
  private let end: () -> Void
  init(_ start: (AsyncStream<T>.Continuation) -> () -> Void) {
    let (s, c) = AsyncStream.makeStream(of: T.self)
    stream = s.makeAsyncIterator()
    let stop = start(c)
    end = { c.finish(); stop() }
  }
  convenience init(places: Bool, asks: Bool, _ f: @escaping @Sendable (CLLocation?, Status, AsyncStream<T>.Continuation) -> Void) {
    self.init { c in
      let hold = Hold()
      hold.start(places: places, asks: asks) { f($0, $1, c) }
      return { hold.end() }
    }
  }
  func next() async -> T? { await stream.next() }
  deinit { end() }
}

// MARK: Updates

public struct CLLocationUpdate: @unchecked Sendable {
  public let location: CLLocation?
  public let stationary: Bool
  public let authorizationDenied: Bool, authorizationDeniedGlobally: Bool, authorizationRestricted: Bool, authorizationRequestInProgress: Bool
  public let insufficientlyInUse: Bool, locationUnavailable: Bool, accuracyLimited: Bool, serviceSessionRequired: Bool
  public var isStationary: Bool { stationary }
  fileprivate init(_ l: CLLocation?, _ s: Status, stationary: Bool) {
    location = l; self.stationary = stationary
    authorizationDenied = s.isDenied; authorizationRestricted = s.isRestricted; authorizationRequestInProgress = s.isAsked
    serviceSessionRequired = s.isMissing; locationUnavailable = l == nil && s.isAllowed
    authorizationDeniedGlobally = false; insufficientlyInUse = false; accuracyLimited = false
  }
  public enum LiveConfiguration: Hashable, Sendable { case `default`, automotiveNavigation, otherNavigation, fitness, airborne, maritime }
  /// The place at once and with each move of the phone. UNDOCUMENTED here: between moves a phone stands still, which the update after each
  /// place says. The configuration changes nothing, as the runner's phone knows its place exactly.
  public static func liveUpdates(_ configuration: LiveConfiguration = .default) -> Updates { Updates() }
  public struct Updates: AsyncSequence, Sendable {
    public typealias Element = CLLocationUpdate
    public func makeAsyncIterator() -> Iterator { Iterator() }
    public struct Iterator: AsyncIteratorProtocol {
      private let source = Source<CLLocationUpdate>(places: true, asks: true) { l, status, c in
        c.yield(CLLocationUpdate(l, status, stationary: false))
        if l != nil { c.yield(CLLocationUpdate(l, status, stationary: true)) }
      }
      public mutating func next() async throws -> CLLocationUpdate? { await source.next() }
    }
  }
}

// MARK: Conditions

public protocol CLCondition: Codable, Sendable {}
public actor CLMonitor {
  public struct CircularGeographicCondition: CLCondition, @unchecked Sendable {
    public var center: CLLocationCoordinate2D, radius: CLLocationDistance
    public init(center: CLLocationCoordinate2D, radius: CLLocationDistance) { self.center = center; self.radius = radius }
    private enum CodingKeys: String, CodingKey { case latitude, longitude, radius }
    public init(from d: any Decoder) throws {
      let c = try d.container(keyedBy: CodingKeys.self)
      center = CLLocationCoordinate2D(latitude: try c.decode(Double.self, forKey: .latitude), longitude: try c.decode(Double.self, forKey: .longitude))
      radius = try c.decode(Double.self, forKey: .radius)
    }
    public func encode(to e: any Encoder) throws {
      var c = e.container(keyedBy: CodingKeys.self)
      try c.encode(center.latitude, forKey: .latitude); try c.encode(center.longitude, forKey: .longitude); try c.encode(radius, forKey: .radius)
    }
    fileprivate func has(_ l: CLLocation) -> Bool { CLCircularRegion(center: center, radius: radius, identifier: "").contains(l.coordinate) }
  }
  /// No beacon is near this phone: such a condition is not supported, and its events say so.
  public struct BeaconIdentityCondition: CLCondition, Sendable {
    public var uuid: UUID, major: UInt16?, minor: UInt16?
    public init(uuid: UUID) { self.uuid = uuid }
    public init(uuid: UUID, major: UInt16) { self.uuid = uuid; self.major = major }
    public init(uuid: UUID, major: UInt16, minor: UInt16) { self.uuid = uuid; self.major = major; self.minor = minor }
  }
  public struct Event: Sendable {
    public typealias State = __CLMonitoringState
    public let identifier: String, state: State, date: Date, refinement: (any CLCondition)?
    public let authorizationDenied: Bool, authorizationDeniedGlobally: Bool, authorizationRestricted: Bool, authorizationRequestInProgress: Bool
    public let insufficientlyInUse: Bool, accuracyLimited: Bool, conditionUnsupported: Bool, conditionLimitExceeded: Bool, persistenceUnavailable: Bool
    public let serviceSessionRequired: Bool
    fileprivate init(_ id: String, _ s: State, _ a: Status? = nil, unsupported: Bool = false, limit: Bool = false) {
      identifier = id; state = s; date = Date(); refinement = nil
      authorizationDenied = a?.isDenied ?? false; authorizationRestricted = a?.isRestricted ?? false; authorizationRequestInProgress = a?.isAsked ?? false
      conditionUnsupported = unsupported; conditionLimitExceeded = limit
      authorizationDeniedGlobally = false; insufficientlyInUse = false; accuracyLimited = false; persistenceUnavailable = false; serviceSessionRequired = a?.isMissing ?? false
    }
  }
  public struct Record: Sendable { public let condition: any CLCondition, lastEvent: Event }
  public struct Events: AsyncSequence, Sendable {
    public typealias Element = Event
    fileprivate let monitor: CLMonitor
    public func makeAsyncIterator() -> Iterator { Iterator(monitor) }
    public struct Iterator: AsyncIteratorProtocol {
      private let source: Source<Event>
      private let monitor: CLMonitor
      fileprivate init(_ m: CLMonitor) {
        monitor = m
        let id = UUID()
        source = Source { c in
          Task { await m.listen(c, id) }
          return { Task { await m.leave(id) } }
        }
      }
      public mutating func next() async throws -> Event? { await source.next() }
    }
  }

  private let name: String
  private var records: [String: Record] = [:], order: [String] = []
  private var listeners: [UUID: AsyncStream<Event>.Continuation] = [:], left = Set<UUID>()
  /// Events that nobody has read yet: they wait for the first who listens.
  private var waiting: [Event] = []
  private struct Move: @unchecked Sendable { let place: CLLocation?, status: Status }
  private var here: Move?
  private let moves: AsyncStream<Move>.Continuation
  private let hold = Hold()
  public init(_ name: String) async {
    self.name = name
    let (all, c) = AsyncStream.makeStream(of: Move.self)
    moves = c
    hold.start(places: true, asks: true) { c.yield(Move(place: $0, status: $1)) }
    Task { [weak self] in for await m in all { await self?.moved(m) } }  // one after another, which tasks of their own would not be
  }
  deinit { hold.end(); moves.finish(); for c in listeners.values { c.finish() } }

  public var identifiers: [String] { order }
  /// Final: an app from Xcode calls it by itself, not through the class as it does `add`.
  public final nonisolated var events: Events { Events(monitor: self) }
  public func record(for identifier: String) -> Record? { records[identifier] }
  public func add(_ condition: any CLCondition, identifier: String) { add(condition, identifier: identifier, assuming: .unknown) }
  /// Documented: an app can have twenty.
  public func add(_ condition: any CLCondition, identifier: String, assuming state: Event.State) {
    let isFull = records.filter { $0.key != identifier && !$0.value.lastEvent.conditionLimitExceeded }.count >= 20, isCircle = condition is CircularGeographicCondition
    if records[identifier] == nil { order.append(identifier) }
    records[identifier] = Record(condition: condition, lastEvent: Event(identifier, state))
    if isFull || !isCircle { say(Event(identifier, .unmonitored, unsupported: !isCircle, limit: isFull)); return }
    if let h = here { look(identifier, h.place, h.status) }
  }
  public func remove(_ identifier: String) {
    if records.removeValue(forKey: identifier) == nil { return }
    order.removeAll { $0 == identifier }
    say(Event(identifier, .unmonitored))
  }

  /// A reader may have left before its listening began, as tasks have no order.
  private func listen(_ c: AsyncStream<Event>.Continuation, _ id: UUID) {
    if left.remove(id) != nil { return }
    listeners[id] = c
    for e in waiting { c.yield(e) }
    waiting = []
  }
  private func leave(_ id: UUID) { if listeners.removeValue(forKey: id) == nil { left.insert(id) } }
  private func say(_ e: Event) {
    if let r = records[e.identifier] { records[e.identifier] = Record(condition: r.condition, lastEvent: e) }
    if listeners.isEmpty { waiting.append(e) } else { for c in listeners.values { c.yield(e) } }
  }
  private func moved(_ m: Move) { here = m; for id in order { look(id, m.place, m.status) } }
  private func look(_ id: String, _ l: CLLocation?, _ s: Status) {
    guard let r = records[id], let c = r.condition as? CircularGeographicCondition, !r.lastEvent.conditionLimitExceeded else { return }
    let state: Event.State = l.map { c.has($0) ? .satisfied : .unsatisfied } ?? .unknown
    let was = r.lastEvent
    if state == was.state && s.isDenied == was.authorizationDenied && s.isMissing == was.serviceSessionRequired { return }
    say(Event(id, state, s))
  }
}

// MARK: Sessions

public final class CLServiceSession: @unchecked Sendable {
  public enum AuthorizationRequirement: Hashable, Sendable { case none, whenInUse, always }
  public struct Diagnostic: Sendable {
    public let authorizationDenied: Bool, authorizationDeniedGlobally: Bool, authorizationRestricted: Bool, authorizationRequestInProgress: Bool
    public let alwaysAuthorizationDenied: Bool, fullAccuracyDenied: Bool, insufficientlyInUse: Bool, serviceSessionRequired: Bool
    fileprivate init(_ s: Status, _ r: AuthorizationRequirement) {
      authorizationDenied = s.isDenied; authorizationRestricted = s.isRestricted; authorizationRequestInProgress = s.isAsked && r != .none
      alwaysAuthorizationDenied = r == .always && !s.isAsked && !s.isAlways
      authorizationDeniedGlobally = false; fullAccuracyDenied = false; insufficientlyInUse = false; serviceSessionRequired = false
    }
  }
  public final class Diagnostics: AsyncSequence, @unchecked Sendable {
    public typealias Element = Diagnostic
    fileprivate let requirement: AuthorizationRequirement
    fileprivate init(_ r: AuthorizationRequirement) { requirement = r }
    public func makeAsyncIterator() -> Iterator { Iterator(requirement) }
    public struct Iterator: AsyncIteratorProtocol {
      private let source: Source<Diagnostic>
      fileprivate init(_ r: AuthorizationRequirement) { source = Source(places: false, asks: false) { _, status, c in c.yield(Diagnostic(status, r)) } }
      public mutating func next() async throws -> Diagnostic? { await source.next() }
    }
  }
  public let diagnostics: Diagnostics
  private let token = Token(background: false)
  /// Asks at once, as the manager's requests do.
  public init(authorization: AuthorizationRequirement) {
    diagnostics = Diagnostics(authorization)
    ask(authorization)
  }
  /// The phone always gives the exact place, so nothing is asked for that. Not a `convenience` one: Xcode's apps call it with an object
  /// they allocated, which only a designated initializer can be.
  public init(authorization: AuthorizationRequirement, fullAccuracyPurposeKey: String) {
    diagnostics = Diagnostics(authorization)
    ask(authorization)
  }
  private func ask(_ authorization: AuthorizationRequirement) {
    if authorization == .none { return }
    onMain {
      let m = CLLocationManager()
      if authorization == .always { m.requestAlwaysAuthorization() } else { m.requestWhenInUseAuthorization() }
    }
  }
  public func invalidate() { token.end() }
}

/// Keeps the app "in use" in the background, for updates and events; it needs the background mode `location`. The bar that a phone shows
/// meanwhile is not here.
public final class CLBackgroundActivitySession: @unchecked Sendable {
  public struct Diagnostic: Sendable {
    public let authorizationDenied: Bool, authorizationDeniedGlobally: Bool, authorizationRestricted: Bool, authorizationRequestInProgress: Bool
    public let insufficientlyInUse: Bool, serviceSessionRequired: Bool
    fileprivate init(_ s: Status) {
      authorizationDenied = s.isDenied; authorizationRestricted = s.isRestricted; authorizationRequestInProgress = s.isAsked; serviceSessionRequired = s.isMissing
      authorizationDeniedGlobally = false; insufficientlyInUse = false
    }
  }
  public final class Diagnostics: AsyncSequence, @unchecked Sendable {
    public typealias Element = Diagnostic
    fileprivate init() {}
    public func makeAsyncIterator() -> Iterator { Iterator() }
    public struct Iterator: AsyncIteratorProtocol {
      private let source = Source<Diagnostic>(places: false, asks: false) { _, status, c in c.yield(Diagnostic(status)) }
      fileprivate init() {}
      public mutating func next() async throws -> Diagnostic? { await source.next() }
    }
  }
  public let diagnostics = Diagnostics()
  private let token = Token(background: true)
  /// Documented: asks for "when in use", as the updates do.
  public init() { onMain { if !Sessions.areExplicit { CLLocationManager().requestWhenInUseAuthorization() } } }
  public func invalidate() { token.end() }
}
