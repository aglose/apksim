import SwiftUI

/// A layout of the app's own: puts its views next to each other and starts a new line where there is no room.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    struct Cache { var sizes: [CGSize] = [] }

    func makeCache(subviews: Subviews) -> Cache { Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) }) }
    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = makeCache(subviews: subviews) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let places = arrange(cache.sizes, width: proposal.replacingUnspecifiedDimensions().width)
        return zip(places, cache.sizes).reduce(.zero) { size, item in
            CGSize(width: max(size.width, item.0.x + item.1.width), height: max(size.height, item.0.y + item.1.height))
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (view, place) in zip(subviews, arrange(cache.sizes, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: .unspecified)
        }
    }

    private func arrange(_ sizes: [CGSize], width: CGFloat) -> [CGPoint] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return sizes.map { size in
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            defer { x += size.width + spacing; line = max(line, size.height) }
            return CGPoint(x: x, y: y)
        }
    }
}

struct WidthKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

struct Chip: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let color: Color

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(color.opacity(scheme == .dark ? 0.4 : 0.2), in: Capsule())
    }
}

extension View {
    func chip(_ color: Color) -> some View { modifier(Chip(color: color)) }

    func reportsWidth(as name: String) -> some View {
        background(GeometryReader { Color.clear.preference(key: WidthKey.self, value: [name: $0.size.width]) })
    }
}

struct Arc: Shape {
    var fraction: Double
    var animatableData: Double { get { fraction } set { fraction = newValue } }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                 startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
        return p
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding()
            .background(.indigo, in: .rect(cornerRadius: 10))
            .foregroundStyle(.white)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
