// Swift Charts, from iOS 16. In a file of its own, since its `Plot`s and marks have names that others have too.
import Charts
import SwiftUI

@available(iOS 16.0, *) @MainActor @_transparent private func content<C: ChartContent>(@ChartContentBuilder _ content: () -> C) -> C { content() }
@available(iOS 16.0, *) @MainActor @_transparent private func marks<M: AxisMark>(@AxisMarkBuilder _ content: () -> M) -> M { content() }
@inline(never) private func opaque(_ x: Bool) -> Bool { x }

@available(iOS 16.0, *) @MainActor func chartTypes() {
    type("MarkDimension", MarkDimension.self)
    type("MarkStackingMethod", MarkStackingMethod.self)
    type("InterpolationMethod", InterpolationMethod.self)
    type("AnyChartContent", AnyChartContent.self)
    type("AnyAxisMark", AnyAxisMark.self)
    type("AnyAxisContent", AnyAxisContent.self)
    type("AnyChartSymbolShape", AnyChartSymbolShape.self)
    type("BuilderConditional<AnyChartContent, AnyChartContent>", BuilderConditional<AnyChartContent, AnyChartContent>.self)
    type("BuilderConditional<AnyAxisMark, AnyAxisMark>", BuilderConditional<AnyAxisMark, AnyAxisMark>.self)
    type("PlottableValue<Double>", PlottableValue<Double>.self)
    type("BasicChartSymbolShape", BasicChartSymbolShape.self)
    type("ChartProxy", ChartProxy.self)
    type("AxisValue", AxisValue.self)
    type("NumberBins<Double>", NumberBins<Double>.self)
    type("DateBins", DateBins.self)
    type("ChartBinRange<Double>", ChartBinRange<Double>.self)
    type("AutomaticScaleDomain", AutomaticScaleDomain.self)
    type("ScaleType", ScaleType.self)
    type("AnnotationPosition", AnnotationPosition.self)
    type("AxisMarkPosition", AxisMarkPosition.self)
    type("AxisMarkPreset", AxisMarkPreset.self)
    type("AxisMarkValues", AxisMarkValues.self)
    type("BarMark", BarMark.self)
    type("LineMark", LineMark.self)
    type("AxisGridLine", AxisGridLine.self)
    type("AxisTick", AxisTick.self)
}

@available(iOS 16.0, *) @MainActor func chartValues() {
    value("MarkDimension.automatic") { bytes(MarkDimension.automatic) }
    value("MarkDimension.fixed(11)") { bytes(MarkDimension.fixed(11)) }
    value("MarkDimension.inset(13)") { bytes(MarkDimension.inset(13)) }
    value("MarkDimension.ratio(0.25)") { bytes(MarkDimension.ratio(0.25)) }
    value("17 as MarkDimension") { bytes(17 as MarkDimension) }
    value("2.5 as MarkDimension") { bytes(2.5 as MarkDimension) }
    value("MarkStackingMethod.standard") { bytes(MarkStackingMethod.standard) }
    value("MarkStackingMethod.normalized") { bytes(MarkStackingMethod.normalized) }
    value("MarkStackingMethod.center") { bytes(MarkStackingMethod.center) }
    value("MarkStackingMethod.unstacked") { bytes(MarkStackingMethod.unstacked) }
    value("InterpolationMethod.linear") { bytes(InterpolationMethod.linear) }
    value("InterpolationMethod.monotone") { bytes(InterpolationMethod.monotone) }
    value("InterpolationMethod.stepStart") { bytes(InterpolationMethod.stepStart) }
    value("InterpolationMethod.stepCenter") { bytes(InterpolationMethod.stepCenter) }
    value("InterpolationMethod.stepEnd") { bytes(InterpolationMethod.stepEnd) }
    value("InterpolationMethod.cardinal") { bytes(InterpolationMethod.cardinal) }
    value("InterpolationMethod.cardinal(tension: 0.25)") { bytes(InterpolationMethod.cardinal(tension: 0.25)) }
    value("InterpolationMethod.catmullRom") { bytes(InterpolationMethod.catmullRom) }
    value("InterpolationMethod.catmullRom(alpha: 0.25)") { bytes(InterpolationMethod.catmullRom(alpha: 0.25)) }
    // What the builders make of the types above, whose sizes the app knows.
    value("nothing in a chart") { bytes(content {}) }
    value("two in a chart") { bytes(content { AnyChartContent(RuleMark(x: .value("x", 11))); AnyChartContent(RuleMark(x: .value("x", 13))) }) }
    value("the first of two in a chart") { bytes(content { if opaque(true) { AnyChartContent(RuleMark(x: .value("x", 11))) } else { AnyChartContent(RuleMark(x: .value("x", 13))) } }) }
    value("the second of two in a chart") { bytes(content { if opaque(false) { AnyChartContent(RuleMark(x: .value("x", 11))) } else { AnyChartContent(RuleMark(x: .value("x", 13))) } }) }
    value("one that is there in a chart") { bytes(content { if opaque(true) { AnyChartContent(RuleMark(x: .value("x", 11))) } }) }
    value("one that is not there in a chart") { bytes(content { if opaque(false) { AnyChartContent(RuleMark(x: .value("x", 11))) } }) }
    value("AnyChartContent(RuleMark)") { bytes(AnyChartContent(RuleMark(x: .value("x", 11)))) }
    value("AnyChartContent(erasing: RuleMark)") { bytes(AnyChartContent(erasing: RuleMark(x: .value("x", 11)))) }
    value("AnyAxisMark(AxisGridLine())") { bytes(AnyAxisMark(AxisGridLine())) }
    value("AnyAxisMark(erasing: AxisGridLine())") { bytes(AnyAxisMark(erasing: AxisGridLine())) }
    value("two marks of an axis") { bytes(marks { AnyAxisMark(AxisGridLine()); AnyAxisMark(AxisTick()) }) }
    value("AnyAxisContent(AxisMarks())") { bytes(AnyAxisContent(AxisMarks())) }
    value("AnyAxisContent(erasing: AxisMarks())") { bytes(AnyAxisContent(erasing: AxisMarks())) }
    value("AnyChartSymbolShape(.circle)") { bytes(AnyChartSymbolShape(BasicChartSymbolShape.circle)) }
    value("BasicChartSymbolShape.circle") { bytes(BasicChartSymbolShape.circle) }
    value("BasicChartSymbolShape.circle.strokeBorder(lineWidth: 11)") { bytes(BasicChartSymbolShape.circle.strokeBorder(lineWidth: 11)) }
}
