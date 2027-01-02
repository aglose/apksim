import SwiftUI

// Layout as apps write it. Boxes have letters for labels, so that the check finds their places.
@main
struct CheckUILayout: App { var body: some Scene { WindowGroup { Pages() } } }

struct Pages: View {
    @State var page = "Places"
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) { ForEach(["Places", "Grids", "Reader", "Edges", "Fit", "Scale"], id: \.self) { p in Button(p) { page = p } } }.frame(height: 40)
            switch page {
            case "Places": Places()
            case "Grids": Grids()
            case "Reader": Reader()
            case "Edges": Edges()
            case "Fit": Fit()
            default: Scale()
            }
        }
        .font(.system(size: 14))
    }
}

struct Box: View {
    let name: String, width: CGFloat?, height: CGFloat?
    init(_ n: String, _ w: CGFloat? = 40, _ h: CGFloat? = 40) { name = n; width = w; height = h }
    var body: some View { Blue(name: name).frame(width: width, height: height) }
}
struct Blue: UIViewRepresentable {
    let name: String
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .systemBlue
        v.isAccessibilityElement = true
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { v.accessibilityLabel = name }
}

private enum Middle: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.bottom] } }
extension VerticalAlignment { fileprivate static let middle = VerticalAlignment(Middle.self) }

struct Places: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) { Box("a").offset(x: 10, y: 5); Box("b"); Box("c").zIndex(1) }
            ZStack(alignment: .topLeading) { Color.gray; Box("d", 20, 20).position(x: 50, y: 30) }.frame(width: 100, height: 60)
            HStack(alignment: .middle, spacing: 0) {
                Box("e", 40, 60).alignmentGuide(VerticalAlignment.middle) { $0.height / 2 }
                VStack(spacing: 0) { Box("f", 40, 20); Box("g", 40, 20).alignmentGuide(VerticalAlignment.middle) { $0[.top] } }
                Box("h", 40, 10)
            }
            HStack(spacing: 0) {
                Box("i", nil, nil).aspectRatio(2, contentMode: .fit).frame(width: 60, height: 60)
                Box("j", nil, nil).aspectRatio(CGSize(width: 1, height: 2), contentMode: .fit).frame(width: 60, height: 60)
                Box("k", 80, 20).frame(width: 40, alignment: .trailing)
            }
            Text("overlay").frame(width: 120, height: 40)
                .overlay(alignment: .topTrailing) { Box("l", 10, 10) }
                .background(alignment: .bottomLeading) { Box("m", 20, 20) }
                .background(Color.yellow)
            HStack(alignment: .firstTextBaseline, spacing: 0) { Text("Big").font(.system(size: 40)); Text("small"); Box("n", 10, 10) }
            HStack(spacing: 0) { Box("o", nil, 10).layoutPriority(1); Box("p", nil, 10).frame(minWidth: 30) }.frame(width: 200)
            HStack { Text("one"); Divider(); Text("two") }.frame(height: 30)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Grids: View {
    @State var more = false
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                GridRow { Box("a", 30, 20); Box("b", 60, 20); Box("c", 20, 40).gridColumnAlignment(.trailing) }
                GridRow(alignment: .top) { Box("d", 50, 20); Box("e", 20, 20); Box("f", 50, 30) }
                Box("line", nil, 2).gridCellUnsizedAxes(.horizontal)
                GridRow { Box("wide", nil, 20).gridCellColumns(2); if more { Box("more", 80, 20) } }
                GridRow { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); Box("g", 20, 20).gridCellAnchor(.center) }
            }
            .fixedSize(horizontal: true, vertical: false)
            Button("widen") { more.toggle() }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Bounds: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}
struct Reader: View {
    @State var chosen = 0
    @State var width: CGFloat = 200
    @State var seen: CGFloat = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GeometryReader { p in
                let f = p.frame(in: .named("page")), g = p.frame(in: .global)
                Text("w\(Int(p.size.width)) h\(Int(p.size.height)) x\(Int(f.minX)) global \(g.minY > f.minY ? "below" : "same")")
                Box("half", p.size.width / 2, 10).offset(y: 30)
            }
            .frame(width: width, height: 60).padding(.leading, 15)
            Button("wider") { width = 300 }
            Box("measured", nil, 10).onGeometryChange(for: CGFloat.self) { $0.size.width } action: { seen = $0 }.frame(width: width)
            Text("seen \(Int(seen))")
            HStack(spacing: 30) {
                ForEach(0..<3) { i in Button("tab\(i)") { chosen = i }.anchorPreference(key: Bounds.self, value: .bounds) { [i: $0] } }
            }
            .overlayPreferenceValue(Bounds.self) { all in
                GeometryReader { p in if let a = all[chosen] { Box("mark", p[a].width, 3).offset(x: p[a].minX, y: p[a].maxY) } }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(name: "page")
    }
}

struct Edges: View {
    var body: some View {
        ZStack {
            Box("under", nil, nil).ignoresSafeArea()
            Box("inside", nil, nil)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { Box("bar", nil, 50) }
    }
}

struct Fit: View {
    @State var wide = false
    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        VStack(spacing: 20) {
            ViewThatFits { Text("This line is much too long to stand in the width of a phone that is held upright by its owner").fixedSize(); Text("short") }
            layout { Counts(); Box("a"); Box("b") }
            Button("turn") { wide.toggle() }
            Box("quarter", nil, 10).containerRelativeFrame(.horizontal, count: 4, span: 1, spacing: 0)
        }
    }
}
struct Counts: View { @State var n = 0; var body: some View { Button("count \(n)") { n += 1 } } }

/// Many rows, of which one changes.
struct Scale: View {
    @State var changed = 0
    @State var all = 0
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("change \(changed)") { time("one") { changed += 1 } }
                Button("all \(all)") { time("all") { all += 1 } }
            }
            ForEach(0..<1000) { i in Row(n: i, mark: i == 3 ? changed : all).equatable() }
        }
        .frame(height: 500, alignment: .top)
    }
    func time(_ what: String, _ change: () -> Void) {
        let start = Date()
        change()
        CATransaction.flush()
        NSLog("%@", "changed \(what) in \(Date().timeIntervalSince(start) * 1000) ms")
    }
}
struct Row: View, Equatable { let n: Int, mark: Int; var body: some View { HStack(spacing: 4) { Text("row \(n)"); Text("mark \(mark)") } } }
