// Plots of iOS 18: one value for a whole collection, or for a function.
import CoreGraphics
import Foundation
import SwiftUI

public struct PlottableProjection<DataElement, DataValue: Plottable> {
  let field: (DataElement) -> Field
}
extension PlottableProjection {
  public static func value(_ labelKey: LocalizedStringKey, _ value: KeyPath<DataElement, DataValue>) -> PlottableProjection<DataElement, DataValue> { let l = Text(labelKey); return .init { Field(l, $0[keyPath: value].datum) } }
  public static func value(_ labelKey: LocalizedStringKey, _ value: DataValue) -> PlottableProjection<DataElement, DataValue> { let l = Text(labelKey); return .init { _ in Field(l, value.datum) } }
  public static func value(_ labelKey: LocalizedStringKey, _ start: KeyPath<DataElement, DataValue>, _ end: KeyPath<DataElement, DataValue>) -> PlottableProjection<DataElement, DataValue> where DataValue: Comparable { let l = Text(labelKey); return .init { Field(l, $0[keyPath: start].datum, to: $0[keyPath: end].datum) } }
  public static func value(_ labelKey: LocalizedStringKey, _ start: DataValue, _ end: DataValue) -> PlottableProjection<DataElement, DataValue> where DataValue: Comparable { let l = Text(labelKey); return .init { _ in Field(l, start.datum, to: end.datum) } }
  @_disfavoredOverload public static func value(_ label: some StringProtocol, _ value: KeyPath<DataElement, DataValue>) -> PlottableProjection<DataElement, DataValue> { let l = Text(label); return .init { Field(l, $0[keyPath: value].datum) } }
  @_disfavoredOverload public static func value(_ label: some StringProtocol, _ value: DataValue) -> PlottableProjection<DataElement, DataValue> { let l = Text(label); return .init { _ in Field(l, value.datum) } }
  @_disfavoredOverload public static func value(_ label: some StringProtocol, _ start: KeyPath<DataElement, DataValue>, _ end: KeyPath<DataElement, DataValue>) -> PlottableProjection<DataElement, DataValue> where DataValue: Comparable { let l = Text(label); return .init { Field(l, $0[keyPath: start].datum, to: $0[keyPath: end].datum) } }
  @_disfavoredOverload public static func value(_ label: some StringProtocol, _ start: DataValue, _ end: DataValue) -> PlottableProjection<DataElement, DataValue> where DataValue: Comparable { let l = Text(label); return .init { _ in Field(l, start.datum, to: end.datum) } }
  @_disfavoredOverload public static func value(_ label: Text, _ value: KeyPath<DataElement, DataValue>) -> PlottableProjection<DataElement, DataValue> { let l = label; return .init { Field(l, $0[keyPath: value].datum) } }
  @_disfavoredOverload public static func value(_ label: Text, _ value: DataValue) -> PlottableProjection<DataElement, DataValue> { let l = label; return .init { _ in Field(l, value.datum) } }
  @_disfavoredOverload public static func value(_ label: Text, _ start: KeyPath<DataElement, DataValue>, _ end: KeyPath<DataElement, DataValue>) -> PlottableProjection<DataElement, DataValue> where DataValue: Comparable { let l = label; return .init { Field(l, $0[keyPath: start].datum, to: $0[keyPath: end].datum) } }
  @_disfavoredOverload public static func value(_ label: Text, _ start: DataValue, _ end: DataValue) -> PlottableProjection<DataElement, DataValue> where DataValue: Comparable { let l = label; return .init { _ in Field(l, start.datum, to: end.datum) } }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ value: KeyPath<DataElement, DataValue>) -> PlottableProjection<DataElement, DataValue> { let l = Text(labelResource); return .init { Field(l, $0[keyPath: value].datum) } }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ value: DataValue) -> PlottableProjection<DataElement, DataValue> { let l = Text(labelResource); return .init { _ in Field(l, value.datum) } }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ start: KeyPath<DataElement, DataValue>, _ end: KeyPath<DataElement, DataValue>) -> PlottableProjection<DataElement, DataValue> where DataValue: Comparable { let l = Text(labelResource); return .init { Field(l, $0[keyPath: start].datum, to: $0[keyPath: end].datum) } }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ start: DataValue, _ end: DataValue) -> PlottableProjection<DataElement, DataValue> where DataValue: Comparable { let l = Text(labelResource); return .init { _ in Field(l, start.datum, to: end.datum) } }
}
extension PlottableProjection where DataValue.PrimitivePlottable == Date {
  public static func value(_ labelKey: LocalizedStringKey, _ date: KeyPath<DataElement, DataValue>, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableProjection<DataElement, DataValue> { let l = Text(labelKey); return .init { Field(l, $0[keyPath: date].datum, unit: unit, calendar) } }
  @_disfavoredOverload public static func value(_ label: some StringProtocol, _ date: KeyPath<DataElement, DataValue>, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableProjection<DataElement, DataValue> { let l = Text(label); return .init { Field(l, $0[keyPath: date].datum, unit: unit, calendar) } }
  @_disfavoredOverload public static func value(_ label: Text, _ date: KeyPath<DataElement, DataValue>, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableProjection<DataElement, DataValue> { let l = label; return .init { Field(l, $0[keyPath: date].datum, unit: unit, calendar) } }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ date: KeyPath<DataElement, DataValue>, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableProjection<DataElement, DataValue> { let l = Text(labelResource); return .init { Field(l, $0[keyPath: date].datum, unit: unit, calendar) } }
}
extension PlottableProjection where DataValue == Date {
  public static func value(_ labelKey: LocalizedStringKey, _ date: DataValue, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableProjection<DataElement, DataValue> { let l = Text(labelKey); return .init { _ in Field(l, date.datum, unit: unit, calendar) } }
  @_disfavoredOverload public static func value(_ label: some StringProtocol, _ date: DataValue, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableProjection<DataElement, DataValue> { let l = Text(label); return .init { _ in Field(l, date.datum, unit: unit, calendar) } }
  @_disfavoredOverload public static func value(_ label: Text, _ date: DataValue, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableProjection<DataElement, DataValue> { let l = label; return .init { _ in Field(l, date.datum, unit: unit, calendar) } }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ date: DataValue, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableProjection<DataElement, DataValue> { let l = Text(labelResource); return .init { _ in Field(l, date.datum, unit: unit, calendar) } }
}

public struct MarkDimensions<DataElement>: ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
  let of: (DataElement) -> MarkDimension
  public static var automatic: MarkDimensions { .init { _ in .automatic } }
  public static func fixed(_ value: CGFloat) -> MarkDimensions { .init { _ in .fixed(value) } }
  public static func fixed(_ keyPath: KeyPath<DataElement, CGFloat>) -> MarkDimensions { .init { .fixed($0[keyPath: keyPath]) } }
  public static func inset(_ value: CGFloat) -> MarkDimensions { .init { _ in .inset(value) } }
  public static func inset(_ keyPath: KeyPath<DataElement, CGFloat>) -> MarkDimensions { .init { .inset($0[keyPath: keyPath]) } }
  public static func ratio(_ value: CGFloat) -> MarkDimensions { .init { _ in .ratio(value) } }
  public static func ratio(_ keyPath: KeyPath<DataElement, CGFloat>) -> MarkDimensions { .init { .ratio($0[keyPath: keyPath]) } }
  init(_ f: @escaping (DataElement) -> MarkDimension) { of = f }
  public init(floatLiteral value: Double) { of = { _ in .fixed(value) } }
  public init(integerLiteral value: Int) { of = { _ in .fixed(CGFloat(value)) } }
}

@MainActor @preconcurrency public protocol VectorizedChartContent<DataElement>: ChartContent { associatedtype DataElement }

/// A collection and what mark each of its elements is.
@MainActor func collectMany<D: RandomAccessCollection>(_ data: D, _ mark: (D.Element) -> Mark, _ i: Inputs) -> Outputs {
  for (n, e) in data.enumerated() {
    var j = i.below(n)
    for change in i.each { change(e, &j.look) }
    j.each = []
    i.into.add(mark(e), j)
  }
  return Outputs()
}
struct ChangedEach<C: VectorizedChartContent>: VectorizedChartContent {
  typealias Body = Never
  typealias DataElement = C.DataElement
  let content: C, change: @MainActor (DataElement, inout Look) -> Void
  static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    var i = inputs
    i.each.append { [change = content.change] e, l in if let e = e as? C.DataElement { change(e, &l) } }
    return C._collectChartContent(content: content.content, inputs: i)
  }
}
extension VectorizedChartContent {
  func each(_ change: @escaping @MainActor (DataElement, inout Look) -> Void) -> ChangedEach<Self> { ChangedEach(content: self, change: change) }
  public func foregroundStyle(_ keyPath: KeyPath<DataElement, some ShapeStyle>) -> some VectorizedChartContent<DataElement> { each { $1.paint = .style(AnyShapeStyle($0[keyPath: keyPath]), ($0[keyPath: keyPath] as? any Hashable).map { AnyHashable($0) }) } }
  public func foregroundStyle(by value: PlottableProjection<DataElement, some Plottable>) -> some VectorizedChartContent<DataElement> { each { $1.paint = .by(value.field($0)) } }
  public func lineStyle(_ style: KeyPath<DataElement, StrokeStyle>) -> some VectorizedChartContent<DataElement> { each { $1.line = .style($0[keyPath: style]) } }
  public func lineStyle(by value: PlottableProjection<DataElement, some Plottable>) -> some VectorizedChartContent<DataElement> { each { $1.line = .by(value.field($0)) } }
  public func opacity(_ keyPath: KeyPath<DataElement, CGFloat>) -> some VectorizedChartContent<DataElement> { each { $1.opacity *= Double($0[keyPath: keyPath]) } }
  public func position(by value: PlottableProjection<DataElement, some Plottable>, axis: Axis? = nil, span: MarkDimension = .automatic) -> some VectorizedChartContent<DataElement> { each { $1.position.append((value.field($0), axis, span)) } }
  public func symbol(by value: PlottableProjection<DataElement, some Plottable>) -> some VectorizedChartContent<DataElement> { each { $1.symbol = .by(value.field($0)) } }
  public func symbolSize(_ size: KeyPath<DataElement, CGSize>) -> some VectorizedChartContent<DataElement> { each { $1.size = .size($0[keyPath: size]) } }
  public func symbolSize(_ area: KeyPath<DataElement, CGFloat>) -> some VectorizedChartContent<DataElement> { each { $1.size = .area($0[keyPath: area]) } }
  public func symbolSize(by value: PlottableProjection<DataElement, some Plottable>) -> some VectorizedChartContent<DataElement> { each { $1.size = .by(value.field($0)) } }
  public func accessibilityLabel(_ label: KeyPath<DataElement, Text>) -> some VectorizedChartContent<DataElement> { each { $1.label = $0[keyPath: label] } }
  public func accessibilityLabel(_ labelKey: KeyPath<DataElement, LocalizedStringKey>) -> some VectorizedChartContent<DataElement> { each { $1.label = Text($0[keyPath: labelKey]) } }
  public func accessibilityLabel(_ label: KeyPath<DataElement, some StringProtocol>) -> some VectorizedChartContent<DataElement> { each { $1.label = Text($0[keyPath: label]) } }
  public func accessibilityValue(_ valueDescription: KeyPath<DataElement, Text>) -> some VectorizedChartContent<DataElement> { each { $1.value = $0[keyPath: valueDescription] } }
  public func accessibilityValue(_ valueKey: KeyPath<DataElement, LocalizedStringKey>) -> some VectorizedChartContent<DataElement> { each { $1.value = Text($0[keyPath: valueKey]) } }
  public func accessibilityValue(_ value: KeyPath<DataElement, some StringProtocol>) -> some VectorizedChartContent<DataElement> { each { $1.value = Text($0[keyPath: value]) } }
  public func accessibilityHidden(_ hidden: KeyPath<DataElement, Bool>) -> some VectorizedChartContent<DataElement> { each { $1.isHidden = $0[keyPath: hidden] } }
  public func accessibilityIdentifier(_ identifier: KeyPath<DataElement, String>) -> some VectorizedChartContent<DataElement> { each { $1.identifier = $0[keyPath: identifier] } }
}

@MainActor @preconcurrency public struct VectorizedBarPlotContent<Data: RandomAccessCollection>: VectorizedChartContent {
  public typealias Body = Never
  public typealias DataElement = Data.Element
  let data: Data, mark: (Data.Element) -> Mark
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { collectMany(content.data, content.mark, inputs) }
}
public struct BarPlot<Content> { let content: Content }
extension BarPlot: ChartContent where Content: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { Content._collectChartContent(content: content.content, inputs: inputs) }
}
extension BarPlot: VectorizedChartContent where Content: VectorizedChartContent { public typealias DataElement = Content.DataElement }
extension BarPlot {
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: PlottableProjection<Data.Element, some Plottable>, width: MarkDimensions<Data.Element> = .automatic, height: MarkDimensions<Data.Element> = .automatic, stacking: MarkStackingMethod = .standard) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .at(x.field(e)), y: .at(y.field(e))); m.width = width.of(e); m.height = height.of(e); m.stacking = stacking.kind; return m }
  }
  public init<Data, Y>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>, width: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .at(x.field(e)), y: .between(yStart.field(e), yEnd.field(e))); m.width = width.of(e); return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil, width: MarkDimensions<Data.Element> = .automatic, stacking: MarkStackingMethod = .standard) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .at(x.field(e)), y: .points(yStart, yEnd)); m.width = width.of(e); m.stacking = stacking.kind; return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: KeyPath<Data.Element, CGFloat>, yEnd: KeyPath<Data.Element, CGFloat>, width: MarkDimensions<Data.Element> = .automatic, stacking: MarkStackingMethod = .standard) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .at(x.field(e)), y: .points(e[keyPath: yStart], e[keyPath: yEnd])); m.width = width.of(e); m.stacking = stacking.kind; return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, y: PlottableProjection<Data.Element, some Plottable>, height: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .between(xStart.field(e), xEnd.field(e)), y: .at(y.field(e))); m.height = height.of(e); return m }
  }
  public init<Data>(_ data: Data, xStart: KeyPath<Data.Element, CGFloat>, xEnd: KeyPath<Data.Element, CGFloat>, y: PlottableProjection<Data.Element, some Plottable>, height: MarkDimensions<Data.Element> = .automatic, stacking: MarkStackingMethod = .standard) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .points(e[keyPath: xStart], e[keyPath: xEnd]), y: .at(y.field(e))); m.height = height.of(e); m.stacking = stacking.kind; return m }
  }
  public init<Data>(_ data: Data, xStart: CGFloat? = nil, xEnd: CGFloat? = nil, y: PlottableProjection<Data.Element, some Plottable>, height: MarkDimensions<Data.Element> = .automatic, stacking: MarkStackingMethod = .standard) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .points(xStart, xEnd), y: .at(y.field(e))); m.height = height.of(e); m.stacking = stacking.kind; return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .between(xStart.field(e), xEnd.field(e)), y: .points(yStart, yEnd)); return m }
  }
  public init<Data, Y>(_ data: Data, xStart: KeyPath<Data.Element, CGFloat>, xEnd: KeyPath<Data.Element, CGFloat>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .points(e[keyPath: xStart], e[keyPath: xEnd]), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, yStart: KeyPath<Data.Element, CGFloat>, yEnd: KeyPath<Data.Element, CGFloat>) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .between(xStart.field(e), xEnd.field(e)), y: .points(e[keyPath: yStart], e[keyPath: yEnd])); return m }
  }
  public init<Data, Y>(_ data: Data, xStart: CGFloat? = nil, xEnd: CGFloat? = nil, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedBarPlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedBarPlotContent(data: data) { e in var m = Mark(.bar, x: .points(xStart, xEnd), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
}

@MainActor @preconcurrency public struct VectorizedRectanglePlotContent<Data: RandomAccessCollection>: VectorizedChartContent {
  public typealias Body = Never
  public typealias DataElement = Data.Element
  let data: Data, mark: (Data.Element) -> Mark
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { collectMany(content.data, content.mark, inputs) }
}
public struct RectanglePlot<Content> { let content: Content }
extension RectanglePlot: ChartContent where Content: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { Content._collectChartContent(content: content.content, inputs: inputs) }
}
extension RectanglePlot: VectorizedChartContent where Content: VectorizedChartContent { public typealias DataElement = Content.DataElement }
extension RectanglePlot {
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: PlottableProjection<Data.Element, some Plottable>, width: MarkDimensions<Data.Element> = .automatic, height: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .at(x.field(e)), y: .at(y.field(e))); m.width = width.of(e); m.height = height.of(e); return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil, width: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .at(x.field(e)), y: .points(yStart, yEnd)); m.width = width.of(e); return m }
  }
  public init<Data, Y>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>, width: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .at(x.field(e)), y: .between(yStart.field(e), yEnd.field(e))); m.width = width.of(e); return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: KeyPath<Data.Element, CGFloat>, yEnd: KeyPath<Data.Element, CGFloat>, width: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .at(x.field(e)), y: .points(e[keyPath: yStart], e[keyPath: yEnd])); m.width = width.of(e); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, y: PlottableProjection<Data.Element, some Plottable>, height: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .between(xStart.field(e), xEnd.field(e)), y: .at(y.field(e))); m.height = height.of(e); return m }
  }
  public init<Data>(_ data: Data, xStart: CGFloat? = nil, xEnd: CGFloat? = nil, y: PlottableProjection<Data.Element, some Plottable>, height: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .points(xStart, xEnd), y: .at(y.field(e))); m.height = height.of(e); return m }
  }
  public init<Data>(_ data: Data, xStart: KeyPath<Data.Element, CGFloat>, xEnd: KeyPath<Data.Element, CGFloat>, y: PlottableProjection<Data.Element, some Plottable>, height: MarkDimensions<Data.Element> = .automatic) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .points(e[keyPath: xStart], e[keyPath: xEnd]), y: .at(y.field(e))); m.height = height.of(e); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .between(xStart.field(e), xEnd.field(e)), y: .points(yStart, yEnd)); return m }
  }
  public init<Data, X, Y>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection, X: Plottable, Y: Plottable {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .between(xStart.field(e), xEnd.field(e)), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
  public init<Data, Y>(_ data: Data, xStart: CGFloat? = nil, xEnd: CGFloat? = nil, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .points(xStart, xEnd), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, yStart: KeyPath<Data.Element, CGFloat>, yEnd: KeyPath<Data.Element, CGFloat>) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .between(xStart.field(e), xEnd.field(e)), y: .points(e[keyPath: yStart], e[keyPath: yEnd])); return m }
  }
  public init<Data, Y>(_ data: Data, xStart: KeyPath<Data.Element, CGFloat>, xEnd: KeyPath<Data.Element, CGFloat>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .points(e[keyPath: xStart], e[keyPath: xEnd]), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
  public init<Data>(_ data: Data, xStart: KeyPath<Data.Element, CGFloat>, xEnd: KeyPath<Data.Element, CGFloat>, yStart: KeyPath<Data.Element, CGFloat>, yEnd: KeyPath<Data.Element, CGFloat>) where Content == VectorizedRectanglePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRectanglePlotContent(data: data) { e in var m = Mark(.rectangle, x: .points(e[keyPath: xStart], e[keyPath: xEnd]), y: .points(e[keyPath: yStart], e[keyPath: yEnd])); return m }
  }
}

