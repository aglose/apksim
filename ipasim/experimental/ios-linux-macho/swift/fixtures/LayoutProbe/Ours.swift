// Our own types that the probe puts into SwiftUI's. `DROP` marks what may go when an Xcode does not compile it (../build.py).
import Combine
import CoreData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

final class Model: ObservableObject {
    @Published var count = 3
}

struct Item: Identifiable {
    let id = UUID()
    var number = 7
    var children: [Item]?
}

struct Emphasis: ViewModifier {
    func body(content: Content) -> some View { content }
}

struct Same: View, Equatable {
    var number = 7
    var body: some View { EmptyView() }
}

struct Width: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct Bounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() }
}

struct NumberKey: EnvironmentKey {
    static var defaultValue: Int { 5 }
}

extension EnvironmentValues {
    var number: Int {
        get { self[NumberKey.self] }
        set { self[NumberKey.self] = newValue }
    }
}

struct NumberFocus: FocusedValueKey {
    typealias Value = Int
}

extension FocusedValues {
    var number: Int? {
        get { self[NumberFocus.self] }
        set { self[NumberFocus.self] = newValue }
    }
}

struct Halo: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

struct PlainView: UIViewRepresentable {
    var number = 7
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {}
}

struct PlainController: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

/// Every wrapper beside a field of one byte: what an app's own view looks like.
struct Wrapped: View {
    let before: UInt8 = 0xA1
    @State var flag = true
    let between: UInt8 = 0xA2
    @State var number = 7
    @Binding var text: String
    @Environment(\.colorScheme) var scheme
    @ObservedObject var model: Model
    let after: UInt8 = 0xA3
    var body: some View { EmptyView() }
}

// DROP
struct Trait: _ViewTraitKey {
    static var defaultValue: Int { 0 }
}

// DROP
struct PlainFile: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    init() {}
    init(configuration: ReadConfiguration) throws {}
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper() }
}

// DROP
@available(iOS 16.0, *)
struct Column: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { .zero }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
}

// DROP
@available(iOS 17.0, *)
@Observable final class Watched {
    var count = 3
}

#if compiler(>=6.0)
// DROP
@available(iOS 18.0, *)
struct Recognizer: UIGestureRecognizerRepresentable {
    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer { UITapGestureRecognizer() }
}
#endif
