// Finding text in a TextEditor: the panel is the kit's (UIFindInteraction), and `findNavigator` shows and hides it.
#if canImport(UIKit)
import UIKit
#endif

/// The status of the find navigator, for the views in which text is edited.
public struct FindContext {
  /// Whether it is shown; nil without `findNavigator(isPresented:)`.
  public let isPresented: Binding<Bool>?
  public let supportsReplace: Bool
}
extension EnvironmentValues {
  private enum Presented {}
  private enum Finds {}
  private enum Replaces {}
  var findPresented: Binding<Bool>? { get { self[_ApxKey(Presented.self, nil)] } set { self[_ApxKey(Presented.self, nil)] = newValue } }
  var findDisabled: Bool { get { self[_ApxKey(Finds.self, false)] } set { self[_ApxKey(Finds.self, false)] = newValue } }
  var replaceDisabled: Bool { get { self[_ApxKey(Replaces.self, false)] } set { self[_ApxKey(Replaces.self, false)] = newValue } }
  /// Nil where `findDisabled` keeps text from being found.
  public var findContext: FindContext? { findDisabled ? nil : FindContext(isPresented: findPresented, supportsReplace: !replaceDisabled) }
}
extension View {
  nonisolated public func findDisabled(_ isDisabled: Bool = true) -> some View { environment(\.findDisabled, isDisabled) }
  nonisolated public func replaceDisabled(_ isDisabled: Bool = true) -> some View { environment(\.replaceDisabled, isDisabled) }
  /// A `findDisabled` counts when it is nearer to the editor than this.
  nonisolated public func findNavigator(isPresented: Binding<Bool>) -> some View { modifier(_ApxFindNavigator(isPresented: isPresented)) }
}
struct _ApxFindNavigator: ViewModifier {
  let isPresented: Binding<Bool>
  func body(content: Content) -> some View {
    _ = isPresented.wrappedValue                               // the editors look at it again when it changes
    return content.transformEnvironment(\.self) { $0.findPresented = isPresented; $0.findDisabled = false }
  }
}

#if canImport(UIKit)
/// Of several editors under one `findNavigator` one shows the panel: the first that is asked.
nonisolated(unsafe) private weak var finding: _ApxEditorNode?
extension _ApxEditorNode {
  func setUpFind() {
    let c = context.environment.findContext
    if ui.isFindInteractionEnabled != (c != nil) { ui.isFindInteractionEnabled = c != nil }
    guard let wanted = c?.isPresented?.wrappedValue, let panel = ui.findInteraction, wanted != panel.isFindNavigatorVisible, ui.window != nil else { return }
    after(.presentation) { [weak self] in
      guard let self, self.isAlive, self.ui.window != nil, let c = self.context.environment.findContext, let panel = self.ui.findInteraction,
            let wanted = c.isPresented?.wrappedValue, wanted != panel.isFindNavigatorVisible else { return }
      if !wanted { panel.dismissFindNavigator(); return }
      if let other = finding, other !== self, other.ui.window != nil, other.ui.findInteraction?.isFindNavigatorVisible == true { return }
      finding = self
      panel.presentFindNavigator(showingReplace: false)
    }
  }
  func findShown(_ isShown: Bool) {
    if isShown { finding = self }
    guard isAlive, let b = context.environment.findContext?.isPresented, b.wrappedValue != isShown else { return }
    b.wrappedValue = isShown
  }
}
#endif
