@_exported import UIKit
import Foundation

/// What a view that shows a content or background configuration knows about itself.
@MainActor @preconcurrency public protocol UIConfigurationState {
  init(traitCollection: UITraitCollection)
  var traitCollection: UITraitCollection { get set }
  subscript(key: UIConfigurationStateCustomKey) -> AnyHashable? { get set }
}

public struct UIViewConfigurationState: UIConfigurationState, Hashable {
  var storage: SharedObject<__UIViewConfigurationState>

  public nonisolated init(traitCollection: UITraitCollection) {
    storage = SharedObject(__UIViewConfigurationState(traitCollection: traitCollection))
  }
  public nonisolated var traitCollection: UITraitCollection {
    get { storage.object.traitCollection }
    set { storage.own().traitCollection = newValue }
  }
  public nonisolated subscript(key: UIConfigurationStateCustomKey) -> AnyHashable? {
    get { storage.object.customState(forKey: key) as? AnyHashable }
    set { storage.own().setCustom(newValue, forKey: key) }
  }
  public nonisolated var isDisabled: Bool {
    get { storage.object.isDisabled }
    set { storage.own().isDisabled = newValue }
  }
  public nonisolated var isHighlighted: Bool {
    get { storage.object.isHighlighted }
    set { storage.own().isHighlighted = newValue }
  }
  public nonisolated var isSelected: Bool {
    get { storage.object.isSelected }
    set { storage.own().isSelected = newValue }
  }
  public nonisolated var isFocused: Bool {
    get { storage.object.isFocused }
    set { storage.own().isFocused = newValue }
  }
  public nonisolated var isPinned: Bool {
    get { storage.object.isPinned }
    set { storage.own().isPinned = newValue }
  }
}

extension UIViewConfigurationState: _ObjectiveCBridgeable {
  public func _bridgeToObjectiveC() -> __UIViewConfigurationState { storage.object.copy() as! __UIViewConfigurationState }
  public static func _forceBridgeFromObjectiveC(_ source: __UIViewConfigurationState, result: inout UIViewConfigurationState?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }
  public static func _conditionallyBridgeFromObjectiveC(
    _ source: __UIViewConfigurationState, result: inout UIViewConfigurationState?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }
  public static func _unconditionallyBridgeFromObjectiveC(_ source: __UIViewConfigurationState?) -> UIViewConfigurationState {
    var state = UIViewConfigurationState(traitCollection: .current)
    if let source { state.storage = SharedObject(copying: source) }
    return state
  }
}

public struct UICellConfigurationState: UIConfigurationState, Hashable {
  var storage: SharedObject<__UICellConfigurationState>

  public nonisolated init(traitCollection: UITraitCollection) {
    storage = SharedObject(__UICellConfigurationState(traitCollection: traitCollection))
  }
  public nonisolated var traitCollection: UITraitCollection {
    get { storage.object.traitCollection }
    set { storage.own().traitCollection = newValue }
  }
  public nonisolated subscript(key: UIConfigurationStateCustomKey) -> AnyHashable? {
    get { storage.object.customState(forKey: key) as? AnyHashable }
    set { storage.own().setCustom(newValue, forKey: key) }
  }
  public nonisolated var isDisabled: Bool {
    get { storage.object.isDisabled }
    set { storage.own().isDisabled = newValue }
  }
  public nonisolated var isHighlighted: Bool {
    get { storage.object.isHighlighted }
    set { storage.own().isHighlighted = newValue }
  }
  public nonisolated var isSelected: Bool {
    get { storage.object.isSelected }
    set { storage.own().isSelected = newValue }
  }
  public nonisolated var isFocused: Bool {
    get { storage.object.isFocused }
    set { storage.own().isFocused = newValue }
  }
  public nonisolated var isPinned: Bool {
    get { storage.object.isPinned }
    set { storage.own().isPinned = newValue }
  }
  public nonisolated var isEditing: Bool {
    get { storage.object.isEditing }
    set { storage.own().isEditing = newValue }
  }
  public nonisolated var isExpanded: Bool {
    get { storage.object.isExpanded }
    set { storage.own().isExpanded = newValue }
  }
  public nonisolated var isSwiped: Bool {
    get { storage.object.isSwiped }
    set { storage.own().isSwiped = newValue }
  }
  public nonisolated var isReordering: Bool {
    get { storage.object.isReordering }
    set { storage.own().isReordering = newValue }
  }
}

extension UICellConfigurationState: _ObjectiveCBridgeable {
  public func _bridgeToObjectiveC() -> __UICellConfigurationState { storage.object.copy() as! __UICellConfigurationState }
  public static func _forceBridgeFromObjectiveC(_ source: __UICellConfigurationState, result: inout UICellConfigurationState?) {
    result = _unconditionallyBridgeFromObjectiveC(source)
  }
  public static func _conditionallyBridgeFromObjectiveC(
    _ source: __UICellConfigurationState, result: inout UICellConfigurationState?
  ) -> Bool {
    result = _unconditionallyBridgeFromObjectiveC(source)
    return true
  }
  public static func _unconditionallyBridgeFromObjectiveC(_ source: __UICellConfigurationState?) -> UICellConfigurationState {
    var state = UICellConfigurationState(traitCollection: .current)
    if let source { state.storage = SharedObject(copying: source) }
    return state
  }
}

@MainActor func object(of state: UIConfigurationState) -> __UIViewConfigurationState {
  switch state {
  case let state as UICellConfigurationState: return state.storage.object
  case let state as UIViewConfigurationState: return state.storage.object
  default: return __UIViewConfigurationState(traitCollection: state.traitCollection)
  }
}
@MainActor func swiftValue(of state: __UIConfigurationState) -> UIConfigurationState {
  if let state = state as? __UICellConfigurationState { return UICellConfigurationState._unconditionallyBridgeFromObjectiveC(state) }
  if let state = state as? __UIViewConfigurationState { return UIViewConfigurationState._unconditionallyBridgeFromObjectiveC(state) }
  return UIViewConfigurationState(traitCollection: state.traitCollection)
}
