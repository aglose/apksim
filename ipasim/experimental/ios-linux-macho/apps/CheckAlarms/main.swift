// AlarmKit's values, and that there is no service behind them; the sound of an alert; a request for a review.
import ActivityKit
import AlarmKit
import Foundation
import StoreKit
import SwiftUI

struct Dose: AlarmMetadata { var name: String }

func expectNoAlarms(_ what: String, _ body: () throws -> Void) {
  do { try body(); fatalError("\(what) of an alarm that is not there") } catch {}
}

let stop = AlarmButton(text: "Done", textColor: .white, systemImageName: "checkmark")
let snooze = AlarmButton(text: "Later", textColor: Color(red: 1, green: 0.5, blue: 0), systemImageName: "zzz")
let alert = AlarmPresentation.Alert(title: "Drink", stopButton: stop, secondaryButton: snooze, secondaryButtonBehavior: .countdown)
let attributes = AlarmAttributes(presentation: AlarmPresentation(alert: alert, countdown: .init(title: "Soon", pauseButton: stop), paused: .init(title: "Paused", resumeButton: stop)),
                                 metadata: Dose(name: "water"), tintColor: .blue)
let back = try JSONDecoder().decode(AlarmAttributes<Dose>.self, from: JSONEncoder().encode(attributes))
precondition(back.metadata == Dose(name: "water"))
precondition(back.presentation.alert.secondaryButtonBehavior == .countdown && back.presentation.alert.secondaryButton?.systemImageName == "zzz")
precondition(String(localized: back.presentation.alert.title) == "Drink" && back.presentation.countdown?.pauseButton != nil)
let orange = back.presentation.alert.secondaryButton!.textColor.resolve(in: EnvironmentValues())
precondition(orange.red == 1 && abs(orange.green - 0.5) < 0.01 && orange.blue == 0)

let weekly = Alarm.Schedule.relative(.init(time: .init(hour: 7, minute: 30), repeats: .weekly([.monday, .friday])))
let weeklyAgain = try JSONDecoder().decode(Alarm.Schedule.self, from: JSONEncoder().encode(weekly))
precondition(weeklyAgain == weekly)

let manager = AlarmManager.shared
precondition(manager.authorizationState == .notDetermined)
let alarms = try manager.alarms
precondition(alarms.isEmpty)
let answer = try await manager.requestAuthorization()
precondition(answer == .denied && manager.authorizationState == .denied)
do {
  _ = try await manager.schedule(id: UUID(), configuration: .alarm(schedule: weekly, attributes: attributes, sound: .named("bell")))
  fatalError("an alarm was scheduled")
} catch {}
expectNoAlarms("cancelling") { try manager.cancel(id: UUID()) }
expectNoAlarms("stopping") { try manager.stop(id: UUID()) }
for await _ in manager.alarmUpdates { fatalError("an alarm changed") }
precondition(AlertConfiguration.AlertSound.default != .named("bell"))
precondition(AlertConfiguration(title: "a", body: "b", sound: .default) != AlertConfiguration(title: "a", body: "c", sound: .default))
_ = { (scene: UIWindowScene) in AppStore.requestReview(in: scene) }  // links; an app cannot see that it does nothing
print("alarms passed")
