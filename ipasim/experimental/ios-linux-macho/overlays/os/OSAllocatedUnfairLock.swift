@_exported import os
import os.lock

/// An os_unfair_lock on the heap with the state that it guards.
@frozen public struct OSAllocatedUnfairLock<State>: @unchecked Sendable {
  @usableFromInline final class Buffer: ManagedBuffer<State, os_unfair_lock> {
    deinit { _ = withUnsafeMutablePointerToElements { $0.deinitialize(count: 1) } }
  }
  @usableFromInline let buffer: ManagedBuffer<State, os_unfair_lock>

  public init(uncheckedState initialState: State) {
    buffer = Buffer.create(minimumCapacity: 1) { buffer in
      buffer.withUnsafeMutablePointerToElements { $0.initialize(to: os_unfair_lock()) }
      return initialState
    }
  }
  public init(initialState: State) where State: Sendable { self.init(uncheckedState: initialState) }

  public func withLockUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R {
    try buffer.withUnsafeMutablePointers { state, lock in
      os_unfair_lock_lock(lock)
      defer { os_unfair_lock_unlock(lock) }
      return try body(&state.pointee)
    }
  }
  public func withLock<R: Sendable>(_ body: @Sendable (inout State) throws -> R) rethrows -> R { try withLockUnchecked(body) }
  public func withLockIfAvailableUnchecked<R>(_ body: (inout State) throws -> R) rethrows -> R? {
    try buffer.withUnsafeMutablePointers { state, lock in
      guard os_unfair_lock_trylock(lock) else { return nil }
      defer { os_unfair_lock_unlock(lock) }
      return try body(&state.pointee)
    }
  }
  public func withLockIfAvailable<R: Sendable>(_ body: @Sendable (inout State) throws -> R) rethrows -> R? {
    try withLockIfAvailableUnchecked(body)
  }

  public enum Ownership: Hashable, Sendable { case owner, notOwner }
  public func precondition(_ condition: Ownership) {
    buffer.withUnsafeMutablePointerToElements { lock in
      switch condition {
      case .owner: os_unfair_lock_assert_owner(lock)
      case .notOwner: os_unfair_lock_assert_not_owner(lock)
      }
    }
  }
}

extension OSAllocatedUnfairLock where State == Void {
  public init() { self.init(uncheckedState: ()) }
  public func lock() { buffer.withUnsafeMutablePointerToElements { os_unfair_lock_lock($0) } }
  public func unlock() { buffer.withUnsafeMutablePointerToElements { os_unfair_lock_unlock($0) } }
  public func lockIfAvailable() -> Bool { buffer.withUnsafeMutablePointerToElements { os_unfair_lock_trylock($0) } }
  public func withLockUnchecked<R>(_ body: () throws -> R) rethrows -> R { try withLockUnchecked { _ in try body() } }
  public func withLock<R: Sendable>(_ body: @Sendable () throws -> R) rethrows -> R { try withLockUnchecked { _ in try body() } }
}
