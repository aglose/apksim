import Foundation

@available(iOS 16.2, *)
public struct AlertConfiguration: Equatable, Sendable {
    public struct AlertSound: Equatable, Sendable {
        private let name: String?
        public static var `default`: AlertSound { Self(name: nil) }
        public static func named(_ name: String) -> AlertSound { Self(name: name) }
    }
    public var title: LocalizedStringResource
    public var body: LocalizedStringResource
    public var sound: AlertSound
    public init(title: LocalizedStringResource, body: LocalizedStringResource, sound: AlertSound) {
        self.title = title
        self.body = body
        self.sound = sound
    }
}
