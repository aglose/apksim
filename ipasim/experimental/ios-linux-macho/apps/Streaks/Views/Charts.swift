import SwiftUI

struct Ring: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                        startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
        }
    }
}

struct WeekDots: View {
    let days: Set<Date>
    let today: Date
    let color: Color

    var body: some View {
        Canvas { context, size in
            let step = size.width / 7
            let side = min(step - 2, size.height)
            for i in 0..<7 {
                let day = Calendar.current.date(byAdding: .day, value: i - 6, to: today)!
                let dot = Path(ellipseIn: CGRect(x: CGFloat(i) * step, y: (size.height - side) / 2, width: side, height: side))
                if days.contains(day) { context.fill(dot, with: .color(color)) } else {
                    context.stroke(dot, with: .color(.secondary), lineWidth: 1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Bars for the checks of each week, with a dashed line at the goal.
struct WeekChart: View {
    let weeks: [Int]
    let goal: Int
    let color: Color

    var body: some View {
        Canvas { context, size in
            let top = CGFloat(max(weeks.max() ?? 0, goal, 1))
            let plot = CGRect(x: 0, y: 16, width: size.width, height: size.height - 34)
            let step = plot.width / CGFloat(max(weeks.count, 1))
            for (i, count) in weeks.enumerated() {
                let height = plot.height * CGFloat(count) / top
                let bar = CGRect(x: CGFloat(i) * step + step * 0.2, y: plot.maxY - height, width: step * 0.6, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: 4), with: .linearGradient(
                    Gradient(colors: [color, color.opacity(0.6)]), startPoint: CGPoint(x: 0, y: bar.minY), endPoint: CGPoint(x: 0, y: bar.maxY)))
                context.draw(Text("\(count)").font(.caption2), at: CGPoint(x: bar.midX, y: bar.minY - 8))
                var label = context.resolve(Text(i == weeks.count - 1 ? "now" : "-\(weeks.count - 1 - i)w").font(.caption2))
                label.shading = .color(.secondary)
                context.draw(label, at: CGPoint(x: bar.midX, y: size.height), anchor: .bottom)
            }
            var line = Path()
            let y = plot.maxY - plot.height * CGFloat(goal) / top
            line.move(to: CGPoint(x: plot.minX, y: y))
            line.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(line, with: .color(.red), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .accessibilityLabel("Checks per week")
        .accessibilityValue(weeks.map(String.init).joined(separator: ", "))
    }
}

struct Trend: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let points = points(in: proxy.size)
            Path { path in
                guard let first = points.first, let last = points.last else { return }
                path.move(to: CGPoint(x: first.x, y: proxy.size.height))
                points.forEach { path.addLine(to: $0) }
                path.addLine(to: CGPoint(x: last.x, y: proxy.size.height))
                path.closeSubpath()
            }
            .fill(LinearGradient(colors: [color.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom))
            Path { $0.addLines(points) }.stroke(color, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        values.enumerated().map { i, value in
            CGPoint(x: size.width * Double(i) / Double(max(values.count - 1, 1)), y: size.height * (1 - value))
        }
    }
}
