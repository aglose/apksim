// AlarmKit, from Apple's documentation (https://developer.apple.com/documentation/alarmkit). The values are here; the service that rings,
// counts down and shows them on the Lock Screen is not, so there are no alarms and scheduling one throws.
import ActivityKit
import AppIntents
import Foundation
import SwiftUI

public struct Alarm: Identifiable, Codable, Sendable {
    public struct CountdownDuration: Codable, Equatable, Sendable {
        public var preAlert: TimeInterval?
        public var postAlert: TimeInterval?
        public init(preAlert: TimeInterval?, postAlert: TimeInterval?) {
            self.preAlert = preAlert
            self.postAlert = postAlert
        }
    }

    public enum Schedule: Codable, Hashable, Sendable {
        case fixed(Date)
        case relative(Relative)

        public struct Relative: Codable, Hashable, Sendable {
            public struct Time: Codable, Hashable, Sendable {
                public var hour: Int
                public var minute: Int
                public init(hour: Int, minute: Int) {
                    self.hour = hour
                    self.minute = minute
                }
            }
            public enum Recurrence: Codable, Hashable, Sendable {
                case never
                case weekly([Locale.Weekday])
            }
            public var time: Time
            public var repeats: Recurrence
            public init(time: Time, repeats: Recurrence = .never) {
                self.time = time
                self.repeats = repeats
            }
        }
    }

    public enum State: Codable, Hashable, Sendable { case scheduled, countdown, paused, alerting }

    public var id: UUID
    public var schedule: Schedule?
    public var countdownDuration: CountdownDuration?
    public var state: State
}

public protocol AlarmMetadata: Decodable, Encodable, Hashable, Sendable {}

/// A color as it is outside of any view, since a `Color` cannot be encoded. UNDOCUMENTED: how Apple's encodes one.
private struct CodedColor: Codable {
    let red, green, blue, opacity: Float
    init(_ color: Color) {
        let c = color.resolve(in: EnvironmentValues())
        (red, green, blue, opacity) = (c.red, c.green, c.blue, c.opacity)
    }
    var color: Color { Color(.sRGB, red: Double(red), green: Double(green), blue: Double(blue), opacity: Double(opacity)) }
}

public struct AlarmButton: Codable, Sendable {
    public var text: LocalizedStringResource
    public var textColor: Color
    public var systemImageName: String
    public init(text: LocalizedStringResource, textColor: Color, systemImageName: String) {
        self.text = text
        self.textColor = textColor
        self.systemImageName = systemImageName
    }

    private enum Key: CodingKey { case text, textColor, systemImageName }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        text = try c.decode(LocalizedStringResource.self, forKey: .text)
        textColor = try c.decode(CodedColor.self, forKey: .textColor).color
        systemImageName = try c.decode(String.self, forKey: .systemImageName)
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(text, forKey: .text)
        try c.encode(CodedColor(textColor), forKey: .textColor)
        try c.encode(systemImageName, forKey: .systemImageName)
    }
}

public struct AlarmPresentation: Codable, Sendable {
    public struct Alert: Codable, Sendable {
        public enum SecondaryButtonBehavior: Codable, Hashable, Sendable { case countdown, custom }
        public var title: LocalizedStringResource
        private var stop: AlarmButton
        public var stopButton: AlarmButton { get { stop } set { stop = newValue } }
        public var secondaryButton: AlarmButton?
        public var secondaryButtonBehavior: SecondaryButtonBehavior?
        public init(title: LocalizedStringResource, stopButton: AlarmButton, secondaryButton: AlarmButton? = nil,
                    secondaryButtonBehavior: SecondaryButtonBehavior? = nil) {
            self.title = title
            stop = stopButton
            self.secondaryButton = secondaryButton
            self.secondaryButtonBehavior = secondaryButtonBehavior
        }
        /// With the system's own control for stopping. UNDOCUMENTED: what `stopButton` says then.
        public init(title: LocalizedStringResource, secondaryButton: AlarmButton? = nil, secondaryButtonBehavior: SecondaryButtonBehavior? = nil) {
            self.init(title: title, stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"),
                      secondaryButton: secondaryButton, secondaryButtonBehavior: secondaryButtonBehavior)
        }
    }

    public struct Countdown: Codable, Sendable {
        public var title: LocalizedStringResource
        public var pauseButton: AlarmButton?
        public init(title: LocalizedStringResource, pauseButton: AlarmButton? = nil) {
            self.title = title
            self.pauseButton = pauseButton
        }
    }

    public struct Paused: Codable, Sendable {
        public var title: LocalizedStringResource
        public var resumeButton: AlarmButton
        public init(title: LocalizedStringResource, resumeButton: AlarmButton) {
            self.title = title
            self.resumeButton = resumeButton
        }
    }

    public var alert: Alert
    public var countdown: Countdown?
    public var paused: Paused?
    public init(alert: Alert, countdown: Countdown? = nil, paused: Paused? = nil) {
        self.alert = alert
        self.countdown = countdown
        self.paused = paused
    }
}

public struct AlarmPresentationState: Codable, Hashable, Sendable {
    public enum Mode: Codable, Hashable, Sendable {
        public struct Alert: Codable, Hashable, Sendable {
            public var time: Alarm.Schedule.Relative.Time
            public init(time: Alarm.Schedule.Relative.Time) { self.time = time }
        }
        public struct Countdown: Codable, Hashable, Sendable {
            public var totalCountdownDuration: TimeInterval
            public var previouslyElapsedDuration: TimeInterval
            public var startDate: Date
            public var fireDate: Date
            public init(totalCountdownDuration: TimeInterval, previouslyElapsedDuration: TimeInterval, startDate: Date, fireDate: Date) {
                self.totalCountdownDuration = totalCountdownDuration
                self.previouslyElapsedDuration = previouslyElapsedDuration
                self.startDate = startDate
                self.fireDate = fireDate
            }
        }
        public struct Paused: Codable, Hashable, Sendable {
            public var totalCountdownDuration: TimeInterval
            public var previouslyElapsedDuration: TimeInterval
            public init(totalCountdownDuration: TimeInterval, previouslyElapsedDuration: TimeInterval) {
                self.totalCountdownDuration = totalCountdownDuration
                self.previouslyElapsedDuration = previouslyElapsedDuration
            }
        }
        case alert(Alert)
        case countdown(Countdown)
        case paused(Paused)
    }
    public var alarmID: Alarm.ID
    public var mode: Mode
    public init(alarmID: Alarm.ID, mode: Mode) {
        self.alarmID = alarmID
        self.mode = mode
    }
}

public struct AlarmAttributes<Metadata: AlarmMetadata>: ActivityAttributes, Sendable {
    public typealias ContentState = AlarmPresentationState
    public var presentation: AlarmPresentation
    public var metadata: Metadata?
    public var tintColor: Color
    public init(presentation: AlarmPresentation, metadata: Metadata? = nil, tintColor: Color) {
        self.presentation = presentation
        self.metadata = metadata
        self.tintColor = tintColor
    }

    private enum Key: CodingKey { case presentation, metadata, tintColor }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        presentation = try c.decode(AlarmPresentation.self, forKey: .presentation)
        metadata = try c.decodeIfPresent(Metadata.self, forKey: .metadata)
        tintColor = try c.decode(CodedColor.self, forKey: .tintColor).color
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(presentation, forKey: .presentation)
        try c.encodeIfPresent(metadata, forKey: .metadata)
        try c.encode(CodedColor(tintColor), forKey: .tintColor)
    }
}