@MainActor @preconcurrency public struct VectorizedRulePlotContent<Data: RandomAccessCollection>: VectorizedChartContent {
  public typealias Body = Never
  public typealias DataElement = Data.Element
  let data: Data, mark: (Data.Element) -> Mark
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { collectMany(content.data, content.mark, inputs) }
}
public struct RulePlot<Content> { let content: Content }
extension RulePlot: ChartContent where Content: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { Content._collectChartContent(content: content.content, inputs: inputs) }
}
extension RulePlot: VectorizedChartContent where Content: VectorizedChartContent { public typealias DataElement = Content.DataElement }
extension RulePlot {
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: CGFloat? = nil, yEnd: CGFloat? = nil) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .at(x.field(e)), y: .points(yStart, yEnd)); return m }
  }
  public init<Data, Y>(_ data: Data, x: KeyPath<Data.Element, CGFloat>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .point(e[keyPath: x]), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: KeyPath<Data.Element, CGFloat>, yEnd: KeyPath<Data.Element, CGFloat>) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .at(x.field(e)), y: .points(e[keyPath: yStart], e[keyPath: yEnd])); return m }
  }
  public init<Data, Y>(_ data: Data, x: CGFloat? = nil, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .point(x), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
  public init<Data, Y>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .at(x.field(e)), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
  public init<Data>(_ data: Data, xStart: KeyPath<Data.Element, CGFloat>, xEnd: KeyPath<Data.Element, CGFloat>, y: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .points(e[keyPath: xStart], e[keyPath: xEnd]), y: .at(y.field(e))); return m }
  }
  public init<Data>(_ data: Data, xStart: CGFloat? = nil, xEnd: CGFloat? = nil, y: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .points(xStart, xEnd), y: .at(y.field(e))); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, y: KeyPath<Data.Element, CGFloat>) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .between(xStart.field(e), xEnd.field(e)), y: .point(e[keyPath: y])); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, y: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .between(xStart.field(e), xEnd.field(e)), y: .at(y.field(e))); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, y: CGFloat? = nil) where Content == VectorizedRulePlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedRulePlotContent(data: data) { e in var m = Mark(.rule, x: .between(xStart.field(e), xEnd.field(e)), y: .point(y)); return m }
  }
}

