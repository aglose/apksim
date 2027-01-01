import ActivityKit
import AppIntents
import Foundation

@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)

/// There is nothing here that could ring. The person is taken to decline when an app asks, and no alarm is ever there.
/// UNDOCUMENTED: which errors Apple's throws, but for `maximumLimitReached`; ours are NSError with the domain "AlarmKit".
public class AlarmManager {
    public static let shared = AlarmManager()

    public enum AuthorizationState: Codable, Hashable, Sendable { case notDetermined, denied, authorized }
    public enum AlarmError: Error, Hashable, Sendable { case maximumLimitReached }

    private let lock = NSLock()
    private var asked = false
    private init() {}

    public var authorizationState: AuthorizationState { lock.withLock { asked ? .denied : .notDetermined } }
    public func requestAuthorization() async throws -> AuthorizationState {
        gap("AlarmKit: there is no alarm service, so the authorization is denied")
        lock.withLock { asked = true }
        return .denied
    }

    public var alarms: [Alarm] { get throws { [] } }

    private func none() -> NSError {
        gap("AlarmKit: there is no alarm service")
        return NSError(domain: "AlarmKit", code: 0, userInfo: [NSLocalizedDescriptionKey: "Alarms are not available."])
    }
    public func schedule<Metadata: AlarmMetadata>(id: Alarm.ID, configuration: AlarmConfiguration<Metadata>) async throws -> Alarm { throw none() }
    public func cancel(id: Alarm.ID) throws { throw none() }
    public func countdown(id: Alarm.ID) throws { throw none() }
    public func pause(id: Alarm.ID) throws { throw none() }
    public func resume(id: Alarm.ID) throws { throw none() }
    public func stop(id: Alarm.ID) throws { throw none() }

    // Both sequences are over at once: nothing will change.
    public struct AlarmUpdates: AsyncSequence {
        public typealias Element = [Alarm]
        public struct Iterator: AsyncIteratorProtocol {
            public mutating func next() async -> Element? { nil }
        }
        public func makeAsyncIterator() -> Iterator { Iterator() }
    }
    public struct AlarmAuthorizationStateUpdates: AsyncSequence {
        public typealias Element = AuthorizationState
        public struct Iterator: AsyncIteratorProtocol {
            public mutating func next() async -> AuthorizationState? { nil }
        }
        public func makeAsyncIterator() -> Iterator { Iterator() }
    }
    public var alarmUpdates: some AsyncSequence<[Alarm], Never> { AlarmUpdates() }
    public var authorizationUpdates: some AsyncSequence<AuthorizationState, Never> { AlarmAuthorizationStateUpdates() }

    public struct AlarmConfiguration<Metadata: AlarmMetadata> {
        let countdownDuration: Alarm.CountdownDuration?
        let schedule: Alarm.Schedule?
        let attributes: AlarmAttributes<Metadata>
        let stopIntent, secondaryIntent: (any LiveActivityIntent)?
        let sound: AlertConfiguration.AlertSound

        public init(countdownDuration: Alarm.CountdownDuration? = nil, schedule: Alarm.Schedule? = nil, attributes: AlarmAttributes<Metadata>,
                    stopIntent: (any LiveActivityIntent)? = nil, secondaryIntent: (any LiveActivityIntent)? = nil,
                    sound: AlertConfiguration.AlertSound = .default) {
            self.countdownDuration = countdownDuration
            self.schedule = schedule
            self.attributes = attributes
            self.stopIntent = stopIntent
            self.secondaryIntent = secondaryIntent
            self.sound = sound
        }
        public static func alarm(schedule: Alarm.Schedule? = nil, attributes: AlarmAttributes<Metadata>, stopIntent: (any LiveActivityIntent)? = nil,
                                 secondaryIntent: (any LiveActivityIntent)? = nil, sound: AlertConfiguration.AlertSound = .default) -> Self {
            Self(schedule: schedule, attributes: attributes, stopIntent: stopIntent, secondaryIntent: secondaryIntent, sound: sound)
        }
        public static func timer(duration: TimeInterval, attributes: AlarmAttributes<Metadata>, stopIntent: (any LiveActivityIntent)? = nil,
                                 secondaryIntent: (any LiveActivityIntent)? = nil, sound: AlertConfiguration.AlertSound = .default) -> Self {
            Self(countdownDuration: .init(preAlert: duration, postAlert: nil), attributes: attributes, stopIntent: stopIntent,
                 secondaryIntent: secondaryIntent, sound: sound)
        }
    }
}
