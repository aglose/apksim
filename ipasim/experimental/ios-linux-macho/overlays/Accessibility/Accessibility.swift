// The initializers and properties that Swift has instead of those with NSNumber and AXDataPointValue, by the documentation.
@_exported import Accessibility
import Foundation

extension AXDataPoint {
  public enum Value { case number(Double), category(String) }
  @nonobjc public convenience init(x: Double, y: Double? = nil, additionalValues: [AXDataPoint.Value] = [], label: String? = nil) { self.init(.init(number: x), y, additionalValues, label) }
  @nonobjc public convenience init(x: String, y: Double? = nil, additionalValues: [AXDataPoint.Value] = [], label: String? = nil) { self.init(.init(category: x), y, additionalValues, label) }
  @nonobjc private convenience init(_ x: AXDataPointValue, _ y: Double?, _ more: [Value], _ label: String?) {
    self.init(__x: x, y: y.map { AXDataPointValue(number: $0) }, additionalValues: more.map { switch $0 { case .number(let n): return AXDataPointValue(number: n); case .category(let c): return AXDataPointValue(category: c) } }, label: label)
  }
}
extension AXNumericDataAxisDescriptor {
  @nonobjc public convenience init(title: String, range: ClosedRange<Double>, gridlinePositions: [Double], valueDescriptionProvider: @escaping (Double) -> String) {
    self.init(__title: title, lowerBound: range.lowerBound, upperBound: range.upperBound, gridlinePositions: gridlinePositions.map { NSNumber(value: $0) }, valueDescriptionProvider: valueDescriptionProvider)
  }
  @nonobjc public convenience init(attributedTitle: NSAttributedString, range: ClosedRange<Double>, gridlinePositions: [Double], valueDescriptionProvider: @escaping (Double) -> String) {
    self.init(__attributedTitle: attributedTitle, lowerBound: range.lowerBound, upperBound: range.upperBound, gridlinePositions: gridlinePositions.map { NSNumber(value: $0) }, valueDescriptionProvider: valueDescriptionProvider)
  }
  @nonobjc public var range: ClosedRange<Double> { get { __lowerBound...max(__lowerBound, __upperBound) } set { __lowerBound = newValue.lowerBound; __upperBound = newValue.upperBound } }
  @nonobjc public var gridlinePositions: [Double] { get { __gridlinePositions.map(\.doubleValue) } set { __gridlinePositions = newValue.map { NSNumber(value: $0) } } }
}
extension AXChartDescriptor {
  @nonobjc public convenience init(title: String? = nil, summary: String? = nil, xAxis: any AXDataAxisDescriptor, yAxis: AXNumericDataAxisDescriptor? = nil, additionalAxes: [any AXDataAxisDescriptor] = [], series: [AXDataSeriesDescriptor]) {
    self.init(__title: title, summary: summary, xAxisDescriptor: xAxis, yAxisDescriptor: yAxis, additionalAxes: additionalAxes, series: series)
  }
  @nonobjc public convenience init(attributedTitle: NSAttributedString?, summary: String? = nil, xAxis: any AXDataAxisDescriptor, yAxis: AXNumericDataAxisDescriptor? = nil, additionalAxes: [any AXDataAxisDescriptor] = [], series: [AXDataSeriesDescriptor]) {
    self.init(__attributedTitle: attributedTitle, summary: summary, xAxisDescriptor: xAxis, yAxisDescriptor: yAxis, additionalAxes: additionalAxes, series: series)
  }
  @nonobjc public var additionalAxes: [any AXDataAxisDescriptor] { get { __additionalAxes ?? [] } set { __additionalAxes = newValue } }
}