@MainActor @preconcurrency public struct VectorizedPointPlotContent<Data: RandomAccessCollection>: VectorizedChartContent {
  public typealias Body = Never
  public typealias DataElement = Data.Element
  let data: Data, mark: (Data.Element) -> Mark
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { collectMany(content.data, content.mark, inputs) }
}
public struct PointPlot<Content> { let content: Content }
extension PointPlot: ChartContent where Content: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { Content._collectChartContent(content: content.content, inputs: inputs) }
}
extension PointPlot: VectorizedChartContent where Content: VectorizedChartContent { public typealias DataElement = Content.DataElement }
extension PointPlot {
  public init<Data>(_ data: Data, x: KeyPath<Data.Element, CGFloat>, y: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedPointPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedPointPlotContent(data: data) { e in var m = Mark(.point, x: .point(e[keyPath: x]), y: .at(y.field(e))); return m }
  }
  public init<Data>(_ data: Data, x: CGFloat? = nil, y: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedPointPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedPointPlotContent(data: data) { e in var m = Mark(.point, x: .point(x), y: .at(y.field(e))); return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: CGFloat? = nil) where Content == VectorizedPointPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedPointPlotContent(data: data) { e in var m = Mark(.point, x: .at(x.field(e)), y: .point(y)); return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedPointPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedPointPlotContent(data: data) { e in var m = Mark(.point, x: .at(x.field(e)), y: .at(y.field(e))); return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: KeyPath<Data.Element, CGFloat>) where Content == VectorizedPointPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedPointPlotContent(data: data) { e in var m = Mark(.point, x: .at(x.field(e)), y: .point(e[keyPath: y])); return m }
  }
}

@MainActor @preconcurrency public struct VectorizedLinePlotContent<Data: RandomAccessCollection>: VectorizedChartContent {
  public typealias Body = Never
  public typealias DataElement = Data.Element
  let data: Data, mark: (Data.Element) -> Mark
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { collectMany(content.data, content.mark, inputs) }
}
public struct LinePlot<Content> { let content: Content }
extension LinePlot: ChartContent where Content: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { Content._collectChartContent(content: content.content, inputs: inputs) }
}
extension LinePlot: VectorizedChartContent where Content: VectorizedChartContent { public typealias DataElement = Content.DataElement }
extension LinePlot {
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedLinePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedLinePlotContent(data: data) { e in var m = Mark(.line, x: .at(x.field(e)), y: .at(y.field(e))); return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: PlottableProjection<Data.Element, some Plottable>, series: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedLinePlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedLinePlotContent(data: data) { e in var m = Mark(.line, x: .at(x.field(e)), y: .at(y.field(e))); m.series = series.field(e); return m }
  }
}

