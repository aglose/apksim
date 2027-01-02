import SwiftUI
import UIKit

/// Drawn by UIKit: a line of heights on which a finger picks a point.
final class HeightProfileControl: UIControl {
    var heights: [Double] = [] { didSet { if heights != oldValue { setNeedsDisplay() } } }
    var selection: Int? { didSet { if selection != oldValue { setNeedsDisplay() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = NSLocalizedString("detail.heights", comment: "")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 120) }

    private func point(_ i: Int) -> CGPoint {
        let top = heights.max() ?? 1
        return CGPoint(x: bounds.width * CGFloat(i) / CGFloat(max(heights.count - 1, 1)), y: (bounds.height - 8) * (1 - heights[i] / top) + 4)
    }

    override func draw(_ rect: CGRect) {
        guard heights.count > 1 else { return }
        let path = UIBezierPath()
        path.move(to: point(0))
        heights.indices.dropFirst().forEach { path.addLine(to: point($0)) }
        path.lineWidth = 3
        path.lineJoinStyle = .round
        tintColor.setStroke()
        path.stroke()
        if let selection {
            let center = point(selection)
            UIColor.systemRed.setFill()
            UIBezierPath(ovalIn: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12)).fill()
        }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool { continueTracking(touch, with: event) }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard bounds.width > 0, !heights.isEmpty else { return false }
        let i = Int((touch.location(in: self).x / bounds.width * CGFloat(heights.count - 1)).rounded())
        selection = min(max(i, 0), heights.count - 1)
        sendActions(for: .valueChanged)
        return true
    }
}

struct HeightProfile: UIViewRepresentable {
    let heights: [Double]
    @Binding var selection: Int?

    func makeUIView(context: Context) -> HeightProfileControl {
        let control = HeightProfileControl()
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: HeightProfileControl, context: Context) {
        context.coordinator.parent = self
        control.heights = heights
        control.selection = selection
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: HeightProfile
        init(_ parent: HeightProfile) { self.parent = parent }
        @objc func changed(_ control: HeightProfileControl) { parent.selection = control.selection }
    }
}

struct NoteEditor: UIViewRepresentable {
    @Binding var text: String
    let isLarge: Bool

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.adjustsFontForContentSizeCategory = true
        view.accessibilityIdentifier = "note"
        let bar = UIToolbar()
        bar.items = [.flexibleSpace(), UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak view] _ in view?.resignFirstResponder() })]
        bar.sizeToFit()
        view.inputAccessoryView = bar
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.text = $text
        if view.text != text { view.text = text }
        view.font = .preferredFont(forTextStyle: isLarge ? .title2 : .body)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textViewDidChange(_ view: UITextView) { text.wrappedValue = view.text }
    }
}
