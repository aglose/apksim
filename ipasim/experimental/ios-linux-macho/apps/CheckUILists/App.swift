import SwiftUI

// Lists, forms, scroll views and lazy stacks. The first page is a List itself; each of the others is behind a button in it. check.py drives it.

@main
struct CheckUIListsApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }  // check.py reads what is printed
  var body: some Scene { WindowGroup { Root() } }
}
struct Root: View {
  @State private var page = ""
  let pages = ["Rows", "Thousand", "Plain", "Pick", "Form", "Scroll", "Grids", "Pinned", "Paging", "Outline", "Search", "Refresh", "Nothing", "Table", "Written"]
  var body: some View {
    VStack(spacing: 0) {
      if page.isEmpty {
        List(pages, id: \.self) { p in Button(p) { page = p } }
      } else {
        Button("back") { page = "" }.frame(height: 30)
        shown
      }
    }
  }
  @ViewBuilder var shown: some View {
    switch page {
    case "Rows": Rows()
    case "Thousand": Thousand()
    case "Plain": Plain()
    case "Pick": Pick()
    case "Form": Settings()
    case "Scroll": Scrolls()
    default: more
    }
  }
  @ViewBuilder var more: some View {
    switch page {
    case "Grids": Grids()
    case "Pinned": Pinned()
    case "Paging": Paging()
    case "Outline": Outline()
    case "Search": Search()
    case "Refresh": Refresh()
    case "Nothing": ContentUnavailableView("Nothing Here", systemImage: "tray", description: Text("Try another one."))
    case "Table": People()
    default: Written()
    }
  }
}

struct Fruit: Identifiable, Hashable { let id: Int; var name: String }

/// Sections, deleting, moving, swiping and a badge.
struct Rows: View {
  @State private var fruits = [Fruit(id: 1, name: "Apple"), Fruit(id: 2, name: "Pear"), Fruit(id: 3, name: "Plum"), Fruit(id: 4, name: "Fig")]
  @State private var nextNumber = 4
  @State private var open = true
  @State private var liked = "none"
  @State private var mode = EditMode.inactive
  var body: some View {
    HStack {
      EditButton()
      Button("add") {
        withAnimation {
          fruits.append(Fruit(id: nextNumber + 1, name: "New \(nextNumber)"))
          nextNumber += 1
        }
      }
      Text("liked \(liked)")
    }.environment(\.editMode, $mode)
    List {
      Section {
        ForEach(fruits) { f in
          Counted(name: f.name)
            .swipeActions(edge: .leading) { Button("Like") { liked = f.name }.tint(.green) }
        }
        .onDelete { fruits.remove(atOffsets: $0) }
        .onMove { fruits.move(fromOffsets: $0, toOffset: $1); print("order " + fruits.map(\.name).joined(separator: " ")) }
      } header: { Text("Fruits") } footer: { Text("All of them grow on trees.").frame(width: 393) }
      Section("Closing", isExpanded: $open) { Text("inside").badge(7); Text("coloured").listRowBackground(Color.yellow).listRowInsets(EdgeInsets(top: 0, leading: 60, bottom: 0, trailing: 0)) }
      Section { Button(open ? "close it" : "open it") { withAnimation { open.toggle() } } }
    }
    .environment(\.editMode, $mode)
  }
}
/// A row with a state, which it keeps when others come and go and when it is out of sight.
struct Counted: View {
  let name: String
  @State private var n = 0
  var body: some View { HStack { Text("\(name) \(n)"); Spacer(); Button("+\(name)") { n += 1 }.buttonStyle(.borderless) } }
}

/// How many rows are made for what is seen.
struct Thousand: View {
  @State private var items = (0..<1000).map { Fruit(id: $0, name: "row \($0)") }
  static var bodies = 0
  struct Row: View { let item: Fruit; var body: some View { Thousand.bodies += 1; return Counted(name: item.name) } }
  var body: some View {
    ScrollViewReader { proxy in
      HStack {
        Button("count") { print("bodies \(Thousand.bodies)"); Thousand.bodies = 0 }
        Button("change") { items[3].name = "changed" }
        Button("to 900") { proxy.scrollTo(900, anchor: .center) }
        Button("to 0") { withAnimation { proxy.scrollTo(0) } }
      }
      List(items) { Row(item: $0) }
    }
  }
}

struct Plain: View {
  var body: some View {
    List {
      Section { ForEach(0..<30) { Text("one \($0)") } } header: { Text("First") }
      Section { ForEach(0..<30) { Text("two \($0)") }.listRowSeparator(.hidden) } header: { Text("Second") }
    }
    .listStyle(.plain)
  }
}

struct Pick: View {
  @State private var one: Int?
  @State private var many = Set<Int>()
  @State private var mode = EditMode.active
  var body: some View {
    Text("one \(one ?? -1) many \(many.sorted().map(String.init).joined(separator: ","))")
    List(0..<3, id: \.self, selection: $one) { Text("single \($0)") }.frame(height: 200)
    List(0..<3, id: \.self, selection: $many) { Text("multi \($0)") }.environment(\.editMode, $mode)
  }
}

struct Settings: View {
  @State private var name = "Ann"
  @State private var on = false
  @State private var level = 0.5
  @State private var kind = 1
  @State private var count = 2
  var body: some View {
    Form {
      Section("Person") {
        TextField("Name", text: $name)
        LabeledContent("Number", value: "42")
        LabeledContent("Custom") { Image(systemName: "star") }
        Toggle("Enabled", isOn: $on)
      }
      Section {
        Picker("Kind", selection: $kind) { Text("A").tag(1); Text("B").tag(2) }.pickerStyle(.segmented)
        Slider(value: $level, in: 0...1)
        Stepper("Count \(count)", value: $count)
        DisclosureGroup("More") { Text("hidden text") }
        Text("\(name) \(on ? "on" : "off")")
      } footer: { Text("A footer that is long enough to need a second line, because it goes on and on until there is no room left.") }
    }
  }
}