@MainActor @preconcurrency public struct VectorizedAreaPlotContent<Data: RandomAccessCollection>: VectorizedChartContent {
  public typealias Body = Never
  public typealias DataElement = Data.Element
  let data: Data, mark: (Data.Element) -> Mark
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { collectMany(content.data, content.mark, inputs) }
}
public struct AreaPlot<Content> { let content: Content }
extension AreaPlot: ChartContent where Content: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { Content._collectChartContent(content: content.content, inputs: inputs) }
}
extension AreaPlot: VectorizedChartContent where Content: VectorizedChartContent { public typealias DataElement = Content.DataElement }
extension AreaPlot {
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: PlottableProjection<Data.Element, some Plottable>, series: PlottableProjection<Data.Element, some Plottable>, stacking: MarkStackingMethod = .standard) where Content == VectorizedAreaPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedAreaPlotContent(data: data) { e in var m = Mark(.area, x: .at(x.field(e)), y: .at(y.field(e))); m.series = series.field(e); m.stacking = stacking.kind; return m }
  }
  public init<Data>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, y: PlottableProjection<Data.Element, some Plottable>, stacking: MarkStackingMethod = .standard) where Content == VectorizedAreaPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedAreaPlotContent(data: data) { e in var m = Mark(.area, x: .at(x.field(e)), y: .at(y.field(e))); m.stacking = stacking.kind; return m }
  }
  public init<Data, Y>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>) where Content == VectorizedAreaPlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedAreaPlotContent(data: data) { e in var m = Mark(.area, x: .at(x.field(e)), y: .between(yStart.field(e), yEnd.field(e))); return m }
  }
  public init<Data, Y>(_ data: Data, x: PlottableProjection<Data.Element, some Plottable>, yStart: PlottableProjection<Data.Element, Y>, yEnd: PlottableProjection<Data.Element, Y>, series: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedAreaPlotContent<Data>, Data: RandomAccessCollection, Y: Plottable {
    content = VectorizedAreaPlotContent(data: data) { e in var m = Mark(.area, x: .at(x.field(e)), y: .between(yStart.field(e), yEnd.field(e))); m.series = series.field(e); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, y: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedAreaPlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedAreaPlotContent(data: data) { e in var m = Mark(.area, x: .between(xStart.field(e), xEnd.field(e)), y: .at(y.field(e))); return m }
  }
  public init<Data, X>(_ data: Data, xStart: PlottableProjection<Data.Element, X>, xEnd: PlottableProjection<Data.Element, X>, y: PlottableProjection<Data.Element, some Plottable>, series: PlottableProjection<Data.Element, some Plottable>) where Content == VectorizedAreaPlotContent<Data>, Data: RandomAccessCollection, X: Plottable {
    content = VectorizedAreaPlotContent(data: data) { e in var m = Mark(.area, x: .between(xStart.field(e), xEnd.field(e)), y: .at(y.field(e))); m.series = series.field(e); return m }
  }
}

@MainActor @preconcurrency public struct VectorizedSectorPlotContent<Data: RandomAccessCollection>: VectorizedChartContent {
  public typealias Body = Never
  public typealias DataElement = Data.Element
  let data: Data, mark: (Data.Element) -> Mark
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { collectMany(content.data, content.mark, inputs) }
}
public struct SectorPlot<Content> { let content: Content }
extension SectorPlot: ChartContent where Content: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { Content._collectChartContent(content: content.content, inputs: inputs) }
}
extension SectorPlot: VectorizedChartContent where Content: VectorizedChartContent { public typealias DataElement = Content.DataElement }
extension SectorPlot {
  public init<Data>(_ data: Data, angle: PlottableProjection<Data.Element, some Plottable>, innerRadius: MarkDimensions<Data.Element> = .automatic, outerRadius: MarkDimensions<Data.Element> = .automatic, angularInset: CGFloat? = nil) where Content == VectorizedSectorPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedSectorPlotContent(data: data) { e in var m = Mark(.sector); m.angle = angle.field(e); m.inner = innerRadius.of(e); m.outer = outerRadius.of(e); m.inset = angularInset ?? 0; return m }
  }
  public init<Data>(_ data: Data, angle: PlottableProjection<Data.Element, some Plottable>, innerRadius: MarkDimensions<Data.Element> = .automatic, outerRadius: MarkDimensions<Data.Element> = .automatic, angularInset: KeyPath<Data.Element, CGFloat>) where Content == VectorizedSectorPlotContent<Data>, Data: RandomAccessCollection {
    content = VectorizedSectorPlotContent(data: data) { e in var m = Mark(.sector); m.angle = angle.field(e); m.inner = innerRadius.of(e); m.outer = outerRadius.of(e); m.inset = e[keyPath: angularInset]; return m }
  }
}

