@_exported import Dispatch

extension DispatchWallTime {
  public func distance(to other: DispatchWallTime) -> DispatchTimeInterval {
    // Both count nanoseconds since 1970, below zero in the C library.
    if rawValue == .max || other.rawValue == .max { return rawValue == other.rawValue ? .nanoseconds(0) : .never }
    return .nanoseconds(Int(Int64(bitPattern: rawValue) &- Int64(bitPattern: other.rawValue)))
  }
}
