@_exported import CoreData
import Foundation

extension NSManagedObjectContext {
  @nonobjc public static var didChangeObjectsNotification: Notification.Name { .NSManagedObjectContextObjectsDidChange }
  @nonobjc public static var willSaveObjectsNotification: Notification.Name { .NSManagedObjectContextWillSave }
  @nonobjc public static var didSaveObjectsNotification: Notification.Name { .NSManagedObjectContextDidSave }

  /// Whether work that the context's queue could do at once waits for its turn.
  public enum ScheduledTaskType { case immediate, enqueued }

  @nonobjc public func perform<T>(schedule: ScheduledTaskType = .immediate, _ block: @escaping () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<T, Error>) in
      self.perform { done.resume(with: Result(catching: block)) }
    }
  }
}

extension NSPersistentContainer {
  @nonobjc public func performBackgroundTask<T>(_ block: @escaping (NSManagedObjectContext) throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<T, Error>) in
      self.performBackgroundTask { context in done.resume(with: Result { try block(context) }) }
    }
  }
}