// MARK: Functions

struct Function {
  enum Kind { case value((Double) -> Double), between((Double) -> (yStart: Double, yEnd: Double)), path((Double) -> (x: Double, y: Double)) }
  let kind: Kind, labels: [Text], domain: ClosedRange<Double>?
  static let count = 400                                                              // UNDOCUMENTED: how many values are asked for

  func fields(_ isX: Bool) -> [Field] { [Field(isX ? labels[0] : labels[1], .number(0))] }
  /// The places in which the function is drawn: what the app said, or all that x shows.
  func range(_ x: Scale?) -> ClosedRange<Double> { domain ?? x.map { min($0.a, $0.b) ... max($0.a, $0.b) } ?? -1 ... 1 }
  private func samples(_ r: ClosedRange<Double>) -> [Double] { (0 ... Function.count).map { r.lowerBound + (r.upperBound - r.lowerBound) * Double($0) / Double(Function.count) } }
  /// For the scales. Of a function that goes to infinity only a part can be shown: UNDOCUMENTED, that between the 2nd and the 98th percent
  /// when the rest is more than ten times as large.
  func numbers(_ isX: Bool, _ x: Scale?) -> [Double]? {
    if case .path(let f) = kind { return samples(domain ?? 0 ... 1).map { let p = f($0); return isX ? p.x : p.y }.filter(\.isFinite) }
    if isX { return domain.map { [$0.lowerBound, $0.upperBound] } }
    var v = samples(range(x)).flatMap { t -> [Double] in switch kind { case .value(let f): return [f(t)]; case .between(let f): let y = f(t); return [y.yStart, y.yEnd]; case .path: return [] } }.filter(\.isFinite).sorted()
    if v.count > 50 { let a = v[v.count / 50], b = v[v.count - 1 - v.count / 50]; if v.last! - v[0] > 10 * (b - a), b > a { v = [a, b] } }
    return v
  }
  /// UNDOCUMENTED: x goes from -1 to 1 when nothing says how far.
  func numbers(_ isX: Bool, said: _ApxDomain?) -> [Double] { if case .exact? = said { return [] }; return isX ? [-1, 1] : [] }

