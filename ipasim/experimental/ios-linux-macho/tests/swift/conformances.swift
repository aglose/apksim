// Protocols that Apple's types do not conform to, by what their documentation lists: Xcode refuses these lines, and so must we. What it lists
// is used in apps/CheckConformances, and tests/conformances.py compares all of it.
import Charts
import Network
import PencilKit
import StoreKit
import SwiftUI
import TipKit
import WidgetKit

func same<T: Equatable>(_ a: T, _ b: T) -> Bool { a == b }
func hash<T: Hashable>(_ a: T) -> Int { a.hashValue }
func inset<S: InsettableShape>(_ s: S) {}

func views(size: ProposedViewSize, selection: AttributedTextSelection) {
  _ = same(ToolbarItemPlacement.automatic, .automatic)  // error: requires that 'ToolbarItemPlacement' conform to 'Equatable'
  _ = same(ScrollBounceBehavior.always, .always)  // error: requires that 'ScrollBounceBehavior' conform to 'Equatable'
  _ = same(SymbolRenderingMode.palette, .palette)  // error: requires that 'SymbolRenderingMode' conform to 'Equatable'
  _ = same(ContentMarginPlacement.automatic, .automatic)  // error: requires that 'ContentMarginPlacement' conform to 'Equatable'
  _ = same(size, .zero)
  _ = hash(size)  // error: requires that 'ProposedViewSize' conform to 'Hashable'
  _ = hash(selection)  // error: requires that 'AttributedTextSelection' conform to 'Hashable'
  _ = hash(ToolbarLabelStyle.iconOnly)  // error: requires that 'ToolbarLabelStyle' conform to 'Hashable'
  _ = hash(ScrollIndicatorVisibility.never)  // error: requires that 'ScrollIndicatorVisibility' conform to 'Hashable'
  inset(Circle().offset(x: 1))
  inset(Circle().scale(2))  // error: requires that 'ScaledShape<Circle>' conform to 'InsettableShape'
  inset(Circle().transform(.identity))  // error: requires that 'TransformedShape<Circle>' conform to 'InsettableShape'
}
func others(store: Storefront, ink: PKInk, bins: NumberBins<Int>) {
  _ = hash(bins[0])  // error: requires that 'ChartBinRange<Int>' conform to 'Hashable'
  _ = same(AxisMarkPosition.top, .top)  // error: requires that 'AxisMarkPosition' conform to 'Equatable'
  _ = hash(store)  // error: requires that 'Storefront' conform to 'Hashable'
  _ = same(ink, ink)  // error: requires that 'PKInk' conform to 'Equatable'
  _ = hash(TimelineReloadPolicy.never)  // error: requires that 'TimelineReloadPolicy' conform to 'Hashable'
  _ = PlottableValue.value("a", CGFloat(1))  // error: requires that 'CGFloat' conform to 'Plottable'
}
