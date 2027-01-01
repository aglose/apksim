// No Instruments session runs in the lab. Keep IDs and interval lifetimes
// usable even for clients that call these methods without checking isEnabled.
// https://developer.apple.com/documentation/os/ossignposter
import os.log
import os.signpost
import ObjectiveC

@_silgen_name("apx_gap") private func signpostGap(_ message: UnsafePointer<CChar>)
private let unavailable: Void = signpostGap("OSLog: signpost recording unavailable")

public struct OSSignposter: @unchecked Sendable {
  // Xcode inlines ID creation and emission using this getter.
  @usableFromInline let logHandle: OSLog
  public init() { self.init(logHandle: .default) }
  public init(logger: Logger) { self.init(logHandle: logger.logObject) }
  public init(subsystem: String, category: String) { self.init(logHandle: OSLog(subsystem: subsystem, category: category)) }
  public init(logHandle: OSLog) {
    self.logHandle = logHandle
    _ = unavailable
  }
  public static let disabled = OSSignposter(logHandle: .disabled)
  public var isEnabled: Bool { logHandle.signpostsEnabled }
  public func makeSignpostID() -> OSSignpostID { OSSignpostID(log: logHandle) }
  public func makeSignpostID(from object: AnyObject) -> OSSignpostID { OSSignpostID(log: logHandle, object: object) }

  public func beginInterval(_ name: StaticString, id: OSSignpostID = .exclusive) -> OSSignpostIntervalState {
    .beginState(id: id)
  }
  public func endInterval(_ name: StaticString, _ state: OSSignpostIntervalState) {
    if case .doubleEnd = checkForErrorAndConsumeState(state: state) {
      signpostGap("OSLog: interval already ended")
    }
  }
  public func emitEvent(_ name: StaticString, id: OSSignpostID = .exclusive) { _ = unavailable }
  public func withIntervalSignpost<T>(_ name: StaticString, id: OSSignpostID = .exclusive, around body: () throws -> T) rethrows -> T {
    let state = beginInterval(name, id: id)
    defer { endInterval(name, state) }
    return try body()
  }
}

public final class OSSignpostIntervalState: Codable, @unchecked Sendable {
  @usableFromInline let signpostID: OSSignpostID
  private var isOpen: Bool
  @usableFromInline init(id: OSSignpostID, isOpen: Bool) {
    signpostID = id
    self.isOpen = isOpen
  }
  public static func beginState(id: OSSignpostID) -> OSSignpostIntervalState {
    OSSignpostIntervalState(id: id, isOpen: true)
  }
  fileprivate func open(consume: Bool) -> Bool {
    objc_sync_enter(self)
    defer { objc_sync_exit(self) }
    let result = isOpen
    if consume { isOpen = false }
    return result
  }
  // The archive is local to the runner.
  public func encode(to encoder: Encoder) throws {
    var values = encoder.unkeyedContainer()
    try values.encode(signpostID.rawValue)
    try values.encode(open(consume: false))
  }
  public init(from decoder: Decoder) throws {
    var values = try decoder.unkeyedContainer()
    signpostID = OSSignpostID(try values.decode(UInt64.self))
    isOpen = try values.decode(Bool.self)
  }
}

// Calls from Xcode's inlined endInterval consume the state here.
@usableFromInline enum OSSignpostError { case none, doubleEnd }
@usableFromInline func checkForErrorAndConsumeState(state: OSSignpostIntervalState) -> OSSignpostError {
  state.open(consume: true) ? .none : .doubleEnd
}

/// The overlay that has it is older than Sendable; it is a number.
extension OSSignpostID: @unchecked Sendable {}