struct Scrolls: View {
  @State private var y = 0
  @State private var phase = "idle"
  var body: some View {
    Text("y \(y)")
    ScrollView(.horizontal, showsIndicators: false) { LazyHStack { ForEach(0..<100) { Text("h\($0)").frame(width: 80, height: 40).background(Color.orange) } } }.frame(height: 50)
    ScrollView {
      VStack { ForEach(0..<40) { i in Text("line \(i)").frame(maxWidth: .infinity, minHeight: 40).background(Color.gray.opacity(0.2)) } }
    }
    .contentMargins(.top, 20, for: .scrollContent)
    .modifier(Watch(y: $y))
  }
}
struct Watch: ViewModifier {
  @Binding var y: Int
  func body(content: Content) -> some View {
    if #available(iOS 18, *) { content.onScrollGeometryChange(for: Int.self, of: { Int($0.contentOffset.y + $0.contentInsets.top) }, action: { y = $1 }) } else { content; Text("before iOS 18") }
  }
}

struct Grids: View {
  var body: some View {
    ScrollView {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 10)], spacing: 10) {
        ForEach(0..<200) { i in Text("g\(i)").frame(maxWidth: .infinity, minHeight: 60).background(Color.blue.opacity(0.3)) }
      }
      .padding()
    }
  }
}
struct Pinned: View {
  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
        ForEach(0..<5) { s in
          Section { ForEach(0..<20) { Text("cell \(s) \($0)").frame(height: 30) } } header: { Text("Head \(s)").frame(maxWidth: .infinity).background(Color.green) }
        }
      }
    }
  }
}
struct Paging: View {
  @State private var at: Int? = 0
  var body: some View {
    Text("page \(at ?? -1)")
    Button("page three") { withAnimation { at = 3 } }
    if #available(iOS 17, *) {
      ScrollView(.horizontal) {
        LazyHStack(spacing: 0) { ForEach(0..<6, id: \.self) { i in Text("P\(i)").font(.largeTitle).frame(width: UIScreen.main.bounds.width, height: 300) } }.scrollTargetLayout()
      }
      .scrollTargetBehavior(.paging).scrollPosition(id: $at)
    }
  }
}
struct Folder: Identifiable { let id: String; var inside: [Folder]? }
struct Outline: View {
  let all = [Folder(id: "Music", inside: [Folder(id: "Rock", inside: [Folder(id: "Song")]), Folder(id: "Jazz")]), Folder(id: "Notes")]
  var body: some View { List(all, children: \.inside) { Text($0.id) } }
}
struct Search: View {
  @State private var text = ""
  @State private var scope = 0
  let names = ["Anna", "Bert", "Carl"]
  var body: some View {
    List(names.filter { text.isEmpty || $0.localizedStandardContains(text) }, id: \.self) { Text($0) }
      .searchable(text: $text, prompt: "Find a name")
      .searchSuggestions { if text == "B" { Text("Bertha").searchCompletion("Bert") } }
      .searchScopes($scope) { Text("All").tag(0); Text("Some").tag(1) }
    Text("scope \(scope) text \(text)")
  }
}
struct Refresh: View {
  @State private var n = 0
  @State private var isAway = false
  var body: some View {
    if isAway { Text("loading") }
    else {
      // The second time the list goes while the finger still pulls it.
      List { Text("loaded \(n)") }.refreshable { isAway = n > 0; try? await Task.sleep(nanoseconds: 300_000_000); isAway = false; n += 1 }
    }
  }
}
struct Person: Identifiable { let id: Int; let name: String, age: Int }
struct NameColumn: TableColumnContent {
  typealias TableRowValue = Person
  typealias TableColumnSortComparator = Never
  var tableColumnBody: some TableColumnContent<Person, Never> {
    TableColumn("Name", value: \Person.name)
  }
}
struct People: View {
  @State private var picked: Int?
  let all = [Person(id: 1, name: "Ann", age: 30), Person(id: 2, name: "Bo", age: 40)]
  var body: some View {
    Table(all, selection: $picked) {
      NameColumn()
      TableColumn("Age") { Text("\($0.age)") }
    }
    Text("picked \(picked ?? 0)")
  }
}
/// A table whose rows the app writes itself, below a bar whose buttons are of data too.
struct Written: View {
  @State private var picked: Int?
  @State private var isOpen = false
  @State private var all = [Person(id: 1, name: "Ann", age: 30), Person(id: 2, name: "Bo", age: 40)]
  @State private var pressed = ""
  var body: some View {
    NavigationStack {
      Table(of: Person.self, selection: $picked) {
        Group { TableColumn("Name") { (p: Person) in Text(p.name) }; TableColumn("Age") { (p: Person) in Text("\(p.age)") } }
      } rows: {
        Section("Known") { ForEach(all) }
        Section(isExpanded: $isOpen) { TableRow(Person(id: 9, name: "Zed", age: 1)) } header: { Text("Folded") }
        if all.count > 2 { TableRow(Person(id: 8, name: "Eve", age: 2)).contextMenu { Button("Greet") { pressed = "greeted" } } }
      }
      .toolbar { ForEach(all) { p in ToolbarItem(placement: .topBarTrailing) { Button("To \(p.name)") { pressed = p.name } } } }
    }
    Text("chose \(picked ?? 0) \(pressed)")
    Button("Unfold") { isOpen = true }
    Button("Add") { all.insert(Person(id: 3, name: "Cy", age: 50), at: 1) }
  }
}
