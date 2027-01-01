import Foundation

@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)

public protocol ActivityAttributes: Codable {
    associatedtype ContentState: Codable & Hashable
}

public struct ActivityContent<State: Codable & Hashable>: CustomStringConvertible {
    public let state: State
    public let staleDate: Date?
    public let relevanceScore: Double
    public init(state: State, staleDate: Date?, relevanceScore: Double = 0) {
        self.state = state
        self.staleDate = staleDate
        self.relevanceScore = relevanceScore
    }
    public var description: String { "ActivityContent(state: \(state), staleDate: \(staleDate.map { "\($0)" } ?? "nil"), relevanceScore: \(relevanceScore))" }
}
extension ActivityContent: Sendable where State: Sendable {}

public struct ActivityUIDismissalPolicy: Equatable, Sendable {
    private enum Policy: Equatable { case automatic, immediate, after(Date) }
    private let policy: Policy
    public static let `default` = Self(policy: .automatic)
    public static let immediate = Self(policy: .immediate)
    public static func after(_ date: Date) -> Self { Self(policy: .after(date)) }
}

public struct PushType: Equatable {
    private let channel: String?
    public static let token = Self(channel: nil)
    public static func channel(_ name: String) -> Self { Self(channel: name) }
}

public enum ActivityState: Hashable, Codable, Sendable { case active, dismissed, pending, stale, ended }
public enum ActivityAuthorizationError: Error {
    case attributesTooLarge, denied, globalMaximumExceeded, malformedActivityIdentifier, missingProcessIdentifier, persistenceFailure, reconnectNotPermitted
    case targetMaximumExceeded, unentitled, unsupported, unsupportedTarget, visibility
}
extension ActivityAuthorizationError: LocalizedError, CustomNSError {
    // UNDOCUMENTED: the texts, the domain and the numbers.
    private var said: (reason: String, recovery: String?) {
        switch self {
        case .attributesTooLarge: return ("The attributes of the Live Activity are larger than 4 KB.", "Provide smaller attributes.")
        case .denied: return ("Live Activities are turned off for this app.", "Turn on Live Activities in Settings.")
        case .globalMaximumExceeded: return ("The device has the maximum number of ongoing Live Activities.", "End other Live Activities first.")
        case .malformedActivityIdentifier: return ("The identifier of the activity is malformed.", nil)
        case .missingProcessIdentifier: return ("The process that starts the Live Activity has no identifier.", nil)
        case .persistenceFailure: return ("The system could not store the Live Activity.", nil)
        case .reconnectNotPermitted: return ("Another process created the Live Activity.", nil)
        case .targetMaximumExceeded: return ("The app has the maximum number of ongoing Live Activities.", "End another Live Activity of the app first.")
        case .unentitled: return ("The app does not have the entitlement to start a Live Activity.", nil)
        case .unsupported: return ("This device does not support Live Activities.", nil)
        case .unsupportedTarget: return ("This target cannot start a Live Activity.", nil)
        case .visibility: return ("The app was in the background.", "Start the Live Activity while the app is in the foreground.")
        }
    }
    public var errorDescription: String? { said.reason }
    public var failureReason: String? { said.reason }
    public var recoverySuggestion: String? { said.recovery }
    public static var errorDomain: String { "ActivityKit.ActivityAuthorizationError" }
    public var errorCode: Int {
        switch self {
        case .attributesTooLarge: return 0
        case .denied: return 1
        case .globalMaximumExceeded: return 2
        case .malformedActivityIdentifier: return 3
        case .missingProcessIdentifier: return 4
        case .persistenceFailure: return 5
        case .reconnectNotPermitted: return 6
        case .targetMaximumExceeded: return 7
        case .unentitled: return 8
        case .unsupported: return 9
        case .unsupportedTarget: return 10
        case .visibility: return 11
        }
    }
}

public final class ActivityAuthorizationInfo {
    public init() {}
    public var areActivitiesEnabled: Bool { false }
    public var frequentPushesEnabled: Bool { false }
}

// There is no Lock Screen, Dynamic Island or background activity service in this runner.
public class Activity<Attributes: ActivityAttributes>: Identifiable {
    public typealias ContentState = Attributes.ContentState
    public let id: String
    public let attributes: Attributes
    public private(set) var content: ActivityContent<ContentState>
    public private(set) var activityState: ActivityState
    private init(id: String, attributes: Attributes, content: ActivityContent<ContentState>, state: ActivityState) {
        self.id = id
        self.attributes = attributes
        self.content = content
        self.activityState = state
    }

    public static var activities: [Activity<Attributes>] { [] }
    public static func request(attributes: Attributes, content: ActivityContent<ContentState>,
                               pushType: PushType? = nil) throws -> Activity<Attributes> {
        gap("ActivityKit: Live Activities are not available")
        throw ActivityAuthorizationError.unsupported
    }
    public func update(_ content: ActivityContent<ContentState>) async {
        gap("ActivityKit: Live Activities are not available")
    }
    public func end(_ content: ActivityContent<ContentState>? = nil,
                    dismissalPolicy: ActivityUIDismissalPolicy = .default) async {
        gap("ActivityKit: Live Activities are not available")
    }
}
