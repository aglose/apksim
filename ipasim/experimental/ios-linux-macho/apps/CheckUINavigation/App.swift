import SwiftUI
import UIKit

// Pages, tabs, sheets, alerts and their bars. A link of the app chooses what is on the screen: checkuinav://tabs, and what comes after the host goes on in there.
@main
struct CheckUINavigationApp: App {
    @State private var screen = "menu"
    @State private var rest: [String] = []
    @StateObject private var model = Model()

    var body: some Scene {
        WindowGroup {
            Group {
                switch screen {
                case "stack": StackScreen(deep: rest)
                case "path": PathScreen()
                case "old": OldScreen()
                case "tabs": TabsScreen()
                case "newtabs": NewTabsScreen()
                case "pages": PagesScreen()
                case "sheets": SheetsScreen()
                case "alerts": AlertsScreen()
                case "bars": BarsScreen()
                case "split": SplitScreen()
                default: Text("menu")
                }
            }
            .environmentObject(model)
            .environment(\.flavor, model.flavor)
            .onOpenURL { url in
                rest = url.pathComponents.filter { $0 != "/" }
                screen = url.host ?? "menu"
            }
        }
    }
}

final class Model: ObservableObject {
    @Published var n = 0
    @Published var flavor = "plain"
}
private struct FlavorKey: EnvironmentKey { static let defaultValue = "none" }
extension EnvironmentValues { var flavor: String { get { self[FlavorKey.self] } set { self[FlavorKey.self] = newValue } } }

struct Fruit: Identifiable, Hashable { let name: String; var id: String { name } }

// MARK: Stacks

struct StackScreen: View {
    let deep: [String]
    @EnvironmentObject private var model: Model
    @State private var path: [Fruit] = []
    @State private var seen: [String] = []
    @State private var isExtra = false
    @State private var title = "Fruits"

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 12) {
                NavigationLink("Apple", value: Fruit(name: "Apple"))
                NavigationLink(value: Fruit(name: "Pear")) { Label("Pear", systemImage: "leaf") }
                NavigationLink("No Fruit", value: 5.5)
                NavigationLink("Plain page") { Counted(name: "plain page").navigationTitle("Plain") }
                Button("Two at once") { path = [Fruit(name: "Fig"), Fruit(name: "Kiwi")] }
                Button("Extra") { isExtra = true }
                Button("Rename") { title = "Obst" }
                Text("path \(path.map(\.name).joined(separator: ">"))")
                Text("seen \(seen.joined(separator: " "))")
            }
            .navigationTitle(title)
            .navigationDestination(for: Fruit.self) { f in
                FruitPage(fruit: f, path: $path)
                    .onAppear { seen.append("+\(f.name)") }
                    .onDisappear { seen.append("-\(f.name)") }
            }
            .navigationDestination(isPresented: $isExtra) { Counted(name: "extra page").navigationTitle("Extra") }
            .toolbar { Button("Plus") { model.n += 1 } }
        }
        .onChange(of: deep) { d in path = d.map { Fruit(name: $0) } }
        .onAppear { path = deep.map { Fruit(name: $0) } }
    }
}

struct FruitPage: View {
    let fruit: Fruit
    @Binding var path: [Fruit]
    @EnvironmentObject private var model: Model
    @Environment(\.flavor) private var flavor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented

