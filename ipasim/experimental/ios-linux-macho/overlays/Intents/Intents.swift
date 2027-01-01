@_exported import Intents
import Foundation

@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)

public enum INShortcut: ReferenceConvertible {
    public typealias ReferenceType = INShortcutReference
    case intent(INIntent)
    case userActivity(NSUserActivity)
    public init?(intent: INIntent) { self = .intent(intent) }
    public init(userActivity: NSUserActivity) { self = .userActivity(userActivity) }
    public var intent: INIntent? {
        if case .intent(let value) = self { return value }
        return nil
    }
    public var userActivity: NSUserActivity? {
        if case .userActivity(let value) = self { return value }
        return nil
    }
    public func _bridgeToObjectiveC() -> INShortcutReference {
        switch self {
        case .intent(let value): return INShortcutReference(intent: value)!
        case .userActivity(let value): return INShortcutReference(userActivity: value)
        }
    }
    public static func _forceBridgeFromObjectiveC(_ source: INShortcutReference, result: inout INShortcut?) { result = _unconditionallyBridgeFromObjectiveC(source) }
    public static func _conditionallyBridgeFromObjectiveC(_ source: INShortcutReference, result: inout INShortcut?) -> Bool {
        result = _unconditionallyBridgeFromObjectiveC(source)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: INShortcutReference?) -> Self {
        guard let source else { fatalError("nil shortcut") }
        if let intent = source.intent { return .intent(intent) }
        return .userActivity(source.userActivity!)
    }
    public var description: String {
        switch self {
        case .intent(let value): return "INShortcut(intent: \(value))"
        case .userActivity(let value): return "INShortcut(userActivity: \(value.activityType))"
        }
    }
    public var debugDescription: String { description }
}

public enum INMediaDestination: ReferenceConvertible {
    public typealias ReferenceType = INMediaDestinationReference
    case library
    case playlist(String)
    public var playlistName: String? {
        if case .playlist(let name) = self { return name }
        return nil
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: INMediaDestinationReference?) -> Self {
        guard let source else { fatalError("nil media destination") }
        if let playlist = source.playlistName { return .playlist(playlist) }
        return .library
    }
    public static func _forceBridgeFromObjectiveC(_ source: INMediaDestinationReference, result: inout INMediaDestination?) { result = _unconditionallyBridgeFromObjectiveC(source) }
    public static func _conditionallyBridgeFromObjectiveC(_ source: INMediaDestinationReference, result: inout INMediaDestination?) -> Bool {
        result = _unconditionallyBridgeFromObjectiveC(source)
        return true
    }
    public func _bridgeToObjectiveC() -> INMediaDestinationReference {
        switch self {
        case .library: return .library()
        case .playlist(let name): return .playlist(name)
        }
    }
    public var description: String { playlistName.map { "playlist \($0)" } ?? "library" }
    public var debugDescription: String { description }
}

public protocol _INIntentSetImageKeyPath: INIntent {}
extension INIntent: _INIntentSetImageKeyPath {}
extension _INIntentSetImageKeyPath {
    public func setImage<Value>(_ image: INImage?, forParameterNamed path: KeyPath<Self, Value>) {
        guard let key = path._kvcKeyPathString else {
            gap("Intents: parameter key path without an Objective-C name")
            return
        }
        setImage(image, forParameterNamed: key)
    }
}

extension INPlayMediaIntent {
    public var playShuffled: Bool? { __playShuffled?.boolValue }
    public var playbackSpeed: Double? { __playbackSpeed?.doubleValue }
}
extension INMediaUserContext {
    public var numberOfLibraryItems: Int? {
        get { __numberOfLibraryItems?.intValue }
        set { __numberOfLibraryItems = newValue.map { NSNumber(value: $0) } }
    }
}
extension NSString {
    public static func deferredLocalizedIntentsString(with format: String, _ arguments: CVarArg...) -> NSString {
        // There is no Siri process to localize the value later.
        gap("Intents: deferred localization uses the app language immediately")
        return String(format: NSLocalizedString(format, comment: ""), arguments: arguments) as NSString
    }
}
