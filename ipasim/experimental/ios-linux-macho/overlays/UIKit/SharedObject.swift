import Foundation

/// An Objective-C object as the storage of a structure: it is copied before a change when another value has it too.
struct SharedObject<Object: NSObject> {
  private final class Box {
    let object: Object
    init(_ object: Object) { self.object = object }
  }
  private var box: Box

  init(_ object: Object) { box = Box(object) }
  init(copying object: Object) { self.init(object.copy() as! Object) }

  var object: Object { box.object }
  mutating func own() -> Object {
    if !isKnownUniquelyReferenced(&box) { box = Box(box.object.copy() as! Object) }
    return box.object
  }
}

extension SharedObject: Hashable {
  static func == (a: SharedObject, b: SharedObject) -> Bool { a.object.isEqual(b.object) }
  func hash(into hasher: inout Hasher) { hasher.combine(object) }
}
