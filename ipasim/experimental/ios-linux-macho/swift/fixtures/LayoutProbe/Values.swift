// Values made by our own code, most of them by initializers and modifiers whose code the compiler takes into the app: their bytes then
// come from there. The numbers tell the fields apart: 11 13 17 19 23 29, 0.25, 0xA1. One line for each, as in Types.swift.
import Combine
import CoreData
import SwiftUI
import UIKit

private var empty: EmptyView { EmptyView() }
@inline(never) private func opaque(_ x: Bool) -> Bool { x }  // the optimizer does not see through it
private var yes: Bool { opaque(true) }
private var no: Bool { opaque(false) }
@MainActor @_transparent private func built<V: View>(@ViewBuilder _ content: () -> V) -> V { content() }

private struct Failed: Error { var code = 11 }

/// Views of ours that say who they are.
struct Numbered: View {
    var number: Int
    var body: some View { EmptyView() }
}

struct Spacing: View {
    var length: CGFloat
    var body: some View { EmptyView() }
}

struct BindingFocus: FocusedValueKey {
    typealias Value = Binding<Int>
}

extension FocusedValues {
    var binding: Binding<Int>? {
        get { self[BindingFocus.self] }
        set { self[BindingFocus.self] = newValue }
    }
}

/// Property wrappers.
@MainActor func wrapperValues() {
    value("State(wrappedValue: true)") { bytes(State(wrappedValue: true)) }
    value("State(wrappedValue: UInt8(0xA1))") { bytes(State(wrappedValue: UInt8(0xA1))) }
    value("State(wrappedValue: UInt32(0xA1B2C3D4))") { bytes(State(wrappedValue: UInt32(0xA1B2C3D4))) }
    value("State(wrappedValue: 0.25)") { bytes(State(wrappedValue: 0.25)) }
    value(#"State(wrappedValue: "sixteen bytes and more")"#) { bytes(State(wrappedValue: "sixteen bytes and more")) }
    value("State(wrappedValue: Model())") { bytes(State(wrappedValue: Model())) }
    value("State(initialValue: 11.0)") { bytes(State(initialValue: 11.0)) }
    value("State<Int?>()") { bytes(State<Int?>()) }
    value("State(wrappedValue: Int?.none)") { bytes(State(wrappedValue: Int?.none)) }
    value("Binding.constant(UInt8(0xA1))") { bytes(Binding.constant(UInt8(0xA1))) }
    value("Binding.constant(11.0)") { bytes(Binding.constant(11.0)) }
    value("Binding(get: { 11.0 }, set: { _ in })") { bytes(Binding(get: { 11.0 }, set: { _ in })) }
    value(#"Binding(get: { "a" }, set: { _ in })"#) { bytes(Binding(get: { "a" }, set: { _ in })) }
    value("Binding(get: { 11.0 }, set: { _, _ in })") { bytes(Binding(get: { 11.0 }, set: { _, _ in })) }
    value("Binding(Binding.constant(11.0))") { bytes(Binding(Binding.constant(11.0))) }
    value("Binding<Double>(Binding.constant(Double?(11)))") { bytes(Binding<Double>(Binding.constant(Double?(11)))) }
    value("StateObject(wrappedValue: Model())") { bytes(StateObject(wrappedValue: Model())) }
    value("ObservedObject(wrappedValue: Model())") { bytes(ObservedObject(wrappedValue: Model())) }
    value("ObservedObject(initialValue: Model())") { bytes(ObservedObject(initialValue: Model())) }
    value("ObservedObject(wrappedValue: Model()).projectedValue") { bytes(ObservedObject(wrappedValue: Model()).projectedValue) }
    value("EnvironmentObject<Model>()") { bytes(EnvironmentObject<Model>()) }
    value(#"Environment(\.colorScheme)"#) { bytes(Environment(\.colorScheme)) }
    value(#"Environment(\.isEnabled)"#) { bytes(Environment(\.isEnabled)) }
    value(#"Environment(\.number)"#) { bytes(Environment(\.number)) }
    value(#"Environment(\.font)"#) { bytes(Environment(\.font)) }
    value(#"Environment(\.dismiss)"#) { bytes(Environment(\.dismiss)) }
    value("FocusState<Bool>()") { bytes(FocusState<Bool>()) }
    value("FocusState<Int?>()") { bytes(FocusState<Int?>()) }
    value("AccessibilityFocusState<Bool>()") { bytes(AccessibilityFocusState<Bool>()) }
    value("LazyState(wrappedValue: 11)") { bytes(LazyState(wrappedValue: 11)) }
    value("GestureState(wrappedValue: 11.0)") { bytes(GestureState(wrappedValue: 11.0)) }
    value("GestureState(initialValue: UInt8(0xA1))") { bytes(GestureState(initialValue: UInt8(0xA1))) }
    value("GestureState(wrappedValue: 11.0, resetTransaction: Transaction())") { bytes(GestureState(wrappedValue: 11.0, resetTransaction: Transaction())) }
    value("GestureState(wrappedValue: 11.0, reset: { _, _ in })") { bytes(GestureState(wrappedValue: 11.0, reset: { _, _ in })) }
    value(#"AppStorage(wrappedValue: true, "flag")"#) { bytes(AppStorage(wrappedValue: true, "flag")) }
    value(#"AppStorage(wrappedValue: 11, "number")"#) { bytes(AppStorage(wrappedValue: 11, "number")) }
    value(#"AppStorage(wrappedValue: "text", "text")"#) { bytes(AppStorage(wrappedValue: "text", "text")) }
    value(#"AppStorage<String?>("nothing")"#) { bytes(AppStorage<String?>("nothing")) }
    value(#"SceneStorage(wrappedValue: true, "flag")"#) { bytes(SceneStorage(wrappedValue: true, "flag")) }
    value("Namespace()") { bytes(Namespace()) }
    value("ScaledMetric(wrappedValue: CGFloat(11))") { bytes(ScaledMetric(wrappedValue: CGFloat(11))) }
    value("ScaledMetric(wrappedValue: CGFloat(11), relativeTo: .title)") { bytes(ScaledMetric(wrappedValue: CGFloat(11), relativeTo: .title)) }
    value(#"FocusedValue(\.number)"#) { bytes(FocusedValue(\.number)) }
    value(#"FocusedBinding(\.binding)"#) { bytes(FocusedBinding(\.binding)) }
    value("UIApplicationDelegateAdaptor(AppDelegate.self)") { bytes(UIApplicationDelegateAdaptor(AppDelegate.self)) }
    value("FetchRequest<NSManagedObject>(sortDescriptors: [])") { bytes(FetchRequest<NSManagedObject>(sortDescriptors: [])) }
    value(#"Wrapped(text: .constant("x"), model: Model())"#) { bytes(Wrapped(text: .constant("x"), model: Model())) }
}

/// View builders and structure.
@MainActor func structureValues() {
    value("EmptyView()") { bytes(EmptyView()) }
    value("AnyView(empty)") { bytes(AnyView(empty)) }
    value(#"AnyView(Text(verbatim: "x"))"#) { bytes(AnyView(Text(verbatim: "x"))) }
    value("TupleView((empty, Numbered(number: 11), Numbered(number: 13)))") { bytes(TupleView((empty, Numbered(number: 11), Numbered(number: 13)))) }
    value("built { Numbered(number: 11); Numbered(number: 13) }") { bytes(built { Numbered(number: 11); Numbered(number: 13) }) }
    value("built { if yes { Numbered(number: 11) } else { Spacing(length: 13) } }") { bytes(built { if yes { Numbered(number: 11) } else { Spacing(length: 13) } }) }
    value("built { if no { Numbered(number: 11) } else { Spacing(length: 13) } }") { bytes(built { if no { Numbered(number: 11) } else { Spacing(length: 13) } }) }
    value("built { if yes { Numbered(number: 11) } }") { bytes(built { if yes { Numbered(number: 11) } }) }
    value("built { if no { Numbered(number: 11) } }") { bytes(built { if no { Numbered(number: 11) } }) }
    value("built { if yes { Numbered(number: 11) } else if no { empty } else { Spacing(length: 13) } }") { bytes(built { if yes { Numbered(number: 11) } else if no { empty } else { Spacing(length: 13) } }) }
    value("built { if #available(iOS 15, *) { Numbered(number: 11) } }") { bytes(built { if #available(iOS 15, *) { Numbered(number: 11) } }) }
    value("Group { Numbered(number: 11) }") { bytes(Group { Numbered(number: 11) }) }
    value("ForEach(0 ..< 7) { Numbered(number: $0) }") { bytes(ForEach(0 ..< 7) { Numbered(number: $0) }) }
    value(#"ForEach(3 ..< 7, id: \.self) { Numbered(number: $0) }"#) { bytes(ForEach(3 ..< 7, id: \.self) { Numbered(number: $0) }) }
    value(#"ForEach([11, 13], id: \.self) { Numbered(number: $0) }"#) { bytes(ForEach([11, 13], id: \.self) { Numbered(number: $0) }) }
    value("ForEach([Item()]) { Numbered(number: $0.number) }") { bytes(ForEach([Item()]) { Numbered(number: $0.number) }) }
    value("ForEach(Binding.constant([Item()])) { Numbered(number: $0.wrappedValue.number) }") { bytes(ForEach(Binding.constant([Item()])) { Numbered(number: $0.wrappedValue.number) }) }
    value("Section { Numbered(number: 11) }") { bytes(Section { Numbered(number: 11) }) }
    value("Section { Numbered(number: 11) } header: { Numbered(number: 13) }") { bytes(Section { Numbered(number: 11) } header: { Numbered(number: 13) }) }
    value("Section { Numbered(number: 11) } header: { Numbered(number: 13) } footer: { Numbered(number: 17) }") { bytes(Section { Numbered(number: 11) } header: { Numbered(number: 13) } footer: { Numbered(number: 17) }) }
    value(#"Section("title") { Numbered(number: 11) }"#) { bytes(Section("title") { Numbered(number: 11) }) }
    value("Numbered(number: 11).modifier(Emphasis())") { bytes(Numbered(number: 11).modifier(Emphasis())) }
    value("ModifiedContent(content: Numbered(number: 11), modifier: Emphasis())") { bytes(ModifiedContent(content: Numbered(number: 11), modifier: Emphasis())) }
    value("Emphasis().concat(Emphasis())") { bytes(Emphasis().concat(Emphasis())) }
    value("Same().equatable()") { bytes(Same().equatable()) }
    value("EquatableView(content: Same())") { bytes(EquatableView(content: Same())) }
    value("empty.id(11)") { bytes(empty.id(11)) }
    value(#"empty.id("name")"#) { bytes(empty.id("name")) }
    value("empty.tag(11)") { bytes(empty.tag(11)) }
    value("empty.tag(UInt8(0xA1))") { bytes(empty.tag(UInt8(0xA1))) }
    value("PlainView()") { bytes(PlainView()) }
}

/// Containers.
@MainActor func containerValues() {
    value("VStack { Numbered(number: 11) }") { bytes(VStack { Numbered(number: 11) }) }
    value("VStack(alignment: .leading) { Numbered(number: 11) }") { bytes(VStack(alignment: .leading) { Numbered(number: 11) }) }
    value("VStack(alignment: .leading, spacing: 13) { Numbered(number: 11) }") { bytes(VStack(alignment: .leading, spacing: 13) { Numbered(number: 11) }) }
    value("VStack(spacing: 0) { empty }") { bytes(VStack(spacing: 0) { empty }) }
    value("HStack { Numbered(number: 11) }") { bytes(HStack { Numbered(number: 11) }) }
    value("HStack(alignment: .top, spacing: 13) { Numbered(number: 11) }") { bytes(HStack(alignment: .top, spacing: 13) { Numbered(number: 11) }) }
    value("ZStack { Numbered(number: 11) }") { bytes(ZStack { Numbered(number: 11) }) }
    value("ZStack(alignment: .topLeading) { Numbered(number: 11) }") { bytes(ZStack(alignment: .topLeading) { Numbered(number: 11) }) }
    value("LazyVStack(alignment: .leading, spacing: 13, pinnedViews: .sectionHeaders) { Numbered(number: 11) }") { bytes(LazyVStack(alignment: .leading, spacing: 13, pinnedViews: .sectionHeaders) { Numbered(number: 11) }) }
    value("LazyHStack(spacing: 13) { Numbered(number: 11) }") { bytes(LazyHStack(spacing: 13) { Numbered(number: 11) }) }
    value("LazyVGrid(columns: [GridItem(.fixed(11))], spacing: 13) { Numbered(number: 11) }") { bytes(LazyVGrid(columns: [GridItem(.fixed(11))], spacing: 13) { Numbered(number: 11) }) }
    value("GridItem(.fixed(11))") { bytes(GridItem(.fixed(11))) }
    value("GridItem(.flexible(minimum: 11, maximum: 13), spacing: 17, alignment: .leading)") { bytes(GridItem(.flexible(minimum: 11, maximum: 13), spacing: 17, alignment: .leading)) }
    value("GridItem(.adaptive(minimum: 11), spacing: 17)") { bytes(GridItem(.adaptive(minimum: 11), spacing: 17)) }
    value("ScrollView { Numbered(number: 11) }") { bytes(ScrollView { Numbered(number: 11) }) }
    value("ScrollView(.horizontal, showsIndicators: false) { Numbered(number: 11) }") { bytes(ScrollView(.horizontal, showsIndicators: false) { Numbered(number: 11) }) }
    value("ScrollView([.horizontal, .vertical]) { Numbered(number: 11) }") { bytes(ScrollView([.horizontal, .vertical]) { Numbered(number: 11) }) }
    value("ScrollViewReader { _ in Numbered(number: 11) }") { bytes(ScrollViewReader { _ in Numbered(number: 11) }) }
    value("GeometryReader { _ in Numbered(number: 11) }") { bytes(GeometryReader { _ in Numbered(number: 11) }) }
    value("Spacer()") { bytes(Spacer()) }
    value("Spacer(minLength: 11)") { bytes(Spacer(minLength: 11)) }
    value("Divider()") { bytes(Divider()) }
    value("List { Numbered(number: 11) }") { bytes(List { Numbered(number: 11) }) }
    value("List([Item()]) { Numbered(number: $0.number) }") { bytes(List([Item()]) { Numbered(number: $0.number) }) }
    value(#"List([11, 13], id: \.self) { Numbered(number: $0) }"#) { bytes(List([11, 13], id: \.self) { Numbered(number: $0) }) }
    value(#"List([Item()], children: \.children) { Numbered(number: $0.number) }"#) { bytes(List([Item()], children: \.children) { Numbered(number: $0.number) }) }
    value("List(selection: .constant(Int?(11))) { Numbered(number: 11) }") { bytes(List(selection: .constant(Int?(11))) { Numbered(number: 11) }) }
    value("List(selection: .constant(Set([11]))) { Numbered(number: 11) }") { bytes(List(selection: .constant(Set([11]))) { Numbered(number: 11) }) }
    value("Form { Numbered(number: 11) }") { bytes(Form { Numbered(number: 11) }) }
    value("GroupBox { Numbered(number: 11) }") { bytes(GroupBox { Numbered(number: 11) }) }
    value(#"GroupBox("title") { Numbered(number: 11) }"#) { bytes(GroupBox("title") { Numbered(number: 11) }) }
    value(#"DisclosureGroup("title") { Numbered(number: 11) }"#) { bytes(DisclosureGroup("title") { Numbered(number: 11) }) }
    value(#"DisclosureGroup("title", isExpanded: .constant(true)) { Numbered(number: 11) }"#) { bytes(DisclosureGroup("title", isExpanded: .constant(true)) { Numbered(number: 11) }) }
    value("NavigationView { Numbered(number: 11) }") { bytes(NavigationView { Numbered(number: 11) }) }
    value(#"NavigationLink("title", destination: Numbered(number: 11))"#) { bytes(NavigationLink("title", destination: Numbered(number: 11))) }
    value("NavigationLink { Numbered(number: 11) } label: { Numbered(number: 13) }") { bytes(NavigationLink { Numbered(number: 11) } label: { Numbered(number: 13) }) }
    value("NavigationLink(destination: Numbered(number: 11)) { Numbered(number: 13) }") { bytes(NavigationLink(destination: Numbered(number: 11)) { Numbered(number: 13) }) }
    value("NavigationLink(isActive: .constant(true)) { Numbered(number: 11) } label: { Numbered(number: 13) }") { bytes(NavigationLink(isActive: .constant(true)) { Numbered(number: 11) } label: { Numbered(number: 13) }) }
    value("TabView { Numbered(number: 11) }") { bytes(TabView { Numbered(number: 11) }) }
    value("TabView(selection: .constant(3)) { Numbered(number: 11) }") { bytes(TabView(selection: .constant(3)) { Numbered(number: 11) }) }
}

/// Text, pictures, controls.
@MainActor func leafValues() {
    value(#"Text(verbatim: "sixteen bytes and more")"#) { bytes(Text(verbatim: "sixteen bytes and more")) }
    value(#"Text(verbatim: "short")"#) { bytes(Text(verbatim: "short")) }
    value(#"Text("sixteen bytes and more")"#) { bytes(Text("sixteen bytes and more")) }
    value(#"Text("short")"#) { bytes(Text("short")) }
    value(#"Text("short" as String)"#) { bytes(Text("short" as String)) }
    value(#"Text("number \(11)")"#) { bytes(Text("number \(11)")) }
    value(#"Text("short", tableName: "Other", bundle: nil, comment: "x")"#) { bytes(Text("short", tableName: "Other", bundle: nil, comment: "x")) }
    value("Text(Date(timeIntervalSinceReferenceDate: 11), style: .date)") { bytes(Text(Date(timeIntervalSinceReferenceDate: 11), style: .date)) }
    value(#"Text(AttributedString("short"))"#) { bytes(Text(AttributedString("short"))) }
    value("Text(11.5, format: .number)") { bytes(Text(11.5, format: .number)) }
    value(#"Text(Image(systemName: "star"))"#) { bytes(Text(Image(systemName: "star"))) }
    value(#"Text(verbatim: "short").bold()"#) { bytes(Text(verbatim: "short").bold()) }
    value(#"Text(verbatim: "short").foregroundColor(.red)"#) { bytes(Text(verbatim: "short").foregroundColor(.red)) }
    value(#"Text(verbatim: "a") + Text(verbatim: "b")"#) { bytes(Text(verbatim: "a") + Text(verbatim: "b")) }
    value(#"LocalizedStringKey("sixteen bytes and more")"#) { bytes(LocalizedStringKey("sixteen bytes and more")) }
    value(#"LocalizedStringKey("short")"#) { bytes(LocalizedStringKey("short")) }
    value(#""number \(11) \("text")" as LocalizedStringKey"#) { bytes("number \(11) \("text")" as LocalizedStringKey) }
    value("LocalizedStringKey.StringInterpolation(literalCapacity: 3, interpolationCount: 5)") { bytes(LocalizedStringKey.StringInterpolation(literalCapacity: 3, interpolationCount: 5)) }
    value(#"Image(systemName: "star")"#) { bytes(Image(systemName: "star")) }
    value(#"Image("name")"#) { bytes(Image("name")) }
    value(#"Image("name", bundle: nil)"#) { bytes(Image("name", bundle: nil)) }
    value(#"Image(decorative: "name")"#) { bytes(Image(decorative: "name")) }
    value("Image(uiImage: UIImage())") { bytes(Image(uiImage: UIImage())) }
    value(#"Image(systemName: "star").resizable()"#) { bytes(Image(systemName: "star").resizable()) }
    value(#"Image(systemName: "star").renderingMode(.template)"#) { bytes(Image(systemName: "star").renderingMode(.template)) }
    value(#"Label("title", systemImage: "star")"#) { bytes(Label("title", systemImage: "star")) }
    value(#"Label("title" as String, systemImage: "star")"#) { bytes(Label("title" as String, systemImage: "star")) }
    value("Label { Numbered(number: 11) } icon: { Numbered(number: 13) }") { bytes(Label { Numbered(number: 11) } icon: { Numbered(number: 13) }) }
    value(#"Button("title") {}"#) { bytes(Button("title") {}) }
    value(#"Button("title" as String) {}"#) { bytes(Button("title" as String) {}) }
    value(#"Button("title", role: .destructive) {}"#) { bytes(Button("title", role: .destructive) {}) }
    value("Button {} label: { Numbered(number: 11) }") { bytes(Button {} label: { Numbered(number: 11) }) }
    value("Button(role: .cancel) {} label: { Numbered(number: 11) }") { bytes(Button(role: .cancel) {} label: { Numbered(number: 11) }) }
    value("Button(action: {}) { Numbered(number: 11) }") { bytes(Button(action: {}) { Numbered(number: 11) }) }
    value("Button(action: {}, label: { Numbered(number: 11) })") { bytes(Button(action: {}, label: { Numbered(number: 11) })) }
    value("ButtonRole.destructive") { bytes(ButtonRole.destructive) }
    value("ButtonRole.cancel") { bytes(ButtonRole.cancel) }
    value(#"Toggle("title", isOn: .constant(true))"#) { bytes(Toggle("title", isOn: .constant(true))) }
    value("Toggle(isOn: .constant(true)) { Numbered(number: 11) }") { bytes(Toggle(isOn: .constant(true)) { Numbered(number: 11) }) }
    value(#"TextField("title", text: .constant("x"))"#) { bytes(TextField("title", text: .constant("x"))) }
    value(#"TextField("title" as String, text: .constant("x"))"#) { bytes(TextField("title" as String, text: .constant("x"))) }
    value(#"TextField("title", text: .constant("x"), prompt: Text(verbatim: "p"))"#) { bytes(TextField("title", text: .constant("x"), prompt: Text(verbatim: "p"))) }
    value(#"TextField("title", value: .constant(11), format: .number)"#) { bytes(TextField("title", value: .constant(11), format: .number)) }
    value(#"SecureField("title", text: .constant("x"))"#) { bytes(SecureField("title", text: .constant("x"))) }
    value(#"TextEditor(text: .constant("x"))"#) { bytes(TextEditor(text: .constant("x"))) }
    value(#"Stepper("title", value: .constant(11), in: 3 ... 17)"#) { bytes(Stepper("title", value: .constant(11), in: 3 ... 17)) }
    value(#"Stepper("title") {} onDecrement: {}"#) { bytes(Stepper("title") {} onDecrement: {}) }
    value("Stepper(value: .constant(11)) { Numbered(number: 11) }") { bytes(Stepper(value: .constant(11)) { Numbered(number: 11) }) }
    value("Slider(value: .constant(11.0), in: 3 ... 17)") { bytes(Slider(value: .constant(11.0), in: 3 ... 17)) }
    value("Slider(value: .constant(11.0), in: 3 ... 17, step: 2)") { bytes(Slider(value: .constant(11.0), in: 3 ... 17, step: 2)) }
    value(#"Picker("title", selection: .constant(3)) { Numbered(number: 11) }"#) { bytes(Picker("title", selection: .constant(3)) { Numbered(number: 11) }) }
    value("Picker(selection: .constant(3)) { Numbered(number: 11) } label: { Numbered(number: 13) }") { bytes(Picker(selection: .constant(3)) { Numbered(number: 11) } label: { Numbered(number: 13) }) }
    value(#"DatePicker("title", selection: .constant(Date(timeIntervalSinceReferenceDate: 11)))"#) { bytes(DatePicker("title", selection: .constant(Date(timeIntervalSinceReferenceDate: 11)))) }
    value(#"DatePicker("title", selection: .constant(Date(timeIntervalSinceReferenceDate: 11)), displayedComponents: .date)"#) { bytes(DatePicker("title", selection: .constant(Date(timeIntervalSinceReferenceDate: 11)), displayedComponents: .date)) }
    value(#"ColorPicker("title", selection: .constant(Color.red))"#) { bytes(ColorPicker("title", selection: .constant(Color.red))) }
    value(#"Menu("title") { Numbered(number: 11) }"#) { bytes(Menu("title") { Numbered(number: 11) }) }
    value("Menu { Numbered(number: 11) } label: { Numbered(number: 13) }") { bytes(Menu { Numbered(number: 11) } label: { Numbered(number: 13) }) }
    value("EditButton()") { bytes(EditButton()) }
    value("ProgressView()") { bytes(ProgressView()) }
    value(#"ProgressView("title")"#) { bytes(ProgressView("title")) }
    value("ProgressView(value: 0.25)") { bytes(ProgressView(value: 0.25)) }
    value(#"ProgressView("title", value: 0.25, total: 11)"#) { bytes(ProgressView("title", value: 0.25, total: 11)) }
    value(#"Link("title", destination: URL(string: "https://example.com")!)"#) { bytes(Link("title", destination: URL(string: "https://example.com")!)) }
    value("Canvas { _, _ in }") { bytes(Canvas { _, _ in }) }
    value("Canvas(opaque: true, rendersAsynchronously: false) { _, _ in }") { bytes(Canvas(opaque: true, rendersAsynchronously: false) { _, _ in }) }
    value("TimelineView(.everyMinute) { _ in Numbered(number: 11) }") { bytes(TimelineView(.everyMinute) { _ in Numbered(number: 11) }) }
    value("TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 11), by: 13)) { _ in Numbered(number: 11) }") { bytes(TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 11), by: 13)) { _ in Numbered(number: 11) }) }
    value("TimelineView(.animation) { _ in Numbered(number: 11) }") { bytes(TimelineView(.animation) { _ in Numbered(number: 11) }) }
    value("AsyncImage(url: nil)") { bytes(AsyncImage(url: nil)) }
    value("AsyncImage(url: nil, scale: 3) { _ in Numbered(number: 11) }") { bytes(AsyncImage(url: nil, scale: 3) { _ in Numbered(number: 11) }) }
    value("AsyncImage(url: nil) { $0 } placeholder: { Numbered(number: 11) }") { bytes(AsyncImage(url: nil) { $0 } placeholder: { Numbered(number: 11) }) }
    value("AsyncImagePhase.empty") { bytes(AsyncImagePhase.empty) }
    value(#"Alert(title: Text(verbatim: "t"))"#) { bytes(Alert(title: Text(verbatim: "t"))) }
    value(#"Alert(title: Text(verbatim: "t"), primaryButton: .cancel(), secondaryButton: .destructive(Text(verbatim: "d")))"#) { bytes(Alert(title: Text(verbatim: "t"), primaryButton: .cancel(), secondaryButton: .destructive(Text(verbatim: "d")))) }
    value("Alert.Button.cancel()") { bytes(Alert.Button.cancel()) }
    value(#"ActionSheet(title: Text(verbatim: "t"))"#) { bytes(ActionSheet(title: Text(verbatim: "t"))) }
}

/// Colours, gradients, fonts.
@MainActor func drawingValues() {
    value("Color(red: 0.25, green: 0.5, blue: 0.75)") { bytes(Color(red: 0.25, green: 0.5, blue: 0.75)) }
    value("Color(.sRGB, red: 0.25, green: 0.5, blue: 0.75, opacity: 0.125)") { bytes(Color(.sRGB, red: 0.25, green: 0.5, blue: 0.75, opacity: 0.125)) }
    value("Color(.displayP3, white: 0.25, opacity: 0.5)") { bytes(Color(.displayP3, white: 0.25, opacity: 0.5)) }
    value("Color(white: 0.25)") { bytes(Color(white: 0.25)) }
    value("Color(hue: 0.25, saturation: 0.5, brightness: 0.75)") { bytes(Color(hue: 0.25, saturation: 0.5, brightness: 0.75)) }
    value(#"Color("name")"#) { bytes(Color("name")) }
    value("Color(UIColor.red)") { bytes(Color(UIColor.red)) }
    value("Color(uiColor: .red)") { bytes(Color(uiColor: .red)) }
    value("Color(cgColor: UIColor.red.cgColor)") { bytes(Color(cgColor: UIColor.red.cgColor)) }
    value("Color.red") { bytes(Color.red) }
    value("Color.primary") { bytes(Color.primary) }
    value("Color.accentColor") { bytes(Color.accentColor) }
    value("Color.red.opacity(0.25)") { bytes(Color.red.opacity(0.25)) }
    value("Gradient(colors: [.red, .blue])") { bytes(Gradient(colors: [.red, .blue])) }
    value("Gradient(stops: [Gradient.Stop(color: .red, location: 0.25)])") { bytes(Gradient(stops: [Gradient.Stop(color: .red, location: 0.25)])) }
    value("Gradient.Stop(color: .red, location: 0.25)") { bytes(Gradient.Stop(color: .red, location: 0.25)) }
    value("LinearGradient(colors: [.red, .blue], startPoint: .init(x: 11, y: 13), endPoint: .init(x: 17, y: 19))") { bytes(LinearGradient(colors: [.red, .blue], startPoint: .init(x: 11, y: 13), endPoint: .init(x: 17, y: 19))) }
    value("LinearGradient(gradient: Gradient(colors: [.red]), startPoint: .top, endPoint: .bottom)") { bytes(LinearGradient(gradient: Gradient(colors: [.red]), startPoint: .top, endPoint: .bottom)) }
    value("RadialGradient(colors: [.red], center: .init(x: 11, y: 13), startRadius: 17, endRadius: 19)") { bytes(RadialGradient(colors: [.red], center: .init(x: 11, y: 13), startRadius: 17, endRadius: 19)) }
    value("AngularGradient(colors: [.red], center: .init(x: 11, y: 13), startAngle: .radians(17), endAngle: .radians(19))") { bytes(AngularGradient(colors: [.red], center: .init(x: 11, y: 13), startAngle: .radians(17), endAngle: .radians(19))) }
    value("EllipticalGradient(colors: [.red], center: .init(x: 11, y: 13), startRadiusFraction: 17, endRadiusFraction: 19)") { bytes(EllipticalGradient(colors: [.red], center: .init(x: 11, y: 13), startRadiusFraction: 17, endRadiusFraction: 19)) }
    value("AnyShapeStyle(Color.red)") { bytes(AnyShapeStyle(Color.red)) }
    value("AnyShapeStyle(.tint)") { bytes(AnyShapeStyle(.tint)) }
    value("HierarchicalShapeStyle.primary") { bytes(HierarchicalShapeStyle.primary) }
    value("HierarchicalShapeStyle.secondary") { bytes(HierarchicalShapeStyle.secondary) }
    value("HierarchicalShapeStyle.tertiary") { bytes(HierarchicalShapeStyle.tertiary) }
    value("HierarchicalShapeStyle.quaternary") { bytes(HierarchicalShapeStyle.quaternary) }
    value("ForegroundStyle()") { bytes(ForegroundStyle()) }
    value("BackgroundStyle()") { bytes(BackgroundStyle()) }
    value("TintShapeStyle()") { bytes(TintShapeStyle()) }
    value("SelectionShapeStyle()") { bytes(SelectionShapeStyle()) }
    value("SeparatorShapeStyle()") { bytes(SeparatorShapeStyle()) }
    value("Material.regular") { bytes(Material.regular) }
    value("Material.thin") { bytes(Material.thin) }
    value(#"ImagePaint(image: Image(systemName: "star"), sourceRect: CGRect(x: 11, y: 13, width: 17, height: 19), scale: 23)"#) { bytes(ImagePaint(image: Image(systemName: "star"), sourceRect: CGRect(x: 11, y: 13, width: 17, height: 19), scale: 23)) }
    value("Font.body") { bytes(Font.body) }
    value("Font.system(size: 11)") { bytes(Font.system(size: 11)) }
    value("Font.system(size: 11, weight: .bold)") { bytes(Font.system(size: 11, weight: .bold)) }
    value("Font.system(size: 11, weight: .bold, design: .rounded)") { bytes(Font.system(size: 11, weight: .bold, design: .rounded)) }
    value("Font.system(.title)") { bytes(Font.system(.title)) }
    value("Font.system(.title, design: .serif)") { bytes(Font.system(.title, design: .serif)) }
    value(#"Font.custom("Name", size: 11)"#) { bytes(Font.custom("Name", size: 11)) }
    value(#"Font.custom("Name", size: 11, relativeTo: .title)"#) { bytes(Font.custom("Name", size: 11, relativeTo: .title)) }
    value("Font.body.weight(.bold)") { bytes(Font.body.weight(.bold)) }
    value("Font.body.bold()") { bytes(Font.body.bold()) }
    value("Font.body.italic()") { bytes(Font.body.italic()) }
    value("Font.body.monospacedDigit()") { bytes(Font.body.monospacedDigit()) }
    value("Font.Weight.regular") { bytes(Font.Weight.regular) }
    value("Font.Weight.bold") { bytes(Font.Weight.bold) }
    value("Font.TextStyle.body") { bytes(Font.TextStyle.body) }
    value("Font.Design.rounded") { bytes(Font.Design.rounded) }
    value("SymbolRenderingMode.hierarchical") { bytes(SymbolRenderingMode.hierarchical) }
    value("SymbolVariants.fill") { bytes(SymbolVariants.fill) }
}

/// Shapes.
@MainActor func shapeValues() {
    value("Circle()") { bytes(Circle()) }
    value("Capsule()") { bytes(Capsule()) }
    value("Capsule(style: .circular)") { bytes(Capsule(style: .circular)) }
    value("Capsule(style: .continuous)") { bytes(Capsule(style: .continuous)) }
    value("Ellipse()") { bytes(Ellipse()) }
    value("Rectangle()") { bytes(Rectangle()) }
    value("RoundedRectangle(cornerRadius: 11)") { bytes(RoundedRectangle(cornerRadius: 11)) }
    value("RoundedRectangle(cornerRadius: 11, style: .circular)") { bytes(RoundedRectangle(cornerRadius: 11, style: .circular)) }
    value("RoundedRectangle(cornerRadius: 11, style: .continuous)") { bytes(RoundedRectangle(cornerRadius: 11, style: .continuous)) }
    value("RoundedRectangle(cornerSize: CGSize(width: 11, height: 13))") { bytes(RoundedRectangle(cornerSize: CGSize(width: 11, height: 13))) }
    value("ContainerRelativeShape()") { bytes(ContainerRelativeShape()) }
    value("Path()") { bytes(Path()) }
    value("Path { $0.move(to: CGPoint(x: 11, y: 13)) }") { bytes(Path { $0.move(to: CGPoint(x: 11, y: 13)) }) }
    value("Path(CGRect(x: 11, y: 13, width: 17, height: 19))") { bytes(Path(CGRect(x: 11, y: 13, width: 17, height: 19))) }
    value("Path(ellipseIn: CGRect(x: 11, y: 13, width: 17, height: 19))") { bytes(Path(ellipseIn: CGRect(x: 11, y: 13, width: 17, height: 19))) }
    value("Path(roundedRect: CGRect(x: 11, y: 13, width: 17, height: 19), cornerRadius: 23)") { bytes(Path(roundedRect: CGRect(x: 11, y: 13, width: 17, height: 19), cornerRadius: 23)) }
    value("Path(roundedRect: CGRect(x: 11, y: 13, width: 17, height: 19), cornerSize: CGSize(width: 23, height: 29))") { bytes(Path(roundedRect: CGRect(x: 11, y: 13, width: 17, height: 19), cornerSize: CGSize(width: 23, height: 29))) }
    value("Path(CGMutablePath())") { bytes(Path(CGMutablePath())) }
    value(#"Path("11 13 m 17 19 l")"#) { bytes(Path("11 13 m 17 19 l")) }
    value("Path.Element.move(to: CGPoint(x: 11, y: 13))") { bytes(Path.Element.move(to: CGPoint(x: 11, y: 13))) }
    value("Path.Element.line(to: CGPoint(x: 11, y: 13))") { bytes(Path.Element.line(to: CGPoint(x: 11, y: 13))) }
    value("Path.Element.quadCurve(to: CGPoint(x: 11, y: 13), control: CGPoint(x: 17, y: 19))") { bytes(Path.Element.quadCurve(to: CGPoint(x: 11, y: 13), control: CGPoint(x: 17, y: 19))) }
    value("Path.Element.curve(to: CGPoint(x: 11, y: 13), control1: CGPoint(x: 17, y: 19), control2: CGPoint(x: 23, y: 29))") { bytes(Path.Element.curve(to: CGPoint(x: 11, y: 13), control1: CGPoint(x: 17, y: 19), control2: CGPoint(x: 23, y: 29))) }
    value("Path.Element.closeSubpath") { bytes(Path.Element.closeSubpath) }
    value("StrokeStyle()") { bytes(StrokeStyle()) }
    value("StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .bevel, miterLimit: 13, dash: [17, 19], dashPhase: 23)") { bytes(StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .bevel, miterLimit: 13, dash: [17, 19], dashPhase: 23)) }
    value("FillStyle()") { bytes(FillStyle()) }
    value("FillStyle(eoFill: true, antialiased: false)") { bytes(FillStyle(eoFill: true, antialiased: false)) }
    value("Circle().fill(Color.red)") { bytes(Circle().fill(Color.red)) }
    value("Circle().fill(Color.red, style: FillStyle(eoFill: true, antialiased: false))") { bytes(Circle().fill(Color.red, style: FillStyle(eoFill: true, antialiased: false))) }
    value("Circle().fill()") { bytes(Circle().fill()) }
    value("Circle().stroke()") { bytes(Circle().stroke()) }
    value("Circle().stroke(lineWidth: 11)") { bytes(Circle().stroke(lineWidth: 11)) }
    value("Circle().stroke(Color.red, lineWidth: 11)") { bytes(Circle().stroke(Color.red, lineWidth: 11)) }
    value("Circle().stroke(style: StrokeStyle(lineWidth: 11))") { bytes(Circle().stroke(style: StrokeStyle(lineWidth: 11))) }
    value("Circle().stroke(Color.red, style: StrokeStyle(lineWidth: 11))") { bytes(Circle().stroke(Color.red, style: StrokeStyle(lineWidth: 11))) }
    value("Circle().strokeBorder(Color.red, lineWidth: 11)") { bytes(Circle().strokeBorder(Color.red, lineWidth: 11)) }
    value("Circle().strokeBorder(lineWidth: 11)") { bytes(Circle().strokeBorder(lineWidth: 11)) }
    value("Circle().trim(from: 0.25, to: 0.5)") { bytes(Circle().trim(from: 0.25, to: 0.5)) }
    value("Circle().offset(x: 11, y: 13)") { bytes(Circle().offset(x: 11, y: 13)) }
    value("Circle().offset(CGSize(width: 11, height: 13))") { bytes(Circle().offset(CGSize(width: 11, height: 13))) }
    value("Circle().offset(CGPoint(x: 11, y: 13))") { bytes(Circle().offset(CGPoint(x: 11, y: 13))) }
    value("Circle().rotation(.radians(11))") { bytes(Circle().rotation(.radians(11))) }
    value("Circle().rotation(.radians(11), anchor: .init(x: 13, y: 17))") { bytes(Circle().rotation(.radians(11), anchor: .init(x: 13, y: 17))) }
    value("Circle().scale(11)") { bytes(Circle().scale(11)) }
    value("Circle().scale(x: 11, y: 13, anchor: .init(x: 17, y: 19))") { bytes(Circle().scale(x: 11, y: 13, anchor: .init(x: 17, y: 19))) }
    value("Circle().transform(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29))") { bytes(Circle().transform(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29))) }
    value("Circle().size(width: 11, height: 13)") { bytes(Circle().size(width: 11, height: 13)) }
    value("Circle().inset(by: 11)") { bytes(Circle().inset(by: 11)) }
    value("Capsule().inset(by: 11)") { bytes(Capsule().inset(by: 11)) }
    value("Rectangle().inset(by: 11)") { bytes(Rectangle().inset(by: 11)) }
    value("RoundedRectangle(cornerRadius: 11).inset(by: 13)") { bytes(RoundedRectangle(cornerRadius: 11).inset(by: 13)) }
    value("ContainerRelativeShape().inset(by: 11)") { bytes(ContainerRelativeShape().inset(by: 11)) }
}

/// Modifiers of layout.
@MainActor func modifierValues() {
    value("empty.padding()") { bytes(empty.padding()) }
    value("empty.padding(11)") { bytes(empty.padding(11)) }
    value("empty.padding(.leading, 11)") { bytes(empty.padding(.leading, 11)) }
    value("empty.padding([.top, .trailing], 11)") { bytes(empty.padding([.top, .trailing], 11)) }
    value("empty.padding(.horizontal)") { bytes(empty.padding(.horizontal)) }
    value("empty.padding(EdgeInsets(top: 11, leading: 13, bottom: 17, trailing: 19))") { bytes(empty.padding(EdgeInsets(top: 11, leading: 13, bottom: 17, trailing: 19))) }
    value("empty.frame(width: 11, height: 13)") { bytes(empty.frame(width: 11, height: 13)) }
    value("empty.frame(width: 11)") { bytes(empty.frame(width: 11)) }
    value("empty.frame(height: 13)") { bytes(empty.frame(height: 13)) }
    value("empty.frame(width: 11, height: 13, alignment: .topLeading)") { bytes(empty.frame(width: 11, height: 13, alignment: .topLeading)) }
    value("empty.frame(minWidth: 11, idealWidth: 13, maxWidth: 17, minHeight: 19, idealHeight: 23, maxHeight: 29)") { bytes(empty.frame(minWidth: 11, idealWidth: 13, maxWidth: 17, minHeight: 19, idealHeight: 23, maxHeight: 29)) }
    value("empty.frame(maxWidth: .infinity)") { bytes(empty.frame(maxWidth: .infinity)) }
    value("empty.frame(minHeight: 11, alignment: .bottomTrailing)") { bytes(empty.frame(minHeight: 11, alignment: .bottomTrailing)) }
    value("empty.fixedSize()") { bytes(empty.fixedSize()) }
    value("empty.fixedSize(horizontal: true, vertical: false)") { bytes(empty.fixedSize(horizontal: true, vertical: false)) }
    value("empty.layoutPriority(11)") { bytes(empty.layoutPriority(11)) }
    value("empty.position(x: 11, y: 13)") { bytes(empty.position(x: 11, y: 13)) }
    value("empty.position(CGPoint(x: 11, y: 13))") { bytes(empty.position(CGPoint(x: 11, y: 13))) }
    value("empty.offset(x: 11, y: 13)") { bytes(empty.offset(x: 11, y: 13)) }
    value("empty.offset(CGSize(width: 11, height: 13))") { bytes(empty.offset(CGSize(width: 11, height: 13))) }
    value("empty.aspectRatio(11, contentMode: .fit)") { bytes(empty.aspectRatio(11, contentMode: .fit)) }
    value("empty.aspectRatio(CGSize(width: 11, height: 13), contentMode: .fill)") { bytes(empty.aspectRatio(CGSize(width: 11, height: 13), contentMode: .fill)) }
    value("empty.aspectRatio(contentMode: .fit)") { bytes(empty.aspectRatio(contentMode: .fit)) }
    value("empty.scaledToFit()") { bytes(empty.scaledToFit()) }
    value("empty.scaledToFill()") { bytes(empty.scaledToFill()) }
    value("empty.edgesIgnoringSafeArea(.all)") { bytes(empty.edgesIgnoringSafeArea(.all)) }
    value("empty.ignoresSafeArea()") { bytes(empty.ignoresSafeArea()) }
    value("empty.ignoresSafeArea(.keyboard, edges: .bottom)") { bytes(empty.ignoresSafeArea(.keyboard, edges: .bottom)) }
    value("empty.alignmentGuide(.leading) { _ in 11 }") { bytes(empty.alignmentGuide(.leading) { _ in 11 }) }
    value("empty.alignmentGuide(.top) { $0.height }") { bytes(empty.alignmentGuide(.top) { $0.height }) }
    value("empty.background(Numbered(number: 11))") { bytes(empty.background(Numbered(number: 11))) }
    value("empty.background(Numbered(number: 11), alignment: .topLeading)") { bytes(empty.background(Numbered(number: 11), alignment: .topLeading)) }
    value("empty.background { Numbered(number: 11) }") { bytes(empty.background { Numbered(number: 11) }) }
    value("empty.background(alignment: .topLeading) { Numbered(number: 11) }") { bytes(empty.background(alignment: .topLeading) { Numbered(number: 11) }) }
    value("empty.background(Color.red)") { bytes(empty.background(Color.red)) }
    value("empty.background(.red)") { bytes(empty.background(.red)) }
    value("empty.background(.red, ignoresSafeAreaEdges: .top)") { bytes(empty.background(.red, ignoresSafeAreaEdges: .top)) }
    value("empty.background(.red, in: Circle())") { bytes(empty.background(.red, in: Circle())) }
    value("empty.background(.red, in: Circle(), fillStyle: FillStyle(eoFill: true))") { bytes(empty.background(.red, in: Circle(), fillStyle: FillStyle(eoFill: true))) }
    value("empty.background(in: Circle())") { bytes(empty.background(in: Circle())) }
    value("empty.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))") { bytes(empty.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))) }
    value("empty.overlay(Numbered(number: 11))") { bytes(empty.overlay(Numbered(number: 11))) }
    value("empty.overlay(Numbered(number: 11), alignment: .topLeading)") { bytes(empty.overlay(Numbered(number: 11), alignment: .topLeading)) }
    value("empty.overlay(alignment: .topLeading) { Numbered(number: 11) }") { bytes(empty.overlay(alignment: .topLeading) { Numbered(number: 11) }) }
    value("empty.overlay(.red)") { bytes(empty.overlay(.red)) }
    value("empty.overlay(.red, in: Circle())") { bytes(empty.overlay(.red, in: Circle())) }
    value("empty.border(Color.red)") { bytes(empty.border(Color.red)) }
    value("empty.border(Color.red, width: 11)") { bytes(empty.border(Color.red, width: 11)) }
    value("empty.safeAreaInset(edge: .bottom) { Numbered(number: 11) }") { bytes(empty.safeAreaInset(edge: .bottom) { Numbered(number: 11) }) }
    value("empty.safeAreaInset(edge: .top, alignment: .leading, spacing: 11) { Numbered(number: 11) }") { bytes(empty.safeAreaInset(edge: .top, alignment: .leading, spacing: 11) { Numbered(number: 11) }) }
    value("empty.zIndex(11)") { bytes(empty.zIndex(11)) }
    value(#"empty.coordinateSpace(name: "space")"#) { bytes(empty.coordinateSpace(name: "space")) }
    value("empty.listRowInsets(EdgeInsets(top: 11, leading: 13, bottom: 17, trailing: 19))") { bytes(empty.listRowInsets(EdgeInsets(top: 11, leading: 13, bottom: 17, trailing: 19))) }
    value("empty.listRowBackground(Numbered(number: 11))") { bytes(empty.listRowBackground(Numbered(number: 11))) }
    value("empty.listRowSeparator(.hidden)") { bytes(empty.listRowSeparator(.hidden)) }
    value("empty.tabItem { Numbered(number: 11) }") { bytes(empty.tabItem { Numbered(number: 11) }) }
    value(#"empty.navigationTitle("title")"#) { bytes(empty.navigationTitle("title")) }
    value("empty.navigationBarHidden(true)") { bytes(empty.navigationBarHidden(true)) }
    value("empty.toolbar { ToolbarItem { Numbered(number: 11) } }") { bytes(empty.toolbar { ToolbarItem { Numbered(number: 11) } }) }
    value("empty.sheet(isPresented: .constant(true)) { Numbered(number: 11) }") { bytes(empty.sheet(isPresented: .constant(true)) { Numbered(number: 11) }) }
    value(#"empty.alert("title", isPresented: .constant(true)) { Numbered(number: 11) }"#) { bytes(empty.alert("title", isPresented: .constant(true)) { Numbered(number: 11) }) }
}

/// Modifiers of the environment, preferences and actions.
@MainActor func environmentValues() {
    value(#"empty.environment(\.number, 11)"#) { bytes(empty.environment(\.number, 11)) }
    value(#"empty.environment(\.isEnabled, false)"#) { bytes(empty.environment(\.isEnabled, false)) }
    value(#"empty.environment(\.font, .body)"#) { bytes(empty.environment(\.font, .body)) }
    value("empty.environmentObject(Model())") { bytes(empty.environmentObject(Model())) }
    value(#"empty.transformEnvironment(\.number) { $0 += 1 }"#) { bytes(empty.transformEnvironment(\.number) { $0 += 1 }) }
    value("empty.font(.body)") { bytes(empty.font(.body)) }
    value("empty.font(nil)") { bytes(empty.font(nil)) }
    value("empty.lineLimit(11)") { bytes(empty.lineLimit(11)) }
    value("empty.lineLimit(nil)") { bytes(empty.lineLimit(nil)) }
    value("empty.lineSpacing(11)") { bytes(empty.lineSpacing(11)) }
    value("empty.multilineTextAlignment(.center)") { bytes(empty.multilineTextAlignment(.center)) }
    value("empty.truncationMode(.middle)") { bytes(empty.truncationMode(.middle)) }
    value("empty.minimumScaleFactor(0.25)") { bytes(empty.minimumScaleFactor(0.25)) }
    value("empty.allowsTightening(true)") { bytes(empty.allowsTightening(true)) }
    value("empty.foregroundColor(.red)") { bytes(empty.foregroundColor(.red)) }
    value("empty.foregroundStyle(.red)") { bytes(empty.foregroundStyle(.red)) }
    value("empty.foregroundStyle(Color.red, Color.blue)") { bytes(empty.foregroundStyle(Color.red, Color.blue)) }
    value("empty.foregroundStyle(Color.red, Color.blue, Color.green)") { bytes(empty.foregroundStyle(Color.red, Color.blue, Color.green)) }
    value("empty.accentColor(.red)") { bytes(empty.accentColor(.red)) }
    value("empty.tint(.red)") { bytes(empty.tint(.red)) }
    value("empty.disabled(true)") { bytes(empty.disabled(true)) }
    value("empty.labelsHidden()") { bytes(empty.labelsHidden()) }
    value("empty.imageScale(.large)") { bytes(empty.imageScale(.large)) }
    value("empty.textCase(.uppercase)") { bytes(empty.textCase(.uppercase)) }
    value("empty.redacted(reason: .placeholder)") { bytes(empty.redacted(reason: .placeholder)) }
    value("empty.unredacted()") { bytes(empty.unredacted()) }
    value("empty.controlSize(.small)") { bytes(empty.controlSize(.small)) }
    value("empty.buttonStyle(Halo())") { bytes(empty.buttonStyle(Halo())) }
    value("empty.buttonStyle(.plain)") { bytes(empty.buttonStyle(.plain)) }
    value("empty.listStyle(.plain)") { bytes(empty.listStyle(.plain)) }
    value("empty.pickerStyle(.segmented)") { bytes(empty.pickerStyle(.segmented)) }
    value("empty.textFieldStyle(.roundedBorder)") { bytes(empty.textFieldStyle(.roundedBorder)) }
    value("empty.toggleStyle(.switch)") { bytes(empty.toggleStyle(.switch)) }
    value("empty.labelStyle(.iconOnly)") { bytes(empty.labelStyle(.iconOnly)) }
    value("empty.progressViewStyle(.circular)") { bytes(empty.progressViewStyle(.circular)) }
    value("empty.keyboardType(.emailAddress)") { bytes(empty.keyboardType(.emailAddress)) }
    value("empty.textContentType(.password)") { bytes(empty.textContentType(.password)) }
    value("empty.submitLabel(.done)") { bytes(empty.submitLabel(.done)) }
    value("empty.preferredColorScheme(.dark)") { bytes(empty.preferredColorScheme(.dark)) }
    value("empty.colorScheme(.dark)") { bytes(empty.colorScheme(.dark)) }
    value("empty.statusBar(hidden: true)") { bytes(empty.statusBar(hidden: true)) }
    value("empty.preference(key: Width.self, value: 11)") { bytes(empty.preference(key: Width.self, value: 11)) }
    value("empty.transformPreference(Width.self) { $0 += 1 }") { bytes(empty.transformPreference(Width.self) { $0 += 1 }) }
    value("empty.onPreferenceChange(Width.self) { _ in }") { bytes(empty.onPreferenceChange(Width.self) { _ in }) }
    value("empty.anchorPreference(key: Bounds.self, value: .bounds) { $0 }") { bytes(empty.anchorPreference(key: Bounds.self, value: .bounds) { $0 }) }
    value("empty.overlayPreferenceValue(Width.self) { Spacing(length: $0) }") { bytes(empty.overlayPreferenceValue(Width.self) { Spacing(length: $0) }) }
    value("empty.backgroundPreferenceValue(Width.self) { Spacing(length: $0) }") { bytes(empty.backgroundPreferenceValue(Width.self) { Spacing(length: $0) }) }
    value("empty.onAppear {}") { bytes(empty.onAppear {}) }
    value("empty.onDisappear {}") { bytes(empty.onDisappear {}) }
    value("empty.onAppear(perform: nil)") { bytes(empty.onAppear(perform: nil)) }
    value("empty.onChange(of: 11) { _ in }") { bytes(empty.onChange(of: 11) { _ in }) }
    value("empty.onReceive(Just(11)) { _ in }") { bytes(empty.onReceive(Just(11)) { _ in }) }
    value("empty.onSubmit {}") { bytes(empty.onSubmit {}) }
    value("empty.onOpenURL { _ in }") { bytes(empty.onOpenURL { _ in }) }
    value("empty.onHover { _ in }") { bytes(empty.onHover { _ in }) }
    value("empty.task {}") { bytes(empty.task {}) }
    value("empty.task(id: 11) {}") { bytes(empty.task(id: 11) {}) }
    value("empty.task(priority: .background) {}") { bytes(empty.task(priority: .background) {}) }
    value("empty.refreshable {}") { bytes(empty.refreshable {}) }
    value("empty.focused(FocusState<Bool>().projectedValue)") { bytes(empty.focused(FocusState<Bool>().projectedValue)) }
    value(#"empty.accessibilityLabel("label")"#) { bytes(empty.accessibilityLabel("label")) }
    value("empty.accessibilityHidden(true)") { bytes(empty.accessibilityHidden(true)) }
    value("empty.accessibilityElement()") { bytes(empty.accessibilityElement()) }
    value("empty.swipeActions { Numbered(number: 11) }") { bytes(empty.swipeActions { Numbered(number: 11) }) }
    value("empty.contextMenu { Numbered(number: 11) }") { bytes(empty.contextMenu { Numbered(number: 11) }) }
}

/// Effects, clips, animations.
@MainActor func effectValues() {
    value("empty.opacity(0.25)") { bytes(empty.opacity(0.25)) }
    value("empty.hidden()") { bytes(empty.hidden()) }
    value("empty.scaleEffect(11)") { bytes(empty.scaleEffect(11)) }
    value("empty.scaleEffect(x: 11, y: 13)") { bytes(empty.scaleEffect(x: 11, y: 13)) }
    value("empty.scaleEffect(11, anchor: .init(x: 13, y: 17))") { bytes(empty.scaleEffect(11, anchor: .init(x: 13, y: 17))) }
    value("empty.scaleEffect(CGSize(width: 11, height: 13), anchor: .init(x: 17, y: 19))") { bytes(empty.scaleEffect(CGSize(width: 11, height: 13), anchor: .init(x: 17, y: 19))) }
    value("empty.rotationEffect(.radians(11))") { bytes(empty.rotationEffect(.radians(11))) }
    value("empty.rotationEffect(.radians(11), anchor: .init(x: 13, y: 17))") { bytes(empty.rotationEffect(.radians(11), anchor: .init(x: 13, y: 17))) }
    value("empty.rotation3DEffect(.radians(11), axis: (x: 13, y: 17, z: 19))") { bytes(empty.rotation3DEffect(.radians(11), axis: (x: 13, y: 17, z: 19))) }
    value("empty.rotation3DEffect(.radians(11), axis: (x: 13, y: 17, z: 19), anchor: .init(x: 23, y: 29), anchorZ: 31, perspective: 37)") { bytes(empty.rotation3DEffect(.radians(11), axis: (x: 13, y: 17, z: 19), anchor: .init(x: 23, y: 29), anchorZ: 31, perspective: 37)) }
    value("empty.transformEffect(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29))") { bytes(empty.transformEffect(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29))) }
    value("empty.projectionEffect(ProjectionTransform(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29)))") { bytes(empty.projectionEffect(ProjectionTransform(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29)))) }
    value("empty.shadow(radius: 11)") { bytes(empty.shadow(radius: 11)) }
    value("empty.shadow(color: .red, radius: 11, x: 13, y: 17)") { bytes(empty.shadow(color: .red, radius: 11, x: 13, y: 17)) }
    value("empty.blur(radius: 11)") { bytes(empty.blur(radius: 11)) }
    value("empty.blur(radius: 11, opaque: true)") { bytes(empty.blur(radius: 11, opaque: true)) }
    value("empty.saturation(0.25)") { bytes(empty.saturation(0.25)) }
    value("empty.brightness(0.25)") { bytes(empty.brightness(0.25)) }
    value("empty.contrast(0.25)") { bytes(empty.contrast(0.25)) }
    value("empty.grayscale(0.25)") { bytes(empty.grayscale(0.25)) }
    value("empty.hueRotation(.radians(11))") { bytes(empty.hueRotation(.radians(11))) }
    value("empty.colorInvert()") { bytes(empty.colorInvert()) }
    value("empty.colorMultiply(.red)") { bytes(empty.colorMultiply(.red)) }
    value("empty.luminanceToAlpha()") { bytes(empty.luminanceToAlpha()) }
    value("empty.blendMode(.multiply)") { bytes(empty.blendMode(.multiply)) }
    value("empty.compositingGroup()") { bytes(empty.compositingGroup()) }
    value("empty.drawingGroup()") { bytes(empty.drawingGroup()) }
    value("empty.clipped()") { bytes(empty.clipped()) }
    value("empty.clipped(antialiased: false)") { bytes(empty.clipped(antialiased: false)) }
    value("empty.cornerRadius(11)") { bytes(empty.cornerRadius(11)) }
    value("empty.cornerRadius(11, antialiased: false)") { bytes(empty.cornerRadius(11, antialiased: false)) }
    value("empty.clipShape(Circle())") { bytes(empty.clipShape(Circle())) }
    value("empty.clipShape(RoundedRectangle(cornerRadius: 11))") { bytes(empty.clipShape(RoundedRectangle(cornerRadius: 11))) }
    value("empty.clipShape(Circle(), style: FillStyle(eoFill: true))") { bytes(empty.clipShape(Circle(), style: FillStyle(eoFill: true))) }
    value("empty.mask(Numbered(number: 11))") { bytes(empty.mask(Numbered(number: 11))) }
    value("empty.mask { Numbered(number: 11) }") { bytes(empty.mask { Numbered(number: 11) }) }
    value("empty.mask(alignment: .topLeading) { Numbered(number: 11) }") { bytes(empty.mask(alignment: .topLeading) { Numbered(number: 11) }) }
    value("empty.contentShape(Rectangle())") { bytes(empty.contentShape(Rectangle())) }
    value("empty.contentShape(Rectangle(), eoFill: true)") { bytes(empty.contentShape(Rectangle(), eoFill: true)) }
    value("empty.contentShape(.interaction, Rectangle())") { bytes(empty.contentShape(.interaction, Rectangle())) }
    value("empty.contentShape(.interaction, RoundedRectangle(cornerRadius: 11), eoFill: true)") { bytes(empty.contentShape(.interaction, RoundedRectangle(cornerRadius: 11), eoFill: true)) }
    value("empty.allowsHitTesting(false)") { bytes(empty.allowsHitTesting(false)) }
    value("empty.animation(.default, value: 11)") { bytes(empty.animation(.default, value: 11)) }
    value("empty.animation(nil, value: UInt8(0xA1))") { bytes(empty.animation(nil, value: UInt8(0xA1))) }
    value("empty.transaction { $0.animation = nil }") { bytes(empty.transaction { $0.animation = nil }) }
    value("empty.transition(.opacity)") { bytes(empty.transition(.opacity)) }
    value("empty.matchedGeometryEffect(id: 11, in: Namespace().wrappedValue)") { bytes(empty.matchedGeometryEffect(id: 11, in: Namespace().wrappedValue)) }
    value("Animation.default") { bytes(Animation.default) }
    value("Animation.linear") { bytes(Animation.linear) }
    value("Animation.linear(duration: 11)") { bytes(Animation.linear(duration: 11)) }
    value("Animation.easeInOut(duration: 11)") { bytes(Animation.easeInOut(duration: 11)) }
    value("Animation.spring()") { bytes(Animation.spring()) }
    value("Animation.spring(response: 11, dampingFraction: 13, blendDuration: 17)") { bytes(Animation.spring(response: 11, dampingFraction: 13, blendDuration: 17)) }
    value("Animation.interactiveSpring()") { bytes(Animation.interactiveSpring()) }
    value("Animation.timingCurve(11, 13, 17, 19, duration: 23)") { bytes(Animation.timingCurve(11, 13, 17, 19, duration: 23)) }
    value("Animation.default.delay(11)") { bytes(Animation.default.delay(11)) }
    value("Animation.default.speed(11)") { bytes(Animation.default.speed(11)) }
    value("Animation.default.repeatCount(11, autoreverses: true)") { bytes(Animation.default.repeatCount(11, autoreverses: true)) }
    value("Animation.default.repeatForever(autoreverses: false)") { bytes(Animation.default.repeatForever(autoreverses: false)) }
    value("AnyTransition.opacity") { bytes(AnyTransition.opacity) }
    value("AnyTransition.move(edge: .leading)") { bytes(AnyTransition.move(edge: .leading)) }
    value("AnyTransition.scale(scale: 11)") { bytes(AnyTransition.scale(scale: 11)) }
    value("AnyTransition.opacity.combined(with: .slide)") { bytes(AnyTransition.opacity.combined(with: .slide)) }
    value("AnyTransition.modifier(active: Emphasis(), identity: Emphasis())") { bytes(AnyTransition.modifier(active: Emphasis(), identity: Emphasis())) }
    value("Transaction()") { bytes(Transaction()) }
    value("Transaction(animation: .default)") { bytes(Transaction(animation: .default)) }
}

/// Small values.
@MainActor func smallValues() {
    value("EdgeInsets()") { bytes(EdgeInsets()) }
    value("EdgeInsets(top: 11, leading: 13, bottom: 17, trailing: 19)") { bytes(EdgeInsets(top: 11, leading: 13, bottom: 17, trailing: 19)) }
    value("Edge.top") { bytes(Edge.top) }
    value("Edge.leading") { bytes(Edge.leading) }
    value("Edge.bottom") { bytes(Edge.bottom) }
    value("Edge.trailing") { bytes(Edge.trailing) }
    value("Edge.Set.top") { bytes(Edge.Set.top) }
    value("Edge.Set.all") { bytes(Edge.Set.all) }
    value("Edge.Set.horizontal") { bytes(Edge.Set.horizontal) }
    value("HorizontalEdge.leading") { bytes(HorizontalEdge.leading) }
    value("VerticalEdge.bottom") { bytes(VerticalEdge.bottom) }
    value("Axis.horizontal") { bytes(Axis.horizontal) }
    value("Axis.vertical") { bytes(Axis.vertical) }
    value("Axis.Set.vertical") { bytes(Axis.Set.vertical) }
    value("Alignment(horizontal: .leading, vertical: .top)") { bytes(Alignment(horizontal: .leading, vertical: .top)) }
    value("Alignment.center") { bytes(Alignment.center) }
    value("HorizontalAlignment.center") { bytes(HorizontalAlignment.center) }
    value("VerticalAlignment.firstTextBaseline") { bytes(VerticalAlignment.firstTextBaseline) }
    value("UnitPoint(x: 11, y: 13)") { bytes(UnitPoint(x: 11, y: 13)) }
    value("UnitPoint.center") { bytes(UnitPoint.center) }
    value("Angle(radians: 11)") { bytes(Angle(radians: 11)) }
    value("Angle(degrees: 180)") { bytes(Angle(degrees: 180)) }
    value("Angle.radians(11)") { bytes(Angle.radians(11)) }
    value("Angle()") { bytes(Angle()) }
    value("ProjectionTransform()") { bytes(ProjectionTransform()) }
    value("ProjectionTransform(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29))") { bytes(ProjectionTransform(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29))) }
    value("AnimatablePair(11.0, 13.0)") { bytes(AnimatablePair(11.0, 13.0)) }
    value("AnimatablePair(CGFloat(11), AnimatablePair(CGFloat(13), CGFloat(17)))") { bytes(AnimatablePair(CGFloat(11), AnimatablePair(CGFloat(13), CGFloat(17)))) }
    value("EmptyAnimatableData()") { bytes(EmptyAnimatableData()) }
    value("CoordinateSpace.global") { bytes(CoordinateSpace.global) }
    value("CoordinateSpace.local") { bytes(CoordinateSpace.local) }
    value(#"CoordinateSpace.named("space")"#) { bytes(CoordinateSpace.named("space")) }
    value("SafeAreaRegions.all") { bytes(SafeAreaRegions.all) }
    value("SafeAreaRegions.keyboard") { bytes(SafeAreaRegions.keyboard) }
    value("ContentMode.fit") { bytes(ContentMode.fit) }
    value("ContentMode.fill") { bytes(ContentMode.fill) }
    value("TextAlignment.center") { bytes(TextAlignment.center) }
    value("LayoutDirection.rightToLeft") { bytes(LayoutDirection.rightToLeft) }
    value("ColorScheme.light") { bytes(ColorScheme.light) }
    value("ColorScheme.dark") { bytes(ColorScheme.dark) }
    value("Visibility.hidden") { bytes(Visibility.hidden) }
    value("ControlSize.regular") { bytes(ControlSize.regular) }
    value("UserInterfaceSizeClass.compact") { bytes(UserInterfaceSizeClass.compact) }
    value("UserInterfaceSizeClass.regular") { bytes(UserInterfaceSizeClass.regular) }
    value("DynamicTypeSize.large") { bytes(DynamicTypeSize.large) }
    value("Image.Scale.large") { bytes(Image.Scale.large) }
    value("Image.ResizingMode.tile") { bytes(Image.ResizingMode.tile) }
    value("Text.Case.uppercase") { bytes(Text.Case.uppercase) }
    value("Text.TruncationMode.middle") { bytes(Text.TruncationMode.middle) }
    value("RoundedCornerStyle.circular") { bytes(RoundedCornerStyle.circular) }
    value("RoundedCornerStyle.continuous") { bytes(RoundedCornerStyle.continuous) }
    value("BlendMode.multiply") { bytes(BlendMode.multiply) }
    value("Color.RGBColorSpace.sRGB") { bytes(Color.RGBColorSpace.sRGB) }
    value("Color.RGBColorSpace.displayP3") { bytes(Color.RGBColorSpace.displayP3) }
    value("ScenePhase.active") { bytes(ScenePhase.active) }
    value("EventModifiers.command") { bytes(EventModifiers.command) }
    value(#"KeyEquivalent("k")"#) { bytes(KeyEquivalent("k")) }
    value("KeyEquivalent.escape") { bytes(KeyEquivalent.escape) }
    value(#"KeyboardShortcut("k", modifiers: [.command, .shift])"#) { bytes(KeyboardShortcut("k", modifiers: [.command, .shift])) }
    value("KeyboardShortcut.defaultAction") { bytes(KeyboardShortcut.defaultAction) }
    value("AccessibilityTraits.isButton") { bytes(AccessibilityTraits.isButton) }
    value("AccessibilityActionKind.default") { bytes(AccessibilityActionKind.default) }
    value("AccessibilityChildBehavior.combine") { bytes(AccessibilityChildBehavior.combine) }
    value("PinnedScrollableViews.sectionHeaders") { bytes(PinnedScrollableViews.sectionHeaders) }
    value("GestureMask.all") { bytes(GestureMask.all) }
    value("SubmitTriggers.text") { bytes(SubmitTriggers.text) }
    value("SubmitLabel.done") { bytes(SubmitLabel.done) }
    value("SearchFieldPlacement.automatic") { bytes(SearchFieldPlacement.automatic) }
    value("ToolbarItemPlacement.primaryAction") { bytes(ToolbarItemPlacement.primaryAction) }
    value("NavigationBarItem.TitleDisplayMode.inline") { bytes(NavigationBarItem.TitleDisplayMode.inline) }
    value("RedactionReasons.placeholder") { bytes(RedactionReasons.placeholder) }
    value("TextInputAutocapitalization.never") { bytes(TextInputAutocapitalization.never) }
    value("PopoverAttachmentAnchor.rect(.bounds)") { bytes(PopoverAttachmentAnchor.rect(.bounds)) }
    value("PopoverAttachmentAnchor.point(.init(x: 11, y: 13))") { bytes(PopoverAttachmentAnchor.point(.init(x: 11, y: 13))) }
    value("EnvironmentValues()") { bytes(EnvironmentValues()) }
    value("Anchor<CGRect>.Source.rect(CGRect(x: 11, y: 13, width: 17, height: 19))") { bytes(Anchor<CGRect>.Source.rect(CGRect(x: 11, y: 13, width: 17, height: 19))) }
    value("PlainButtonStyle()") { bytes(PlainButtonStyle()) }
    value("BorderedProminentButtonStyle()") { bytes(BorderedProminentButtonStyle()) }
    value("SwitchToggleStyle()") { bytes(SwitchToggleStyle()) }
    value("SwitchToggleStyle(tint: .red)") { bytes(SwitchToggleStyle(tint: .red)) }
    value("CircularProgressViewStyle()") { bytes(CircularProgressViewStyle()) }
    value("PageTabViewStyle(indexDisplayMode: .never)") { bytes(PageTabViewStyle(indexDisplayMode: .never)) }
    value("ToolbarItem { Numbered(number: 11) }") { bytes(ToolbarItem { Numbered(number: 11) }) }
    value("ToolbarItem(placement: .primaryAction) { Numbered(number: 11) }") { bytes(ToolbarItem(placement: .primaryAction) { Numbered(number: 11) }) }
    value("ToolbarItemGroup(placement: .bottomBar) { Numbered(number: 11) }") { bytes(ToolbarItemGroup(placement: .bottomBar) { Numbered(number: 11) }) }
    value("WindowGroup { Numbered(number: 11) }") { bytes(WindowGroup { Numbered(number: 11) }) }
    value("CommandGroup(replacing: .newItem) { Numbered(number: 11) }") { bytes(CommandGroup(replacing: .newItem) { Numbered(number: 11) }) }
}

/// Gestures.
@MainActor func gestureValues() {
    value("TapGesture()") { bytes(TapGesture()) }
    value("TapGesture(count: 11)") { bytes(TapGesture(count: 11)) }
    value("LongPressGesture()") { bytes(LongPressGesture()) }
    value("LongPressGesture(minimumDuration: 11, maximumDistance: 13)") { bytes(LongPressGesture(minimumDuration: 11, maximumDistance: 13)) }
    value("DragGesture()") { bytes(DragGesture()) }
    value("DragGesture(minimumDistance: 11, coordinateSpace: .global)") { bytes(DragGesture(minimumDistance: 11, coordinateSpace: .global)) }
    value(#"DragGesture(minimumDistance: 11, coordinateSpace: .named("space"))"#) { bytes(DragGesture(minimumDistance: 11, coordinateSpace: .named("space"))) }
    value("MagnificationGesture(minimumScaleDelta: 11)") { bytes(MagnificationGesture(minimumScaleDelta: 11)) }
    value("RotationGesture(minimumAngleDelta: .radians(11))") { bytes(RotationGesture(minimumAngleDelta: .radians(11))) }
    value("TapGesture().onEnded { _ in }") { bytes(TapGesture().onEnded { _ in }) }
    value("DragGesture().onChanged { _ in }") { bytes(DragGesture().onChanged { _ in }) }
    value("DragGesture().onChanged { _ in }.onEnded { _ in }") { bytes(DragGesture().onChanged { _ in }.onEnded { _ in }) }
    value("DragGesture().map { _ in 11 }") { bytes(DragGesture().map { _ in 11 }) }
    value("DragGesture().updating(GestureState(wrappedValue: false)) { _, _, _ in }") { bytes(DragGesture().updating(GestureState(wrappedValue: false)) { _, _, _ in }) }
    value("TapGesture(count: 11).sequenced(before: TapGesture(count: 13))") { bytes(TapGesture(count: 11).sequenced(before: TapGesture(count: 13))) }
    value("TapGesture(count: 11).simultaneously(with: TapGesture(count: 13))") { bytes(TapGesture(count: 11).simultaneously(with: TapGesture(count: 13))) }
    value("TapGesture(count: 11).exclusively(before: TapGesture(count: 13))") { bytes(TapGesture(count: 11).exclusively(before: TapGesture(count: 13))) }
    value("AnyGesture(TapGesture())") { bytes(AnyGesture(TapGesture())) }
    value("empty.gesture(TapGesture(count: 11))") { bytes(empty.gesture(TapGesture(count: 11))) }
    value("empty.gesture(TapGesture(count: 11), including: .subviews)") { bytes(empty.gesture(TapGesture(count: 11), including: .subviews)) }
    value("empty.simultaneousGesture(TapGesture(count: 11))") { bytes(empty.simultaneousGesture(TapGesture(count: 11))) }
    value("empty.highPriorityGesture(TapGesture(count: 11))") { bytes(empty.highPriorityGesture(TapGesture(count: 11))) }
    value("empty.onTapGesture {}") { bytes(empty.onTapGesture {}) }
    value("empty.onTapGesture(count: 11) {}") { bytes(empty.onTapGesture(count: 11) {}) }
    value("empty.onLongPressGesture {}") { bytes(empty.onLongPressGesture {}) }
}

/// Values of Combine, Foundation and CoreGraphics that apps' code lays out.
@MainActor func frameworkValues() {
    value("Just(11.0)") { bytes(Just(11.0)) }
    value("Empty<Int, Never>()") { bytes(Empty<Int, Never>()) }
    value("Empty<Int, Never>(completeImmediately: false)") { bytes(Empty<Int, Never>(completeImmediately: false)) }
    value("Fail<Int, Failed>(error: Failed())") { bytes(Fail<Int, Failed>(error: Failed())) }
    value("Published(wrappedValue: 11.0)") { bytes(Published(wrappedValue: 11.0)) }
    value("Published(initialValue: UInt8(0xA1))") { bytes(Published(initialValue: UInt8(0xA1))) }
    value("Model().$count") { bytes(Model().$count) }
    value("Just(11).map { $0 + 1 }") { bytes(Just(11).map { $0 + 1 }) }
    value("Just(11).eraseToAnyPublisher()") { bytes(Just(11).eraseToAnyPublisher()) }
    value("Just(11).receive(on: DispatchQueue.main)") { bytes(Just(11).receive(on: DispatchQueue.main)) }
    value("PassthroughSubject<Int, Never>().debounce(for: .seconds(11), scheduler: DispatchQueue.main)") { bytes(PassthroughSubject<Int, Never>().debounce(for: .seconds(11), scheduler: DispatchQueue.main)) }
    value("PassthroughSubject<Int, Never>().removeDuplicates()") { bytes(PassthroughSubject<Int, Never>().removeDuplicates()) }
    value("PassthroughSubject<Int, Never>().filter { $0 > 0 }") { bytes(PassthroughSubject<Int, Never>().filter { $0 > 0 }) }
    value("PassthroughSubject<Int, Never>().compactMap { $0 }") { bytes(PassthroughSubject<Int, Never>().compactMap { $0 }) }
    value("PassthroughSubject<Int, Never>().combineLatest(Just(11))") { bytes(PassthroughSubject<Int, Never>().combineLatest(Just(11))) }
    value("PassthroughSubject<Int, Never>().merge(with: Just(11))") { bytes(PassthroughSubject<Int, Never>().merge(with: Just(11))) }
    value("PassthroughSubject<Int, Never>().dropFirst(11)") { bytes(PassthroughSubject<Int, Never>().dropFirst(11)) }
    value("PassthroughSubject<Int, Never>().replaceError(with: 11)") { bytes(PassthroughSubject<Int, Never>().replaceError(with: 11)) }
    value(#"NotificationCenter.default.publisher(for: Notification.Name("x"))"#) { bytes(NotificationCenter.default.publisher(for: Notification.Name("x"))) }
    value(#"URLSession.shared.dataTaskPublisher(for: URL(string: "https://example.com")!)"#) { bytes(URLSession.shared.dataTaskPublisher(for: URL(string: "https://example.com")!)) }
    value("Timer.publish(every: 11, on: .main, in: .common)") { bytes(Timer.publish(every: 11, on: .main, in: .common)) }
    value("Subscribers.Demand.unlimited") { bytes(Subscribers.Demand.unlimited) }
    value("Subscribers.Demand.max(11)") { bytes(Subscribers.Demand.max(11)) }
    value("Subscribers.Completion<Never>.finished") { bytes(Subscribers.Completion<Never>.finished) }
    value("Subscribers.Completion<Failed>.failure(Failed())") { bytes(Subscribers.Completion<Failed>.failure(Failed())) }
    value("DispatchQueue.SchedulerTimeType.Stride.seconds(11)") { bytes(DispatchQueue.SchedulerTimeType.Stride.seconds(11)) }
    value("Date(timeIntervalSinceReferenceDate: 11)") { bytes(Date(timeIntervalSinceReferenceDate: 11)) }
    value("DateInterval(start: Date(timeIntervalSinceReferenceDate: 11), duration: 13)") { bytes(DateInterval(start: Date(timeIntervalSinceReferenceDate: 11), duration: 13)) }
    value("UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))") { bytes(UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16))) }
    value("Data()") { bytes(Data()) }
    value("Data([1, 2, 3])") { bytes(Data([1, 2, 3])) }
    value("Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14])") { bytes(Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14])) }
    value("Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15])") { bytes(Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15])) }
    value("Data(repeating: 1, count: 200)") { bytes(Data(repeating: 1, count: 200)) }
    value("IndexPath()") { bytes(IndexPath()) }
    value("IndexPath(index: 11)") { bytes(IndexPath(index: 11)) }
    value("IndexPath(row: 11, section: 13)") { bytes(IndexPath(row: 11, section: 13)) }
    value("IndexPath(indexes: [11, 13, 17])") { bytes(IndexPath(indexes: [11, 13, 17])) }
    value("IndexSet(integer: 11)") { bytes(IndexSet(integer: 11)) }
    value("Decimal(11)") { bytes(Decimal(11)) }
    value("Measurement(value: 11, unit: UnitLength.meters)") { bytes(Measurement(value: 11, unit: UnitLength.meters)) }
    value("AffineTransform(m11: 11, m12: 13, m21: 17, m22: 19, tX: 23, tY: 29)") { bytes(AffineTransform(m11: 11, m12: 13, m21: 17, m22: 19, tX: 23, tY: 29)) }
    value("CGFloat(11)") { bytes(CGFloat(11)) }
    value("CGPoint(x: 11, y: 13)") { bytes(CGPoint(x: 11, y: 13)) }
    value("CGRect(x: 11, y: 13, width: 17, height: 19)") { bytes(CGRect(x: 11, y: 13, width: 17, height: 19)) }
    value("CGVector(dx: 11, dy: 13)") { bytes(CGVector(dx: 11, dy: 13)) }
    value("CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29)") { bytes(CGAffineTransform(a: 11, b: 13, c: 17, d: 19, tx: 23, ty: 29)) }
    value("NSDirectionalEdgeInsets(top: 11, leading: 13, bottom: 17, trailing: 19)") { bytes(NSDirectionalEdgeInsets(top: 11, leading: 13, bottom: 17, trailing: 19)) }
    value("DispatchTimeInterval.seconds(11)") { bytes(DispatchTimeInterval.seconds(11)) }
    value("DispatchTimeInterval.milliseconds(11)") { bytes(DispatchTimeInterval.milliseconds(11)) }
    value("DispatchTimeInterval.never") { bytes(DispatchTimeInterval.never) }
    value("DispatchQoS.userInitiated") { bytes(DispatchQoS.userInitiated) }
    value("DispatchQoS.QoSClass.background") { bytes(DispatchQoS.QoSClass.background) }
    value(#"Notification(name: Notification.Name("x"))"#) { bytes(Notification(name: Notification.Name("x"))) }
}

@available(iOS 16.0, *)
/// Values since iOS 16.
@MainActor func values16() {
    value("Grid { Numbered(number: 11) }") { bytes(Grid { Numbered(number: 11) }) }
    value("Grid(alignment: .topLeading, horizontalSpacing: 11, verticalSpacing: 13) { Numbered(number: 11) }") { bytes(Grid(alignment: .topLeading, horizontalSpacing: 11, verticalSpacing: 13) { Numbered(number: 11) }) }
    value("GridRow { Numbered(number: 11) }") { bytes(GridRow { Numbered(number: 11) }) }
    value("GridRow(alignment: .top) { Numbered(number: 11) }") { bytes(GridRow(alignment: .top) { Numbered(number: 11) }) }
    value("ViewThatFits { Numbered(number: 11) }") { bytes(ViewThatFits { Numbered(number: 11) }) }
    value("ViewThatFits(in: .horizontal) { Numbered(number: 11) }") { bytes(ViewThatFits(in: .horizontal) { Numbered(number: 11) }) }
    value("ProposedViewSize(width: 11, height: 13)") { bytes(ProposedViewSize(width: 11, height: 13)) }
    value("ProposedViewSize.unspecified") { bytes(ProposedViewSize.unspecified) }
    value("VStackLayout(alignment: .leading, spacing: 11)") { bytes(VStackLayout(alignment: .leading, spacing: 11)) }
    value("HStackLayout(alignment: .top, spacing: 11)") { bytes(HStackLayout(alignment: .top, spacing: 11)) }
    value("ZStackLayout(alignment: .topLeading)") { bytes(ZStackLayout(alignment: .topLeading)) }
    value("AnyLayout(VStackLayout())") { bytes(AnyLayout(VStackLayout())) }
    value("VStackLayout(spacing: 11) { Numbered(number: 11) }") { bytes(VStackLayout(spacing: 11) { Numbered(number: 11) }) }
    value("Column() { Numbered(number: 11) }") { bytes(Column() { Numbered(number: 11) }) }
    value("NavigationPath()") { bytes(NavigationPath()) }
    value("NavigationStack { Numbered(number: 11) }") { bytes(NavigationStack { Numbered(number: 11) }) }
    value("NavigationStack(path: .constant([11])) { Numbered(number: 11) }") { bytes(NavigationStack(path: .constant([11])) { Numbered(number: 11) }) }
    value("NavigationStack(path: .constant(NavigationPath())) { Numbered(number: 11) }") { bytes(NavigationStack(path: .constant(NavigationPath())) { Numbered(number: 11) }) }
    value(#"NavigationLink("title", value: 11)"#) { bytes(NavigationLink("title", value: 11)) }
    value("NavigationLink(value: 11) { Numbered(number: 13) }") { bytes(NavigationLink(value: 11) { Numbered(number: 13) }) }
    value("NavigationSplitView { Numbered(number: 11) } detail: { Numbered(number: 13) }") { bytes(NavigationSplitView { Numbered(number: 11) } detail: { Numbered(number: 13) }) }
    value(#"LabeledContent("title", value: "text")"#) { bytes(LabeledContent("title", value: "text")) }
    value(#"LabeledContent("title") { Numbered(number: 11) }"#) { bytes(LabeledContent("title") { Numbered(number: 11) }) }
    value("Gauge(value: 0.25) { Numbered(number: 11) }") { bytes(Gauge(value: 0.25) { Numbered(number: 11) }) }
    value("AnyShape(Circle())") { bytes(AnyShape(Circle())) }
    value("PresentationDetent.medium") { bytes(PresentationDetent.medium) }
    value("PresentationDetent.height(11)") { bytes(PresentationDetent.height(11)) }
    value("PresentationDetent.fraction(0.25)") { bytes(PresentationDetent.fraction(0.25)) }
    value(#"TextField("title", text: .constant("x"), axis: .vertical)"#) { bytes(TextField("title", text: .constant("x"), axis: .vertical)) }
    value("Circle().fill(Color.red.gradient)") { bytes(Circle().fill(Color.red.gradient)) }
    value("Circle().fill(.red.shadow(.drop(radius: 11)))") { bytes(Circle().fill(.red.shadow(.drop(radius: 11)))) }
    value("empty.fontWeight(.bold)") { bytes(empty.fontWeight(.bold)) }
    value("empty.bold()") { bytes(empty.bold()) }
    value("empty.gridCellColumns(11)") { bytes(empty.gridCellColumns(11)) }
    value("empty.gridColumnAlignment(.leading)") { bytes(empty.gridColumnAlignment(.leading)) }
    value("empty.contentTransition(.opacity)") { bytes(empty.contentTransition(.opacity)) }
    value("empty.scrollContentBackground(.hidden)") { bytes(empty.scrollContentBackground(.hidden)) }
    value("empty.scrollIndicators(.hidden)") { bytes(empty.scrollIndicators(.hidden)) }
    value("empty.scrollDisabled(true)") { bytes(empty.scrollDisabled(true)) }
    value("empty.presentationDetents([.medium])") { bytes(empty.presentationDetents([.medium])) }
    value("empty.navigationDestination(for: Int.self) { Numbered(number: $0) }") { bytes(empty.navigationDestination(for: Int.self) { Numbered(number: $0) }) }
    value("empty.toolbar(.hidden, for: .navigationBar)") { bytes(empty.toolbar(.hidden, for: .navigationBar)) }
    value("empty.tint(.red)") { bytes(empty.tint(.red)) }
    value("SpatialTapGesture(count: 11)") { bytes(SpatialTapGesture(count: 11)) }
}

@available(iOS 17.0, *)
/// Values since iOS 17.
@MainActor func values17() {
    value("Bindable(Watched())") { bytes(Bindable(Watched())) }
    value("Environment(Watched.self)") { bytes(Environment(Watched.self)) }
    value("Environment(Watched?.self)") { bytes(Environment(Watched?.self)) }
    value("empty.environment(Watched())") { bytes(empty.environment(Watched())) }
    value("empty.onChange(of: 11) {}") { bytes(empty.onChange(of: 11) {}) }
    value("empty.onChange(of: 11) { _, _ in }") { bytes(empty.onChange(of: 11) { _, _ in }) }
    value("empty.onChange(of: 11, initial: true) { _, _ in }") { bytes(empty.onChange(of: 11, initial: true) { _, _ in }) }
    value("UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 13, bottomTrailingRadius: 17, topTrailingRadius: 19)") { bytes(UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 13, bottomTrailingRadius: 17, topTrailingRadius: 19)) }
    value("RectangleCornerRadii(topLeading: 11, bottomLeading: 13, bottomTrailing: 17, topTrailing: 19)") { bytes(RectangleCornerRadii(topLeading: 11, bottomLeading: 13, bottomTrailing: 17, topTrailing: 19)) }
    value("Color.Resolved(red: 0.25, green: 0.5, blue: 0.75, opacity: 0.125)") { bytes(Color.Resolved(red: 0.25, green: 0.5, blue: 0.75, opacity: 0.125)) }
    value("Spring(duration: 11, bounce: 0.25)") { bytes(Spring(duration: 11, bounce: 0.25)) }
    value("Spring(mass: 11, stiffness: 13, damping: 17)") { bytes(Spring(mass: 11, stiffness: 13, damping: 17)) }
    value("Animation.spring(duration: 11, bounce: 0.25)") { bytes(Animation.spring(duration: 11, bounce: 0.25)) }
    value("Animation.smooth") { bytes(Animation.smooth) }
    value("Animation.snappy") { bytes(Animation.snappy) }
    value("Animation.bouncy") { bytes(Animation.bouncy) }
    value(#"ContentUnavailableView("title", systemImage: "star")"#) { bytes(ContentUnavailableView("title", systemImage: "star")) }
    value("ContentUnavailableView.search") { bytes(ContentUnavailableView.search) }
    value("SensoryFeedback.success") { bytes(SensoryFeedback.success) }
    value("SensoryFeedback.impact(weight: .heavy, intensity: 0.25)") { bytes(SensoryFeedback.impact(weight: .heavy, intensity: 0.25)) }
    value("MagnifyGesture(minimumScaleDelta: 11)") { bytes(MagnifyGesture(minimumScaleDelta: 11)) }
    value("RotateGesture(minimumAngleDelta: .radians(11))") { bytes(RotateGesture(minimumAngleDelta: .radians(11))) }
    value("MoveTransition(edge: .leading)") { bytes(MoveTransition(edge: .leading)) }
    value("ScaleTransition(11, anchor: .init(x: 13, y: 17))") { bytes(ScaleTransition(11, anchor: .init(x: 13, y: 17))) }
    value("OpacityTransition()") { bytes(OpacityTransition()) }
    value("PushTransition(edge: .leading)") { bytes(PushTransition(edge: .leading)) }
    value("TransitionPhase.identity") { bytes(TransitionPhase.identity) }
    value("AsymmetricTransition(insertion: .opacity, removal: .slide)") { bytes(AsymmetricTransition(insertion: .opacity, removal: .slide)) }
    value(#"NamedCoordinateSpace.named("space")"#) { bytes(NamedCoordinateSpace.named("space")) }
    value("LocalCoordinateSpace()") { bytes(LocalCoordinateSpace()) }
    value("LinearKeyframe(11.0, duration: 13)") { bytes(LinearKeyframe(11.0, duration: 13)) }
    value("CubicKeyframe(11.0, duration: 13)") { bytes(CubicKeyframe(11.0, duration: 13)) }
    value("SpringKeyframe(11.0, duration: 13)") { bytes(SpringKeyframe(11.0, duration: 13)) }
    value("MoveKeyframe(11.0)") { bytes(MoveKeyframe(11.0)) }
    value("PhaseAnimator([11, 13]) { Numbered(number: $0) }") { bytes(PhaseAnimator([11, 13]) { Numbered(number: $0) }) }
    value("empty.safeAreaPadding(11)") { bytes(empty.safeAreaPadding(11)) }
    value("empty.contentMargins(11)") { bytes(empty.contentMargins(11)) }
    value("empty.containerRelativeFrame(.horizontal)") { bytes(empty.containerRelativeFrame(.horizontal)) }
    value("empty.containerBackground(.red, for: .navigation)") { bytes(empty.containerBackground(.red, for: .navigation)) }
    value("empty.sensoryFeedback(.success, trigger: 11)") { bytes(empty.sensoryFeedback(.success, trigger: 11)) }
    value("empty.symbolEffect(.bounce, value: 11)") { bytes(empty.symbolEffect(.bounce, value: 11)) }
    value("empty.scrollTargetBehavior(.paging)") { bytes(empty.scrollTargetBehavior(.paging)) }
    value("empty.focusable()") { bytes(empty.focusable()) }
    value("empty.visualEffect { content, _ in content.opacity(0.25) }") { bytes(empty.visualEffect { content, _ in content.opacity(0.25) }) }
    value("empty.scrollTransition { content, _ in content.opacity(0.25) }") { bytes(empty.scrollTransition { content, _ in content.opacity(0.25) }) }
    value("empty.badge(11)") { bytes(empty.badge(11)) }
    value("empty.listSectionSpacing(11)") { bytes(empty.listSectionSpacing(11)) }
    value("Circle().fill(.red).stroke(.blue, lineWidth: 11)") { bytes(Circle().fill(.red).stroke(.blue, lineWidth: 11)) }
    value("Circle().stroke(.red, lineWidth: 11, antialiased: false)") { bytes(Circle().stroke(.red, lineWidth: 11, antialiased: false)) }
}
