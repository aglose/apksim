// What a drag and a drop may do, and what an app is told while one goes on. Values only: Motion/DragCourse.swift makes them.
import Foundation

public enum DropOperation: Hashable, Sendable {                                   // LAYOUT: apps ask the library for it
  case cancel, forbidden, copy, move
  /// UNDOCUMENTED: which bit is whose.
  public struct Set: OptionSet, Hashable, CustomStringConvertible {               // LAYOUT: apps ask the library for it
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let copy = DropOperation.Set(rawValue: 1)
    public static let move = DropOperation.Set(rawValue: 2)
    public static let forbidden = DropOperation.Set(rawValue: 4)
    public static let cancel = DropOperation.Set(rawValue: 8)
    public var description: String {
      let names: [(DropOperation.Set, String)] = [(.copy, "copy"), (.move, "move"), (.forbidden, "forbidden"), (.cancel, "cancel")]
      return "[" + names.filter { contains($0.0) }.map { $0.1 }.joined(separator: ", ") + "]"
    }
  }
  /// Whether something is dropped with it.
  var isDrop: Bool { self == .copy || self == .move }
}

/// What a destination does with what is over it.
public struct DropConfiguration {                                                 // LAYOUT: apps ask the library for it
  public let operation: DropOperation
  public init(operation: DropOperation) { self.operation = operation }
}

/// What a source lets a destination do. `alias` and `delete` are a Mac's.
public struct DragConfiguration: CustomDebugStringConvertible {                   // LAYOUT: apps ask the library for it
  public struct OperationsWithinApp: Sendable {                                   // LAYOUT: apps ask the library for it
    let allowsMove: Bool
    public init(allowMove: Bool = false) { allowsMove = allowMove }
  }
  /// Kept, and never asked: a drag does not leave the app here.
  public struct OperationsOutsideApp: Sendable {                                  // LAYOUT: apps ask the library for it
    let allowsCopy: Bool
    public init(allowCopy: Bool = true) { allowsCopy = allowCopy }
  }
  public var operationsWithinApp: OperationsWithinApp
  public var operationsOutsideApp: OperationsOutsideApp
  public init(allowMove: Bool) { self.init(operationsWithinApp: OperationsWithinApp(allowMove: allowMove)) }
  public init(operationsWithinApp: OperationsWithinApp = OperationsWithinApp(), operationsOutsideApp: OperationsOutsideApp = OperationsOutsideApp()) {
    self.operationsWithinApp = operationsWithinApp
    self.operationsOutsideApp = operationsOutsideApp
  }
  public var debugDescription: String { "DragConfiguration(within the app: \(suggested), outside: \(operationsOutsideApp.allowsCopy ? "[copy]" : "[]"))" }
  /// To a destination in the app. A copy is always possible.
  var suggested: DropOperation.Set { operationsWithinApp.allowsMove ? [.copy, .move] : [.copy] }
}

private func _apxIDs<ItemID: Hashable>(_ ids: [AnyHashable], _ type: ItemID.Type) -> [ItemID] { ids.compactMap { $0.base as? ItemID } }

/// Of a drag that began in the app.
public struct DragSession: Identifiable {                                         // LAYOUT: apps ask the library for it
  public struct ID: Hashable, Sendable, CustomDebugStringConvertible {            // LAYOUT: apps ask the library for it
    let number: Int
    public var debugDescription: String { "DragSession.ID(\(number))" }
  }
  public enum Phase: Hashable, Sendable, CustomStringConvertible {                // LAYOUT: apps ask the library for it
    case initial, active
    case ending(DropOperation)
    case ended(DropOperation)
    case dataTransferCompleted
    public var description: String {
      switch self {
      case .initial: return "initial"
      case .active: return "active"
      case .ending(let o): return "ending(\(o))"
      case .ended(let o): return "ended(\(o))"
      case .dataTransferCompleted: return "dataTransferCompleted"
      }
    }
  }
  public let id: DragSession.ID
  /// In the view that listens.
  public var location: CGPoint
  public let phase: DragSession.Phase
  /// Which of the items the finger took.
  public let draggedItemIndex: Int
  let ids: [AnyHashable]
  /// The ids of that type; none for items that have no id, or one of another type.
  public func draggedItemIDs<ItemID: Hashable>(for type: ItemID.Type) -> [ItemID] { _apxIDs(ids, type) }
}

/// Of a drag that is over a destination, or was dropped on it.
public struct DropSession: Identifiable, CustomDebugStringConvertible {           // LAYOUT: apps ask the library for it
  public struct ID: Hashable, Sendable, CustomStringConvertible {                 // LAYOUT: apps ask the library for it
    let number: Int
    public var description: String { "DropSession.ID(\(number))" }
  }
  public enum Phase: Hashable, Sendable, CustomStringConvertible {                // LAYOUT: apps ask the library for it
    case entering, active, exiting
    case ended(DropOperation)
    case dataTransferCompleted
    public var description: String {
      switch self {
      case .entering: return "entering"
      case .active: return "active"
      case .exiting: return "exiting"
      case .ended(let o): return "ended(\(o))"
      case .dataTransferCompleted: return "dataTransferCompleted"
      }
    }
  }
  /// The drag, where it began in this app: here every one did.
  public struct LocalSession {                                                    // LAYOUT: apps ask the library for it
    let ids: [AnyHashable]
    public func draggedItemIDs<ItemID: Hashable>(for type: ItemID.Type) -> [ItemID] { _apxIDs(ids, type) }
  }
  public let id: DropSession.ID
  public let phase: DropSession.Phase
  public var itemsCount: Int
  public var localSession: DropSession.LocalSession?
  /// In the destination, which is that large.
  public var location: CGPoint
  public var size: CGSize
  /// What the source lets a destination do.
  public var suggestedOperations: DropOperation.Set
  public var debugDescription: String { "DropSession(id: \(id), phase: \(phase), items: \(itemsCount), location: \(location), size: \(size), suggested: \(suggestedOperations))" }
}
