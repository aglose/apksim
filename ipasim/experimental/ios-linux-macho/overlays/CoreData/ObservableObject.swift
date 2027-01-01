// A managed object tells SwiftUI and others that it is about to change, as documented.
import Combine
import CoreData
import ObjectiveC

private var publisherKey: UInt8 = 0

extension NSManagedObject: ObservableObject {
  // Xcode calls this concrete getter as well as the ObservableObject witness.
  @nonobjc public var objectWillChange: ObservableObjectPublisher {
    objc_sync_enter(self)
    defer { objc_sync_exit(self) }
    if let publisher = objc_getAssociatedObject(self, &publisherKey) as? ObservableObjectPublisher { return publisher }
    let publisher = ObservableObjectPublisher()
    objc_setAssociatedObject(self, &publisherKey, publisher, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    return publisher
  }

  // Called by CoreData.m before a managed value changes. Objective-C apps need neither Swift nor Combine.
  @objc(_apxManagedObjectWillChange) func _apxManagedObjectWillChange() {
    objectWillChange.send()
  }
}
