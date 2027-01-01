import Foundation
import AVFAudio

let session = AVAudioSession.sharedInstance()
let center = NotificationCenter.default
var transitions: [Bool] = []
let activated = center.addObserver(of: session, for: AVAudioSession.DidBecomeActiveMessage.self) { _ in
    precondition(Thread.isMainThread)
    transitions.append(true)
}
let deactivated = center.addObserver(of: session, for: AVAudioSession.DidBecomeInactiveMessage.self) { message in
    precondition(Thread.isMainThread)
    guard case .appDeactivated = message.deactivationResult else { fatalError("unexpected interruption") }
    transitions.append(false)
}
try session.setActive(false)
try session.setActive(true)
try session.setActive(true)
try session.setActive(false, options: [])
let deadline = Date(timeIntervalSinceNow: 3)
while transitions.count < 2 && deadline.timeIntervalSinceNow > 0 {
    _ = RunLoop.main.run(mode: .default, before: deadline)
}
precondition(transitions == [true, false])
center.removeObserver(activated)
center.removeObserver(deactivated)
print("session messages passed")
