// Modifiers that are accepted, and sliders and labels that are a little different.
import SwiftUI
import UIKit

struct Controls: View {
  @State private var value = 0.5
  @State private var text = "words"
  init() { UISlider.appearance().maximumTrackTintColor = .green }
  var body: some View {
    VStack(spacing: 20) {
      Text("value \(value, format: .number.precision(.fractionLength(2)))")
      Slider(value: $value, in: 0 ... 1, enabledBounds: 0.25 ... 0.75) { Text("bounded") } currentValueLabel: { Text("now") } ticks: { SliderTick(0.25); SliderTick("middle", 0.5) }
        .accessibilityIdentifier("bounded")
      Slider(value: $value, in: 0 ... 1, step: 0.0001, neutralValue: 0.25) { Text("balance") }
        .sliderThumbVisibility(.hidden).tint(.red).accessibilityIdentifier("bare")
      Slider(value: .constant(0.0), in: -2 ... 2, step: 1, neutralValue: (value < 0.7 || text == "pressed") ? 1 : nil) { Text("stepped") } tick: { v in
        v == -1 ? SliderTick("left", v) : v == 1 ? SliderTick("right", v) : nil
      }.accessibilityIdentifier("stepped")
      Label("near", systemImage: "star.fill").labelStyle(.titleAndIcon).labelIconToTitleSpacing(0)
      Label("far", systemImage: "star.fill").labelStyle(.titleAndIcon).labelIconToTitleSpacing(60).labelReservedIconWidth(40)
      TextField("field", text: $text).writingToolsBehavior(.disabled).writingToolsAffordanceVisibility(.hidden)
      TextField("complete", text: $text).writingToolsBehavior(.complete)
      TextField("suggested", text: $text).textInputSuggestions { Text("a word").textInputCompletion("a word") }
      Text("pencil").onPencilSqueeze { _ in text = "squeezed" }.onPencilDoubleTap { _ in text = "tapped" }
      HStack { Text("a"); Text("b") }.geometryGroup().handGestureShortcut(.primaryAction)
      Button("press") { text = "pressed" }.sensoryFeedback(.press(.button), trigger: text)
    }
    .padding()
  }
}