    var body: some View {
        VStack(spacing: 12) {
            Text("\(fruit.name) n \(model.n) \(flavor) \(isPresented ? "presented" : "root")")
            Button("More n") { model.n += 1 }
            Button("Sweeter") { model.flavor = "sweet" }
            NavigationLink("Next", value: Fruit(name: "Plum"))
            Button("Leave") { dismiss() }
            Button("To the start") { path = [] }
        }
        .navigationTitle(fruit.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct Counted: View {
    let name: String
    @State private var n = 0
    var body: some View { Button("\(name) \(n)") { n += 1 } }
}

struct PathScreen: View {
    @State private var path = NavigationPath()
    @State private var kept: Data?

    var body: some View {
        VStack {
            NavigationStack(path: $path) {
                Text("start")
                    .navigationTitle("Path")
                    .navigationDestination(for: Int.self) { Text("number \($0)").navigationTitle("Number \($0)") }
                    .navigationDestination(for: String.self) { Text("word \($0)").navigationTitle("Word \($0)") }
            }
            Text("count \(path.count)")
            HStack {
                Button("Push 7") { path.append(7) }
                Button("Push ab") { path.append("ab") }
                Button("Keep") { kept = path.codable.flatMap { try? JSONEncoder().encode($0) } }
                Button("Restore") {
                    if let kept, let c = try? JSONDecoder().decode(NavigationPath.CodableRepresentation.self, from: kept) { path = NavigationPath(c) }
                }
                Button("Clear") { path.removeLast(path.count) }
            }
        }
    }
}

struct OldScreen: View {
    @State private var isActive = false
    @State private var chosen: String?

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                NavigationLink(destination: Counted(name: "simple"), label: { Text("Simple") })
                NavigationLink(destination: NoWayBack(), isActive: $isActive) { Text("By state") }
                NavigationLink(destination: Text("page a"), tag: "a", selection: $chosen) { Text("Tag a") }
                NavigationLink(destination: Text("page b"), tag: "b", selection: $chosen) { Text("Tag b") }
                Button("Choose b") { chosen = "b" }
                Text("active \(isActive ? "yes" : "no") chosen \(chosen ?? "none")")
            }
            .navigationBarTitle("Old", displayMode: .large)
            .navigationBarItems(leading: Button("Left") { chosen = "a" }, trailing: Button("Right") { isActive = true })
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

struct NoWayBack: View {
    @Environment(\.presentationMode) private var mode
    var body: some View {
        Button("Go back") { mode.wrappedValue.dismiss() }
            .navigationBarBackButtonHidden(true)
            .navigationBarTitle("No way back")
    }
}

// MARK: Tabs

struct TabsScreen: View {
    @State private var chosen = 1
    @State private var seen: [String] = []
    @State private var mails = 3
    @State private var hasThird = true

    var body: some View {
        TabView(selection: $chosen) {
            NavigationStack {
                VStack(spacing: 12) {
                    Text("home \(seen.joined(separator: " "))")
                    Counted(name: "home count")
                    NavigationLink("Deeper") { Text("deep in home").navigationTitle("Deep") }
                    Button("To mail") { chosen = 2 }
                    Button("Without third") { hasThird.toggle() }
                }
                .navigationTitle("Home")
            }
            .tabItem { Label("Home", systemImage: "house") }
            .tag(1)
            .onAppear { seen.append("+home") }
            .onDisappear { seen.append("-home") }
            VStack {
                Text("mails \(mails) chosen \(chosen)")
                Button("Read one") { mails -= 1 }
            }
            .onAppear { seen.append("+mail") }
            .badge(mails)
            .tabItem { Image(systemName: "envelope"); Text("Mail") }
            .tag(2)
            if hasThird { Text("third page").tabItem { Text("Third") }.tag(3) }
        }
    }
}

/// The runner says that it is iOS 17, so `if #available` would never show these: the function is called by its name.
@available(iOS 18, *) @_silgen_name("checkuinav_newtabs") func newTabs() -> AnyView { AnyView(NewTabs()) }
@_silgen_name("checkuinav_newtabs") func newTabsAnyway() -> AnyView
struct NewTabsScreen: View { var body: some View { newTabsAnyway() } }

@available(iOS 18, *) struct NewTabs: View {
    enum Place: Hashable { case one, two, three, find }
    @State private var place = Place.one
    var body: some View {
        TabView(selection: $place) {
            Tab("One", systemImage: "1.circle", value: .one) { Button("one, go to two") { place = .two } }
            Tab("Two", systemImage: "2.circle", value: Place.two) { Text("this is two") }.badge("new")
            TabSection("More of them") {
                Tab("Three", systemImage: "3.circle", value: Place.three) { Text("this is three") }
            }
            Tab(value: .find, role: .search) { Text("this is find") }
        }
    }
}

struct PagesScreen: View {
    @State private var page = 0
    var body: some View {
        VStack {
            TabView(selection: $page) {
                ForEach(0..<4) { i in
                    Text("page number \(i)").frame(maxWidth: .infinity, maxHeight: .infinity).background(i % 2 == 0 ? Color.orange : .teal)
                }
            }
            .tabViewStyle(.page)
            Text("on page \(page)")
            Button("Last page") { withAnimation { page = 3 } }
        }
    }
}

// MARK: Sheets

struct SheetsScreen: View {
    @EnvironmentObject private var model: Model
    @State private var isOpen = false
    @State private var isCovered = false
    @State private var isPopped = false
    @State private var isLocked = false
    @State private var fruit: Fruit?
    @State private var detent = PresentationDetent.medium
    @State private var log: [String] = []

    var body: some View {
        VStack(spacing: 12) {
            Text("log \(log.joined(separator: " "))")
            Text("n \(model.n) detent \(detent == .medium ? "medium" : detent == .large ? "large" : "other")")
            Button("Sheet") { isOpen = true }
            Button("Item") { fruit = Fruit(name: "Lime") }
            Button("Cover") { isCovered = true }
            Button("Pop") { isPopped = true }
                .popover(isPresented: $isPopped) { VStack { Text("popped"); Button("Unpop") { isPopped = false } } }
        }
        .sheet(isPresented: $isOpen, onDismiss: { log.append("sheet") }) {
            SheetPage(isLocked: $isLocked)
                .presentationDetents([.medium, .large], selection: $detent)
                .presentationDragIndicator(.visible)
                .interactiveDismissDisabled(isLocked)
        }
        .sheet(item: $fruit, onDismiss: { log.append("item") }) { f in
            NavigationStack {
                VStack {
                    Text("the \(f.name)")
                    Button("Another") { fruit = Fruit(name: "Melon") }
                }
                .navigationTitle("Item")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { fruit = nil } }
                    ToolbarItem(placement: .cancellationAction) { CloseButton() }
                }
            }
        }
        .fullScreenCover(isPresented: $isCovered, onDismiss: { log.append("cover") }) { VStack { Text("covered"); CloseButton() } }
    }
}
struct CloseButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { Button("Close it") { dismiss() } }
}
struct SheetPage: View {
    @Binding var isLocked: Bool
    @EnvironmentObject private var model: Model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.flavor) private var flavor
    @State private var isInner = false
    var body: some View {
        VStack(spacing: 10) {
            Text("in the sheet \(model.n) \(flavor)")
            Button("Count") { model.n += 1 }
            Toggle("Locked", isOn: $isLocked).fixedSize()
            Button("Inner") { isInner = true }
            Button("Dismiss") { dismiss() }
        }
        .sheet(isPresented: $isInner) { VStack { Text("sheet in the sheet"); CloseButton() } }
    }
}

