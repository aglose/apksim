import SwiftUI

// What the six apps written from the documentation (Courier, Storefront, Streaks, Parlor, Turntable, Wayfarer) showed to be wrong: a page for each.
@main
struct CheckUIAppsApp: App {
  var body: some Scene { WindowGroup { Pages() } }
}
struct Pages: View {
  @State private var page = "none"
  var body: some View {
    Group {
      switch page {
      case "Tokens": Tokens()
      case "Columns": Columns()
      case "Cover": Cover()
      case "Bars": Bars()
      case "Replace": Replace()
      case "Beneath": Beneath()
      case "Square": Square()
      case "Hidden": Hidden(isPaged: false)
      case "HiddenPages": Hidden(isPaged: true)
      case "History": NavigationStack { HistoryStart() }
      default: Text("page \(page)")
      }
    }
    .onOpenURL { page = $0.host() ?? "none" }
  }
}
