// Stepper: a label, and UIKit's stepper at the far end.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct Stepper<Label: View>: View {
  let label: Label, up: (() -> Void)?, down: (() -> Void)?, editing: (Bool) -> Void
  var said: String? = nil  // the value, for who does not see it
  nonisolated public init(@ViewBuilder label: () -> Label, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
    self.label = label(); up = onIncrement; down = onDecrement; editing = onEditingChanged
  }
  @_disfavoredOverload nonisolated public init<V: Strideable>(value: Binding<V>, step: V.Stride = 1, @ViewBuilder label: () -> Label, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
    self.init(label: label, onIncrement: { value.wrappedValue = value.wrappedValue.advanced(by: step) }, onDecrement: { value.wrappedValue = value.wrappedValue.advanced(by: -step) }, onEditingChanged: onEditingChanged)
    said = "\(value.wrappedValue)"
  }
  @_disfavoredOverload nonisolated public init<V: Strideable>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Label, onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
    let v = value.wrappedValue
    self.init(label: label, onIncrement: v < bounds.upperBound ? { value.wrappedValue = min(bounds.upperBound, value.wrappedValue.advanced(by: step)) } : nil,
              onDecrement: v > bounds.lowerBound ? { value.wrappedValue = max(bounds.lowerBound, value.wrappedValue.advanced(by: -step)) } : nil, onEditingChanged: onEditingChanged)
    said = "\(v)"
  }
  // The order of the arguments that apps built with newer SDKs name.
  nonisolated public init<V: Strideable>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Label) {
    self.init(value: value, in: bounds, step: step, label: label, onEditingChanged: onEditingChanged)
  }
  nonisolated public init<V: Strideable>(value: Binding<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Label) {
    self.init(value: value, step: step, label: label, onEditingChanged: onEditingChanged)
  }
  public var body: some View { HStack(spacing: 8) { label; Spacer(minLength: 0); _ApxStepperView(up: up, down: down, editing: editing, said: said) } }
}
extension Stepper where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?, onEditingChanged: @escaping (Bool) -> Void = { _ in }) { self.init(label: { Text(titleKey) }, onIncrement: onIncrement, onDecrement: onDecrement, onEditingChanged: onEditingChanged) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, onIncrement: (() -> Void)?, onDecrement: (() -> Void)?, onEditingChanged: @escaping (Bool) -> Void = { _ in }) { self.init(label: { Text(title) }, onIncrement: onIncrement, onDecrement: onDecrement, onEditingChanged: onEditingChanged) }
  nonisolated public init<V: Strideable>(_ titleKey: LocalizedStringKey, value: Binding<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) { self.init(value: value, step: step, label: { Text(titleKey) }, onEditingChanged: onEditingChanged) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, V: Strideable>(_ title: S, value: Binding<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) { self.init(value: value, step: step, label: { Text(title) }, onEditingChanged: onEditingChanged) }
  nonisolated public init<V: Strideable>(_ titleKey: LocalizedStringKey, value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) { self.init(value: value, in: bounds, step: step, label: { Text(titleKey) }, onEditingChanged: onEditingChanged) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, V: Strideable>(_ title: S, value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) { self.init(value: value, in: bounds, step: step, label: { Text(title) }, onEditingChanged: onEditingChanged) }
}

/// UIKit's stepper counts from -1 to 1 around the value that it is always put back to: the binding has the value.
struct _ApxStepperView: View {
  typealias Body = Never
  let up: (() -> Void)?, down: (() -> Void)?, editing: (Bool) -> Void, said: String?
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxStepperNode ?? _ApxStepperNode(cx)
    n.context = cx; n.value = v
    n.ui.minimumValue = v.down == nil ? 0 : -1; n.ui.maximumValue = v.up == nil ? 0 : 1
    n.ui.accessibilityValue = v.said
    n.ui.isEnabled = cx.environment.isEnabled
    return n
  }
}
final class _ApxStepperNode: _ApxLeaf<_ApxStepper> {
  var value: _ApxStepperView?
  init(_ cx: _ApxContext) {
    super.init(_ApxStepper(frame: .zero), cx)
    ui.autorepeat = false
    ui.changed = { [weak self] in
      guard let self else { return }
      let by = self.ui.value
      self.ui.value = 0
      self.value?.editing(true)
      if by > 0 { self.value?.up?() } else if by < 0 { self.value?.down?() }
      self.value?.editing(false)
    }
  }
  override func measure(_ p: ProposedViewSize) -> CGSize { ui.intrinsicContentSize }
}
final class _ApxStepper: UIStepper {
  var changed: () -> Void = {}
  override init(frame: CGRect) { super.init(frame: frame); addTarget(self, action: #selector(fire), for: .valueChanged) }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  @objc private func fire() { changed() }
}
#endif