  /// The points of it, in pieces: it is broken where it has no value.
  func points(_ x: Scale) -> [[(Double, Double, Double)]] {
    var all: [[(Double, Double, Double)]] = [[]]
    for t in samples(kindDomain(x)) {
      let p: (Double, Double, Double)
      switch kind { case .value(let f): p = (t, f(t), 0); case .between(let f): let y = f(t); p = (t, y.yEnd, y.yStart); case .path(let f): let q = f(t); p = (q.x, q.y, 0) }
      if p.0.isFinite && p.1.isFinite && p.2.isFinite { all[all.count - 1].append(p) } else if !all.last!.isEmpty { all.append([]) }
    }
    return all.filter { $0.count > 1 }
  }
  private func kindDomain(_ x: Scale) -> ClosedRange<Double> { if case .path = kind { return domain ?? 0 ... 1 }; return range(x) }
}

@MainActor @preconcurrency public struct FunctionLinePlotContent: ChartContent, OneMark {
  public typealias Body = Never
  let mark: Mark
  nonisolated init(_ k: Function.Kind, _ labels: [Text], _ domain: ClosedRange<Double>?) { var m = Mark(.function); m.function = Function(kind: k, labels: labels, domain: domain); m.isFilled = false; mark = m }
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { add(content, inputs) }
}
extension LinePlot where Content == FunctionLinePlotContent {
  public init(x: LocalizedStringKey, y: LocalizedStringKey, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> Double) { content = .init(.value(function), [Text(x), Text(y)], domain) }
  @_disfavoredOverload public init(x: LocalizedStringResource, y: LocalizedStringResource, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> Double) { content = .init(.value(function), [Text(x), Text(y)], domain) }
  @_disfavoredOverload public init(x: Text, y: Text, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> Double) { content = .init(.value(function), [x, y], domain) }
  @_disfavoredOverload public init<S1: StringProtocol, S2: StringProtocol>(x: S1, y: S2, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> Double) { content = .init(.value(function), [Text(x), Text(y)], domain) }
  public init(x: LocalizedStringKey, y: LocalizedStringKey, t: LocalizedStringKey, domain: ClosedRange<Double>, function: @escaping @Sendable (Double) -> (x: Double, y: Double)) { content = .init(.path(function), [Text(x), Text(y), Text(t)], domain) }
  @_disfavoredOverload public init(x: LocalizedStringResource, y: LocalizedStringResource, t: LocalizedStringResource, domain: ClosedRange<Double>, function: @escaping @Sendable (Double) -> (x: Double, y: Double)) { content = .init(.path(function), [Text(x), Text(y), Text(t)], domain) }
  @_disfavoredOverload public init(x: Text, y: Text, t: Text, domain: ClosedRange<Double>, function: @escaping @Sendable (Double) -> (x: Double, y: Double)) { content = .init(.path(function), [x, y, t], domain) }
  @_disfavoredOverload public init<S1: StringProtocol, S2: StringProtocol, S3: StringProtocol>(x: S1, y: S2, t: S3, domain: ClosedRange<Double>, function: @escaping @Sendable (Double) -> (x: Double, y: Double)) { content = .init(.path(function), [Text(x), Text(y), Text(t)], domain) }
}

