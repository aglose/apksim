# Charts

Swift Charts, written from Apple's [public documentation](https://developer.apple.com/documentation/charts) over the public API of our SwiftUI.
The library is loaded only by an app that imports it.

An evaluator (`Content.swift`, `Modifiers.swift`) turns the content of a chart into a flat list of marks. `Model.swift` stacks them, finds the
scales, the axes and the colors, and gives each mark its place as parts of the plot, 0 to 1. `Draw.swift` draws that at a size, in one canvas,
and animates the parts. `Chart.swift` lays out the plot, the labels, the titles and the legend. `Plots.swift` has the plots of iOS 18: they make
the same marks, one for each element. `Proxy.swift` answers what an app asks, and says where a scroll rests.

## What is there

- `BarMark`, `LineMark`, `AreaMark`, `PointMark`, `RuleMark`, `RectangleMark`, `SectorMark` with every initializer of iOS 16 to 18; `Plot`, `ForEach`,
  conditions, optionals, `AnyChartContent`, content types of the app's own.
- Numbers, dates with units, categories and the app's own `Plottable` types; `ChartBinRange`, `NumberBins`, `DateBins`.
- Stacking (standard, normalized, center, unstacked), `position(by:)`, `foregroundStyle(by:)`, `symbol(by:)`, `symbolSize(by:)`, `lineStyle(by:)`; all
  interpolation methods; symbols, also views; annotations; opacity, blur, shadow, clip shape, mask, corner radius, offset, z index.
- Axes with `AxisMarks`, grid lines, ticks, labels, formats, presets, positions and titles; linear, logarithmic, power, square root,
  symmetric logarithmic, date and category scales with their domains and ranges; scales for colors, symbols, sizes and lines; legends.
- `ChartProxy`, `chartOverlay`, `chartBackground`, `chartPlotStyle`, axis styles, `chartGesture`, selection of a value, a range or an angle.
- Charts that scroll in one or both directions, with positions, visible domains and `ChartScrollTargetBehavior`.
- `BarPlot`, `LinePlot`, `AreaPlot`, `PointPlot`, `RulePlot`, `RectanglePlot`, `SectorPlot` with key paths, and lines and areas of a function.
- Right to left, numbers and dates of the locale, dark appearance, an accessibility element for each mark.

## What is missing

- **Charts in three dimensions** (iOS 26): `Chart3D`, `SurfacePlot`, their content and `chartZ...`. The names are not in the library, and an app that
  reaches one gets the gap of a missing name. A mark with a `z` value reports a gap and is drawn without it.
- `compositingLayer(style:)` reports a gap and passes the content through.
- VoiceOver's audio graph: there is no reader here. The accessibility elements of the marks are there, those of plotted functions are not.
- `chartGesture` puts the gesture on a view over the plot. The app can ask the proxy for the plot's frame at once; but with a `GeometryProxy` from
  outside of the chart the right place is known only when the gesture runs, as our `GeometryReader` has no place during its first layout.

## What is guessed

The documentation gives few numbers. What follows is from its pictures or chosen, and marked `UNDOCUMENTED` in the code:

- An axis has a mark for about each 75 points of its length, 3 to 8 of them, at multiples of 1, 2, 2.5 or 5 times a power of ten, and the domain is
  widened to the marks (that it is, is documented). Numbers start at zero.
- The x axis is at the bottom with dashed lines, labels stand 4 points after their line; the y axis is on the trailing side with solid ones; an axis
  of categories stands on the leading side, its first category on top.
- A bar takes 70 % of its step, 8 points without one. A `RectangleMark` fills its cell, as in the picture; the text beside it says 70 %.
- A line is 2 points wide, a symbol has an area of 50, the outer corners of a bar a radius of 2.
- Colors in order: blue, green, orange, purple, red, cyan, yellow, pink, indigo, mint, brown, teal.
- An annotation is 4 points away and moved into the chart; over a sector it stands at the middle of the ring.
- A selection lasts as long as the finger is down; a range is chosen by dragging and ends with a tap. On a chart that scrolls a drag scrolls.
- A logarithmic scale that is to begin at zero or less begins at the power of ten below the data, and reports a gap. Without any value above zero
  it goes from 1 to 10.
- Values that are no numbers are left out, also of what they are stacked with.
- Of an axis with more than 200 marks those are made that are near to what is seen, and no more than one for each point. They keep the index and
  the count that they have among all.
- Marks at every so many hours, minutes or seconds stand at the same times of the clock on each day, also when the clock is changed, if a day can
  be divided so; at every five hours they are counted from the first midnight.
- `NumberBins(range:count:)` of whole numbers makes bins that differ by one when the range cannot be divided evenly.
- `padScale` leaves the domain as it is and gives it less of the plot, so that the annotation fits beside its mark.
- A scroll that was aligned with a value rests at a whole pixel; the app is told the value.
- What a value-aligned scroll does with its limit, and the steps of `NumberBins` without a count (Scott's rule).

## Layouts that apps know

The documentation says `@frozen` of the types below: apps have their sizes and fields inside. `// LAYOUT: read` in the code stands for what
CheckCharts itself, built by Xcode 16.4, 26.3 and 27.2, puts into registers, objects and constants where it gives such a value to the library.

| Type | Bytes | How it is known |
|---|---|---|
| `MarkDimension` | a number and a tag: fixed 0, ratio 1, inset 2; automatic is 0 with tag 3 | the arguments of `BarMark`, `SectorMark`, `RectangleMark`, `position(by:)`; inset is what is left over |
| `MarkStackingMethod` | one: standard 0, normalized 1, center 2, unstacked 3 | the arguments of `BarMark` and `AreaMark`; unstacked is what is left over |
| `InterpolationMethod` | a number and a tag: cardinal 0, catmullRom 1, step 2 (0, 0.5 and 1); linear is 0 with tag 3, monotone 1 with tag 3 | an array of all of them, which Xcode 26.3 and 27.2 make a constant; the calls in 16.4 |
| `AnyChartContent` | `any ChartContent` | written word by word in 27.2 |
| `BuilderEmpty`, `BuilderTuple`, `BuilderConditional` | nothing; the tuple; the content and a tag, 0 for the first branch | the builders' closures |
| `AnyAxisMark`, `AnyAxisContent`, `AnyChartSymbolShape` | `any AxisMark` and so on | confirmed with Xcode 16.4 and 27.2: LayoutProbe keeps to 40 bytes even with a library in which they are larger |

An enum in a frozen struct has to be `@frozen` too. Without that the struct has no known size, our library takes a pointer where the app gives
the number, and the first bar ends the app. `swift/fixtures/LayoutProbe/Charts.swift` prints all of these, for the next build by Xcode.

## Checks

`CheckCharts` has 43 pages. Its check measures bars, stacks, curves, sectors and scales in pixels, reads the labels, touches, scrolls and animates
the charts, gives them no data, single values, very many and numbers that are none, and compares the gaps. Its pictures of each page, and of five in the dark,
are in `build/shots`. `swift/wanted/coverage.py` compares the names: all 131 that the two apps import are there.
