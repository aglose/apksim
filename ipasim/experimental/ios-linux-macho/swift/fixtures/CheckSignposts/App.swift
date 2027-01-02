import Foundation
import os

@main struct CheckSignposts {
    static func main() throws {
        let log = OSSignposter(subsystem: "example", category: "setup")
        precondition(!log.isEnabled && !OSSignposter.disabled.isEnabled)
        let first = log.makeSignpostID()
        precondition(first != log.makeSignpostID())
        let object = NSObject()
        precondition(log.makeSignpostID(from: object) == log.makeSignpostID(from: object))
        let interval = log.beginInterval("startup", id: first)
        let encoded = try JSONEncoder().encode(interval)
        let copy = try JSONDecoder().decode(OSSignpostIntervalState.self, from: encoded)
        log.emitEvent("ready", id: first)
        log.endInterval("startup", copy)
        var calls = 0
        let result = log.withIntervalSignpost("work") { calls += 1; return 42 }
        precondition(calls == 1 && result == 42)
        print("Signpost checks passed")
    }
}
