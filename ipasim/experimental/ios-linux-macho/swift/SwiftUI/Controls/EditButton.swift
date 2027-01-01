// The edit mode of a list, and the button that changes it.
#if canImport(UIKit)
import Foundation

public enum EditMode: Hashable, Sendable { case inactive, transient, active; public var isEditing: Bool { self != .inactive } }
extension EnvironmentValues {
  private enum Editing {}
  /// A list reads it, EditButton writes it. `_ApxEditing` gives a page one of its own.
  public var editMode: Binding<EditMode>? { get { self[_ApxKey(Editing.self, nil)] } set { self[_ApxKey(Editing.self, nil)] = newValue } }
}
/// For what has a bar and a list, a page of a navigation or the root of an app: a mode that both see, unless the app gives one itself.
struct _ApxEditing: ViewModifier {
  @State private var mode = EditMode.inactive
  func body(content: Content) -> some View { content.environment(\.editMode, $mode) }
}
public struct EditButton: View {
  @Environment(\.editMode) private var mode
  nonisolated public init() {}
  public var body: some View {
    let isEditing = mode?.wrappedValue.isEditing ?? false
    Button { if let mode { withAnimation { mode.wrappedValue = isEditing ? .inactive : .active } } else { _apxGap("an EditButton without an edit mode around it") } } label: {
      Text(isEditing ? "Done" : "Edit")
    }
  }
}
#endif