@MainActor @preconcurrency public struct FunctionAreaPlotContent: ChartContent, OneMark {
  public typealias Body = Never
  let mark: Mark
  nonisolated init(_ k: Function.Kind, _ labels: [Text], _ domain: ClosedRange<Double>?) { var m = Mark(.function); m.function = Function(kind: k, labels: labels, domain: domain); m.isFilled = true; mark = m }
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { add(content, inputs) }
}
extension AreaPlot where Content == FunctionAreaPlotContent {
  public init(x: LocalizedStringKey, y: LocalizedStringKey, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> Double) { content = .init(.value(function), [Text(x), Text(y)], domain) }
  @_disfavoredOverload public init(x: LocalizedStringResource, y: LocalizedStringResource, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> Double) { content = .init(.value(function), [Text(x), Text(y)], domain) }
  @_disfavoredOverload public init(x: Text, y: Text, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> Double) { content = .init(.value(function), [x, y], domain) }
  @_disfavoredOverload public init<S1: StringProtocol, S2: StringProtocol>(x: S1, y: S2, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> Double) { content = .init(.value(function), [Text(x), Text(y)], domain) }
  public init(x: LocalizedStringKey, yStart: LocalizedStringKey, yEnd: LocalizedStringKey, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> (yStart: Double, yEnd: Double)) { content = .init(.between(function), [Text(x), Text(yStart), Text(yEnd)], domain) }
  @_disfavoredOverload public init(x: LocalizedStringResource, yStart: LocalizedStringResource, yEnd: LocalizedStringResource, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> (yStart: Double, yEnd: Double)) { content = .init(.between(function), [Text(x), Text(yStart), Text(yEnd)], domain) }
  @_disfavoredOverload public init(x: Text, yStart: Text, yEnd: Text, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> (yStart: Double, yEnd: Double)) { content = .init(.between(function), [x, yStart, yEnd], domain) }
  @_disfavoredOverload public init<S1: StringProtocol, S2: StringProtocol, S3: StringProtocol>(x: S1, yStart: S2, yEnd: S3, domain: ClosedRange<Double>? = nil, function: @escaping @Sendable (Double) -> (yStart: Double, yEnd: Double)) { content = .init(.between(function), [Text(x), Text(yStart), Text(yEnd)], domain) }
}
