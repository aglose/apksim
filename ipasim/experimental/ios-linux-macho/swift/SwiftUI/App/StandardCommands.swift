// The commands that SwiftUI has ready. No menu shows them here, but their keys work, as those of an app's own commands do.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

private func top() -> UIViewController? {
  var c = UIApplication.shared.windows.first { $0.isKeyWindow }?.rootViewController
  while let p = c?.presentedViewController, !p.isBeingDismissed { c = p }
  return c
}
/// UNDOCUMENTED: the keys, which are those that apps of a Mac have for it.
public struct SidebarCommands: Commands {
  public init() {}
  public var body: some Commands {
    CommandGroup(after: .sidebar) {
      Button("Toggle Sidebar") {
        func split(_ c: UIViewController?) -> UISplitViewController? { c.flatMap { c in c as? UISplitViewController ?? c.children.lazy.compactMap(split).first } }
        guard let s = split(top()), !s.isCollapsed else { return }
        UIView.animate(withDuration: 0.25) { if s.displayMode == .secondaryOnly { s.show(.primary) } else { s.hide(.primary) } }
      }.keyboardShortcut("s", modifiers: [.control, .command])
    }
  }
}
/// Nobody can hide or change a toolbar of iOS, so that there is nothing for them to do.
public struct ToolbarCommands: Commands { public init() {}; public var body: some Commands { EmptyCommands() } }
/// There are no devices nearby.
public struct ImportFromDevicesCommands: Commands { public init() {}; public var body: some Commands { EmptyCommands() } }
public struct InspectorCommands: Commands {
  public init() {}
  public var body: some Commands {
    CommandGroup(after: .sidebar) { Button("Toggle Inspector") { _ApxInspectors.all.last?.isPresented.wrappedValue.toggle() }.keyboardShortcut("i", modifiers: [.control, .command]) }
  }
}
/// The inspectors that are there now, the last one that came last.
enum _ApxInspectors { nonisolated(unsafe) static var all: [(id: UUID, isPresented: Binding<Bool>)] = [] }
/// Sent to who has the cursor. What cuts, copies and pastes, and the keys of a find bar, UIKit has by itself.
private func send(_ s: Selector) { UIApplication.shared.sendAction(s, to: nil, from: nil, for: nil) }
public struct TextEditingCommands: Commands {
  public init() {}
  public var body: some Commands {
    CommandGroup(after: .textEditing) {
      Button("Find") { send(#selector(UIResponder.find(_:))) }.keyboardShortcut("f")
      Button("Find and Replace") { send(#selector(UIResponder.findAndReplace(_:))) }.keyboardShortcut("f", modifiers: [.option, .command])
      Button("Use Selection for Find") { send(#selector(UIResponder.useSelectionForFind(_:))) }.keyboardShortcut("e")
    }
  }
}
public struct TextFormattingCommands: Commands {
  public init() {}
  public var body: some Commands {
    CommandGroup(after: .textFormatting) {
      Button("Bold") { send(#selector(UIResponder.toggleBoldface(_:))) }.keyboardShortcut("b")
      Button("Italic") { send(#selector(UIResponder.toggleItalics(_:))) }.keyboardShortcut("i")
      Button("Underline") { send(#selector(UIResponder.toggleUnderline(_:))) }.keyboardShortcut("u")
      Button("Bigger") { send(#selector(UIResponder.increaseSize(_:))) }.keyboardShortcut("+")
      Button("Smaller") { send(#selector(UIResponder.decreaseSize(_:))) }.keyboardShortcut("-")
    }
  }
}
#endif
