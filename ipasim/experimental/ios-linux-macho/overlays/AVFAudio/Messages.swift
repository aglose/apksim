// Audio-session transitions originate in the Objective-C implementation.
// The notification names are private to the runner, shared with AVAudio.m.
@_exported import AVFAudio
import Foundation

@available(iOS 27, *)
extension AVAudioSession {
    public struct DidBecomeActiveMessage: NotificationCenter.MainActorMessage {
        public typealias Subject = AVAudioSession
        public static let name = Notification.Name("apksim.AVAudioSession.active")
        public static func makeMessage(_ note: Notification) -> Self? {
            guard note.name == name, note.object is AVAudioSession else { return nil }
            return Self()
        }
    }

    // No other app or audio device can interrupt a session in this process.
    public enum DeactivationResult: Sendable {
        case appDeactivated
    }

    public struct DidBecomeInactiveMessage: NotificationCenter.MainActorMessage {
        public typealias Subject = AVAudioSession
        public static let name = Notification.Name("apksim.AVAudioSession.inactive")
        public let deactivationResult: DeactivationResult
        public static func makeMessage(_ note: Notification) -> Self? {
            guard note.name == name, note.object is AVAudioSession else { return nil }
            return Self(deactivationResult: .appDeactivated)
        }
    }
}
