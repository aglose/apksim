// One page for each group of things, opened by its name in a URL: checkuimore://Cells.
import SwiftUI

struct CheckUIMoreApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }
  var body: some Scene { WindowGroup { Pages() }.commands { Jumps() } }
}

struct Pages: View {
  private static let names = [
    "Cells", "Grid", "Fields", "Chat", "Bottom", "Ignores", "Long", "Scopes", "Effects", "Keys", "Phases", "Rows", "Offered", "Menus",
    "Title", "Sets", "Suggest", "Split", "Focused", "Scoped", "Unseen", "Values", "Documents", "Files", "Providers", "Leaving"
  ]
  @State private var page = "none"
  var body: some View {
    Group {
      switch page {
      case "Cells": Table().ignoresSafeArea()
      case "Grid": Collection().ignoresSafeArea()
      case "Fields": Fields()
      case "Chat": NavigationStack { Chat() }
      case "Bottom": Bottom(ignores: false)
      case "Ignores": Bottom(ignores: true)
      case "Long": Long()
      case "Scopes": Scopes()
      case "Effects": Effects()
      case "Keys": Keys()
      case "Phases": Phases()
      case "Rows": EditedRows()
      case "Offered": Offered()
      case "Menus": SelectionMenus()
      case "Title": TitleMenu()
      case "Sets": Sets()
      case "Suggest": Suggest()
      case "Split": Columns()
      case "Focused": Focused()
      case "Typing": Typing()
      case "Scoped": Scoped()
      case "Unseen": Unseen()
      case "Values": Values().springLoadingBehavior(.disabled).navigationLinkIndicatorVisibility(.hidden)
      case "Documents": Documents()
      case "Files": Files()
      case "Providers": Providers()
      case "Leaving": Leaving()
      default:
        // Named here too, so that random taps (tests/monkey.py) get to them.
        VStack(spacing: 4) { Text("page \(page)"); ForEach(Self.names, id: \.self) { n in Button(n) { page = n } } }
      }
    }
    .onOpenURL { if $0.host == "leave" { NotificationCenter.default.post(name: Leaving.leave, object: nil) } else { page = $0.host ?? "none" } }
  }
}
