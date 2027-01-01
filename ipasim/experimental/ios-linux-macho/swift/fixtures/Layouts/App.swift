import SwiftUI

// What apps build of their own on top of SwiftUI: layouts, modifiers, shapes, styles, preferences, drawing, gestures.
@main
struct LayoutsApp: App {
    @State private var server: URL?

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                List {
                    NavigationLink("Flow") { FlowScreen() }
                    NavigationLink("Geometry") { GeometryScreen() }
                    NavigationLink("Drawing") { DrawingScreen() }
                    NavigationLink("Gestures") { GestureScreen() }
                    NavigationLink("Animation") { AnimationScreen() }
                    NavigationLink("Pictures") { PicturesScreen(server: server) }
                    NavigationLink("UIKit") { BridgeScreen() }
                }
                .navigationTitle("Layouts")
            }
            .onOpenURL { url in  // layoutsfixture://open?server=http://127.0.0.1:8080
                server = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value.flatMap(URL.init(string:))
            }
        }
    }
}

struct FlowScreen: View {
    @State private var words = ["Apple", "Pear", "Strawberry", "Fig", "Blackcurrant", "Plum"]
    @State private var widths: [String: CGFloat] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            FlowLayout(spacing: 10) {
                ForEach(words, id: \.self) { word in
                    Text(word).chip(.orange).reportsWidth(as: word)
                }
            }
            .onPreferenceChange(WidthKey.self) { widths = $0 }
            Text("\(widths.count) widths, the widest is \(widths.max { $0.value < $1.value }?.key ?? "?")")
            Button("Remove One") { withAnimation { _ = words.popLast() } }
                .buttonStyle(PressableStyle())
            ViewThatFits {
                Text("This line is far too long for the width of a phone held upright, so that it is not what is shown here")
                    .fixedSize()
                Text("The short one fits")
            }
            Spacer()
        }
        .padding()
        .navigationTitle("Flow")
    }
}

struct GeometryScreen: View {
    @State private var isWide = false
    @Namespace private var space

    var body: some View {
        VStack {
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    Color.teal.opacity(0.2)
                    Text("Half is \(Int(proxy.size.width / 2))")
                        .frame(width: proxy.size.width / 2, alignment: .center)
                        .offset(y: 20)
                    Text("Third")
                        .position(x: proxy.size.width / 3, y: proxy.size.height / 2)
                }
            }
            .frame(width: 300, height: 200)
            if isWide {
                HStack { shared("Left"); shared("Right") }
            } else {
                VStack { shared("Left"); shared("Right") }
            }
            Toggle("Wide", isOn: $isWide.animation(.spring(duration: 0.3)))
        }
        .padding()
        .navigationTitle("Geometry")
    }

    private func shared(_ name: String) -> some View {
        Text(name).matchedGeometryEffect(id: name, in: space).chip(.blue)
    }
}

struct DrawingScreen: View {
    var body: some View {
        VStack(spacing: 24) {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.yellow))
                for i in 0..<4 {
                    let r = CGRect(x: 10 + Double(i) * 50, y: 10, width: 40, height: 40)
                    context.fill(Path(ellipseIn: r), with: .color(.blue))
                }
                context.draw(Text("Canvas").font(.title), at: CGPoint(x: size.width / 2, y: 80))
            }
            .frame(width: 210, height: 110)
            .accessibilityLabel("Four dots")
            LinearGradient(colors: [.red, .blue], startPoint: .leading, endPoint: .trailing)
                .frame(width: 200, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityElement()
                .accessibilityLabel("Gradient")
            Path { p in
                p.move(to: CGPoint(x: 0, y: 60))
                p.addLine(to: CGPoint(x: 40, y: 0))
                p.addQuadCurve(to: CGPoint(x: 120, y: 60), control: CGPoint(x: 100, y: 0))
                p.closeSubpath()
            }
            .stroke(.green, style: StrokeStyle(lineWidth: 4, lineJoin: .round, dash: [8, 4]))
            .frame(width: 120, height: 60)
        }
        .navigationTitle("Drawing")
    }
}

struct GestureScreen: View {
    @State private var position = CGSize.zero
    @State private var taps = 0
    @State private var log = "Nothing yet"
    @GestureState private var isHeld = false