// MARK: Alerts

struct Trouble: LocalizedError { var errorDescription: String? { "It went wrong" }; var recoverySuggestion: String? { "Try it later" } }

struct AlertsScreen: View {
    @State private var shown = ""
    @State private var name = "Ann"
    @State private var said = "nothing"
    @State private var fruit: Fruit?
    @State private var trouble: Trouble?

    private func on(_ s: String) -> Binding<Bool> { Binding(get: { shown == s }, set: { if !$0 && shown == s { shown = "" } }) }

    var body: some View {
        VStack(spacing: 8) {
            Text("said \(said), \(shown.isEmpty ? "closed" : "open") name \(name)")
            ForEach(["simple", "ask", "bare", "dialog", "old two", "old sheet"], id: \.self) { s in Button("Show \(s)") { shown = s } }
            Button("Show item") { fruit = Fruit(name: "Date") }
            Button("Show error") { trouble = Trouble() }
        }
        .alert("Simple?", isPresented: on("simple")) {
            Button("Yes") { said = "yes" }
            Button("Then") { said = "then"; shown = "bare" }
            Button("Erase", role: .destructive) { said = "erase" }
            Button("Never mind", role: .cancel) { said = "cancel" }
        } message: { Text("A message with \(2) parts") }
        .alert("Who?", isPresented: on("ask")) {
            TextField("Name", text: $name)
            Button("Set") { said = "set \(name)" }.disabled(name.isEmpty)
        }
        .alert("Bare", isPresented: on("bare")) {}
        .alert(isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } }), error: trouble) { _ in
            Button("Pity") { said = "pity" }
        } message: { Text($0.recoverySuggestion ?? "") }
        .confirmationDialog("Which one?", isPresented: on("dialog"), titleVisibility: .visible) {
            Button("First") { said = "first" }
            Button("Second") { said = "second" }
        }
        .background(Color.clear.alert(isPresented: on("old two")) {
            Alert(title: Text("Old"), message: Text("with two"), primaryButton: .destructive(Text("Go")) { said = "go" }, secondaryButton: .cancel())
        })
        .background(Color.clear.actionSheet(isPresented: on("old sheet")) {
            ActionSheet(title: Text("Pick"), buttons: [.default(Text("Red")) { said = "red" }, .cancel { said = "no color" }])
        })
        .background(Color.clear.alert(item: $fruit) { f in Alert(title: Text("A \(f.name)"), dismissButton: .default(Text("Fine")) { said = f.name }) })
    }
}

// MARK: Bars

struct BarsScreen: View {
    @State private var said = "nothing"
    @State private var isHidden = false
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("said \(said)")
                TextField("Write", text: $text).focused($isTyping).textFieldStyle(.roundedBorder)
                Button("Bar \(isHidden ? "on" : "off")") { isHidden.toggle() }
                NavigationLink("On") { VStack { Text("second"); CloseButton() }.toolbar(.hidden, for: .navigationBar) }
            }
            .padding()
            .navigationTitle("Bars")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isHidden ? .hidden : .visible, for: .navigationBar)
            .toolbarBackground(Color.yellow, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) { VStack { Text("Principal").bold(); Text("below it").font(.caption) } }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { said = "star" } label: { Label("Star", systemImage: "star") }
                    Menu("More") { Button("Menu one") { said = "one" }; Button("Menu two") { said = "two" } }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Low left") { said = "low left" }
                    Spacer()
                    Text("\(text.count) letters")
                    Spacer()
                    Button("Low right") { said = "low right" }.disabled(text.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Hide keys") { isTyping = false; said = "hidden" } }
            }
        }
    }
}

struct SplitScreen: View {
    @State private var chosen: String?
    var body: some View {
        NavigationSplitView {
            VStack { ForEach(["north", "south"], id: \.self) { p in Button("Go \(p)") { chosen = p } }; NavigationLink("Link west", value: "west") }
                .navigationTitle("Places")
                .navigationDestination(for: String.self) { Text("value \($0)") }
        } detail: { Text("detail \(chosen ?? "none")").navigationTitle("Detail") }
    }
}