    var body: some View {
        VStack(spacing: 40) {
            Text(log)
            Text(isHeld ? "Dragging" : "Drag me")
                .frame(width: 140, height: 60)
                .background(.mint)
                .offset(position)
                .gesture(DragGesture()
                    .updating($isHeld) { _, state, _ in state = true }
                    .onChanged { position = $0.translation }
                    .onEnded { value in
                        log = value.translation.width > 60 ? "Dragged right" : "Dragged a little"
                        withAnimation(.spring) { position = .zero }
                    })
            Text("Tapped \(taps)")
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { taps += 10 }
                .onTapGesture { taps += 1 }
            Text("Hold me")
                .onLongPressGesture(minimumDuration: 0.4) { log = "Held" }
        }
        .navigationTitle("Gestures")
    }
}

struct AnimationScreen: View {
    @State private var fraction = 0.25
    @State private var isShown = true
    @State private var finished = 0

    var body: some View {
        VStack(spacing: 30) {
            Arc(fraction: fraction)
                .stroke(.purple, lineWidth: 10)
                .frame(width: 120, height: 120)
                .overlay { Text(fraction, format: .percent) }
            Button("Fill") {
                withAnimation(.easeInOut(duration: 0.4)) { fraction = 1 } completion: { finished += 1 }
            }
            Text("Finished \(finished)")
            if isShown {
                Text("Now you see me").transition(.move(edge: .leading).combined(with: .opacity))
            }
            Button("Hide or Show") { withAnimation { isShown.toggle() } }
            Text("Phase").phaseAnimator([1, 1.3], trigger: finished) { $0.scaleEffect($1) }
        }
        .navigationTitle("Animation")
    }
}

struct PicturesScreen: View {
    let server: URL?
    @State private var loaded = "Loading"
    private let rows = [GridItem(.fixed(80)), GridItem(.fixed(80))]

    var body: some View {
        VStack {
            Text(loaded)
            ScrollView(.horizontal) {
                LazyHGrid(rows: rows) {
                    ForEach(0..<6) { i in
                        AsyncImage(url: server?.appending(path: "picture/\(i).png")) { phase in
                            switch phase {
                            case .success(let image): image.resizable().scaledToFit().accessibilityLabel("Picture \(i)")
                            case .failure: Text("No \(i)")
                            default: ProgressView()
                            }
                        }
                        .frame(width: 80, height: 80)
                    }
                }
            }
        }
        .task(id: server) {
            guard let server else { return }
            loaded = await title(from: server)
        }
        .navigationTitle("Pictures")
    }

    private func title(from server: URL) async -> String {
        do {
            let (data, _) = try await URLSession.shared.data(from: server.appending(path: "title"))
            return try JSONDecoder().decode([String: String].self, from: data)["title"] ?? "No title"
        } catch {
            return "Failed"
        }
    }
}

/// UIKit inside SwiftUI, with a coordinator, and SwiftUI inside that again.
struct BridgeScreen: View {
    @State private var text = "typed"
    @State private var switched = false

    var body: some View {
        VStack(spacing: 20) {
            NativeField(text: $text).frame(height: 40)
            Text("It says: \(text)")
            NativeSwitch(isOn: $switched).fixedSize()
            Text(switched ? "On" : "Off")
            HostingBox { Text("Inside UIKit").chip(.pink) }.frame(height: 60)
        }
        .padding()
        .navigationTitle("UIKit")
    }
}

struct NativeField: UIViewRepresentable {
    @Binding var text: String

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        @objc func changed(_ field: UITextField) { text.wrappedValue = field.text ?? "" }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.borderStyle = .roundedRect
        field.accessibilityLabel = "Native Field"
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) { if field.text != text { field.text = text } }
}

struct NativeSwitch: UIViewRepresentable {
    @Binding var isOn: Bool

    func makeUIView(context: Context) -> UISwitch {
        let view = UISwitch()
        view.addAction(UIAction { [binding = $isOn] in binding.wrappedValue = ($0.sender as? UISwitch)?.isOn ?? false }, for: .valueChanged)
        view.accessibilityLabel = "Native Switch"
        return view
    }

    func updateUIView(_ view: UISwitch, context: Context) { view.isOn = isOn }
}

struct HostingBox<Content: View>: UIViewControllerRepresentable {
    @ViewBuilder let content: Content
    func makeUIViewController(context: Context) -> UIHostingController<Content> { UIHostingController(rootView: content) }
    func updateUIViewController(_ controller: UIHostingController<Content>, context: Context) { controller.rootView = content }
}
