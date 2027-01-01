// What was found in a review of the charts, and the parts that no page of App.swift has.
import Charts
import SwiftUI

// MARK: Scales

/// Logarithmic scales with nothing above zero, or told to begin at zero or below.
struct LogZero: View {
  var body: some View {
    Chart { BarMark(x: .value("x", "a"), y: .value("y", 0)) }.chartYScale(type: .log).frame(width: 300, height: 90)
    Chart([20.0, 200, 700], id: \.self) { PointMark(x: .value("x", $0)) }.chartXScale(domain: 0 ... 1000, type: .log).frame(width: 300, height: 90)
    Chart([20.0, 200, 700], id: \.self) { PointMark(x: .value("x", $0)) }.chartXScale(domain: -10 ... 1000, type: .log).frame(width: 300, height: 90)
    Chart { PointMark(x: .value("x", 5)) }.chartXScale(domain: -10 ... -1, type: .log).frame(width: 300, height: 60)
    Chart { PointMark(x: .value("x", 5)) }.chartXScale(domain: .automatic(dataType: Double.self) { $0 = [0] }, type: .log).frame(width: 300, height: 60)
    Chart { PointMark(x: .value("x", 1)); PointMark(x: .value("x", Double.greatestFiniteMagnitude)); PointMark(x: .value("x", Double.leastNonzeroMagnitude)) }.chartXScale(type: .log).frame(width: 300, height: 60)
    Chart([0.0, 1, 100], id: \.self) { PointMark(x: .value("n", $0), y: .value("y", 1)).symbolSize(by: .value("Size", $0)) }.chartSymbolSizeScale(range: [40, 400], type: .log).frame(width: 300, height: 120)
  }
}
struct Bent: View {
  let e = M_E
  var body: some View {
    Chart([0.0, 1, 8, 27], id: \.self) { PointMark(x: .value("x", $0)) }.chartXScale(domain: 0 ... 27, type: .power(exponent: 1.0 / 3)).frame(width: 300, height: 90)
    Chart([-(e * e - 1), 1 - e, 0, e - 1, e * e - 1], id: \.self) { PointMark(x: .value("x", $0)) }.chartXScale(domain: -(e * e - 1) ... (e * e - 1), type: .symmetricLog).frame(width: 300, height: 90)
    Chart([0, e - 1, e * e - 1], id: \.self) { PointMark(x: .value("x", $0 / 10)) }.chartXScale(domain: 0 ... (e * e - 1) / 10, type: .symmetricLog(slopeAtZero: 10)).frame(width: 300, height: 90)
    Chart([-4.0, 0, 4], id: \.self) { PointMark(x: .value("x", $0)) }.chartXScale(domain: -4 ... 4, type: .squareRoot).frame(width: 300, height: 90)
  }
}
/// Steps that are no short decimal, and what a scale then ends at.
struct Thirds: View {
  @State private var ends = ""
  var body: some View {
    Chart([0.0, 1], id: \.self) { PointMark(x: .value("x", $0)) }.chartXScale(domain: 0 ... 1)
      .chartXAxis { AxisMarks(values: .stride(by: 0.3)) { v in AxisValueLabel { Text(verbatim: "s\(v.as(Double.self)!)") } } }.frame(width: 390, height: 80)
    Chart([0.0, 4], id: \.self) { PointMark(x: .value("x", $0)) }.chartXScale(domain: 0 ... 4)
      .chartXAxis { AxisMarks(values: .stride(by: 1.1)) { v in AxisValueLabel { Text(verbatim: "t\(v.as(Double.self)!)") } } }.frame(width: 390, height: 80)
    Chart { PointMark(x: .value("x", 0.27)) }
      .chartXAxis { AxisMarks(values: .stride(by: 0.1)) }
      .chartOverlay { p in Color.clear.onAppear { ends = "ends \(p.xDomain(dataType: Double.self))" } }.frame(width: 300, height: 80)
    Text(ends)
  }
}
/// The clock is put forward on 8 March 2026 in New York, and back on 1 November.
struct Clock: View {
  let there: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
  func at(_ m: Int, _ d: Int, _ h: Int = 0) -> Date { there.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
  func hours(_ d: [Date]) -> String { d.map { "\(there.component(.day, from: $0))/\(there.component(.hour, from: $0))" }.joined(separator: " ") }
  var body: some View {
    Chart([at(3, 7), at(3, 10)], id: \.self) { PointMark(x: .value("t", $0)) }
      .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 12, calendar: there)) { v in AxisValueLabel(collisionResolution: .disabled) { let d = v.as(Date.self)!; Text("h\(there.component(.day, from: d)).\(there.component(.hour, from: d))").font(.system(size: 8)) } } }
      .frame(width: 390, height: 80)
    Text("spring " + hours(DateBins(unit: .hour, by: 6, range: at(3, 8, 1) ... at(3, 9, 1), calendar: there).thresholds)).font(.caption)
    Text("autumn " + hours(DateBins(unit: .hour, by: 2, range: at(11, 1) ... at(11, 1, 6), calendar: there).thresholds)).font(.caption)
    Text("one by one " + hours(DateBins(unit: .hour, range: at(11, 1) ... at(11, 1, 3), calendar: there).thresholds)).font(.caption)
    Text("fives " + hours(DateBins(unit: .hour, by: 5, range: at(5, 1) ... at(5, 2, 3), calendar: there).thresholds)).font(.caption)
  }
}

// MARK: Bins

/// Types of SwiftUI in the places of a chart's own: a shape as the symbol, a color's gradient as the range of a scale; and a
/// bin as what it is, a range that takes a part of an array.
struct Styles: View {
  let bins = NumberBins(thresholds: [0, 2, 5])
  let words = ["a", "b", "c", "d", "e", "f"]
  var body: some View {
    Chart {
      PointMark(x: .value("x", 1), y: .value("y", 1)).symbol(Circle()).symbolSize(2000)
    }.chartXScale(domain: 0 ... 2).chartYScale(domain: 0 ... 2).frame(width: 300, height: 200)
    Chart([0.0, 1], id: \.self) { BarMark(x: .value("x", "x\($0)"), y: .value("y", 1)).foregroundStyle(by: .value("Heat", $0)) }
      .chartForegroundStyleScale(domain: 0 ... 1, range: Color.red.gradient).frame(width: 300, height: 200)
    Text("bins \(bins.map { words[$0].joined() }.joined(separator: " ")) \(bins == NumberBins(thresholds: [0, 2, 5]))")
  }
}
struct Whole: View {
  func isGood<V>(_ b: NumberBins<V>, _ r: ClosedRange<V>) -> String {
    let i = b.index(for: r.lowerBound), j = b.index(for: r.upperBound)
    return i == 0 && j == b.count - 1 && b[i].contains(r.lowerBound) && b[j].contains(r.upperBound) ? "good" : "\(i) \(j) of \(b.count)"
  }
  func isGood(_ b: DateBins, _ r: ClosedRange<Date>) -> String {
    let i = b.index(for: r.lowerBound), j = b.index(for: r.upperBound)
    return i == 0 && j == b.count - 1 ? "good" : "\(i) \(j) of \(b.count)"
  }
  var body: some View {
    VStack(alignment: .leading) {
      let a = NumberBins(range: 0 ... 10, count: 3)
      Text("a \(a.thresholds) \(a.count) \(isGood(a, 0 ... 10))")
      let b = NumberBins(range: 0 ... 5, count: 10)
      Text("b \(b.thresholds) \(isGood(b, 0 ... 5))")
      let c = NumberBins(range: UInt8(0) ... 255)
      Text("c \(c.thresholds) \(isGood(c, 0 ... 255))").font(.caption2)
      let d = NumberBins(data: [Int8(-128), 3, 127], desiredCount: 4)
      Text("d \(d.thresholds) \(isGood(d, -128 ... 127))")
      let e = NumberBins(range: Int8.min ... Int8.max, count: 2)
      Text("e \(e.thresholds) \(isGood(e, Int8.min ... Int8.max))")
      let f = NumberBins(size: UInt8(100), range: 0 ... 255)
      Text("f \(f.thresholds) \(isGood(f, 0 ... 255))")
      let g = NumberBins(data: [0, 0.1 + 0.2], desiredCount: 3)
      Text("g \(isGood(g, 0 ... 0.1 + 0.2)) \(g.count)")
      let h = NumberBins(range: 0.0 ... 60000, desiredCount: 20000)
      Text("h \(isGood(h, 0 ... 60000)) \(h.count > 10000)")
      let year = day(1, 1) ... day(12, 31, 5), k = DateBins(unit: .hour, range: year, calendar: calendar)
      Text("k \(k.count) \(isGood(k, year))")
      let m = NumberBins(range: 7 ... 7, count: 3)
      Text("m \(m.index(for: 7)) \(m[0].contains(7))")
      Text("n \(NumberBins(data: [-1e308, 1e308]).count > 0)")
    }.font(.caption)
  }
}

// MARK: Much, and what is no number

struct Long: View {
  @State private var x = 0
  @State private var made = Made()
  final class Made { var count = 0 }
  var body: some View {
    Chart([0, 1, 50, 60_000, 99_999], id: \.self) { BarMark(x: .value("n", $0), y: .value("v", 3), width: 4) }
      .chartXScale(domain: 0 ... 100_000).chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 50).chartScrollPosition(x: $x)
      .chartXAxis { AxisMarks { v in let _ = made.count += 1; AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self)!) #\(v.index)").font(.system(size: 9)) } } }
      .frame(width: 300, height: 130)
    HStack { Button("Far") { x = 60_000 }; Button("Asked") { print("asked for \(made.count) marks") }; Text("x is \(x)") }
    Chart([day(1, 1), day(9, 1)], id: \.self) { PointMark(x: .value("t", $0), y: .value("v", 1)) }
      .chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 3600).chartScrollPosition(initialX: day(3, 5, 7))
      .chartXAxis { AxisMarks(values: .stride(by: .minute, count: 15, calendar: calendar)) { v in AxisGridLine(); AxisValueLabel { let d = v.as(Date.self)!; Text("\(calendar.component(.day, from: d)).\(calendar.component(.hour, from: d)).\(calendar.component(.minute, from: d))").font(.system(size: 9)) } } }
      .frame(width: 300, height: 100)
    Chart([0, 30_000], id: \.self) { PointMark(x: .value("n", $0), y: .value("v", 1)) }.chartXAxis { AxisMarks(values: .stride(by: 1)) }.frame(width: 300, height: 100)
    Chart(0 ..< 400, id: \.self) { BarMark(x: .value("v", $0 % 5 + 1), y: .value("n", $0 == 77 ? "the longest name" : "r\($0)")) }
      .chartScrollableAxes(.vertical).chartYVisibleDomain(length: 6).chartScrollPosition(initialY: "r200").frame(width: 300, height: 130)
  }
}
/// How long it takes to work out charts of many values, of 36,000 or a quarter of that: `n` is another one with each tap.
struct Heavy: View {
  @State private var n = 0
  @State private var size = 4
  @State private var start = Date()
  var body: some View {
    HStack { Button("Again") { again(4) }; Button("Fewer") { again(1) } }
    Text("try \(n)")
    Chart(0 ..< size * 5000, id: \.self) { AreaMark(x: .value("n", $0), y: .value("v", ($0 + n) % 100)) }.frame(width: 300, height: 120)
      .chartOverlay { _ in Color.clear.onChange(of: n) { _, _ in report("an area") } }
    Chart(0 ..< size * 1000, id: \.self) { i in AreaMark(x: .value("n", i / 4), y: .value("v", i % 100), stacking: .normalized).foregroundStyle(by: .value("s", "s\(i % 4)")) }.frame(width: 300, height: 120)
    // Most of them have the same id.
    Chart((0 ..< size * 3000).map { $0 % 100 == 0 ? $0 + n : 0 }, id: \.self) { LineMark(x: .value("n", $0), y: .value("v", 1)) }.frame(width: 300, height: 120)
  }
  func again(_ s: Int) { size = s; start = Date(); n += 1 }
  func report(_ what: String) { let s = start; DispatchQueue.main.async { print("\(what) try \(n) of \(size * 9000) marks took \(Int(Date().timeIntervalSince(s) * 1000)) ms") } }
}
struct NoNumbers: View {
  func bars(_ m: MarkStackingMethod) -> some View {
    Chart { BarMark(x: .value("s", "a"), y: .value("v", Double.nan), stacking: m); BarMark(x: .value("s", "a"), y: .value("v", 5), stacking: m).foregroundStyle(.red); BarMark(x: .value("s", "a"), y: .value("v", Double.infinity), stacking: m); BarMark(x: .value("s", "a"), y: .value("v", 5), stacking: m).foregroundStyle(.green) }.frame(width: 180, height: 110)
  }
  func areas(_ m: MarkStackingMethod) -> some View {
    Chart {
      ForEach(0 ..< 5, id: \.self) { AreaMark(x: .value("x", $0), y: .value("v", $0 == 0 || $0 == 2 ? .nan : 4.0), series: .value("s", "low"), stacking: m).foregroundStyle(.red) }
      ForEach(0 ..< 5, id: \.self) { AreaMark(x: .value("x", $0), y: .value("v", 4), series: .value("s", "high"), stacking: m).foregroundStyle(.green) }
    }.frame(width: 180, height: 110)
  }
  var body: some View {
    HStack { bars(.standard); bars(.normalized) }
    HStack { bars(.center); areas(.standard) }
    HStack { areas(.normalized); areas(.center) }
    Chart { SectorMark(angle: .value("a", Double.nan)); SectorMark(angle: .value("a", 1)).foregroundStyle(.red); SectorMark(angle: .value("a", Double.infinity)); SectorMark(angle: .value("a", 1)).foregroundStyle(.green) }.frame(width: 120, height: 120)
  }
}

// MARK: Gestures, selection, scrolling

struct Touches: View {
  @State private var said = "none"
  @State private var there = "none"
  var body: some View {
    GeometryReader { g in
      Chart(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)) }
        .chartGesture { proxy in
          _ = g[proxy.plotAreaFrame]  // it is there at once
          return DragGesture(minimumDistance: 0).onChanged { v in
            let f = g[proxy.plotFrame!]
            said = "dragged \(proxy.value(atX: v.location.x, as: Int.self)!) \(f.size == proxy.plotSize) \(Int(f.minX)) \(Int(f.minY))"
          }
        }
    }.frame(width: 300, height: 180)
    Text(said)
    GeometryReader { g in
      Chart(0 ..< 60, id: \.self) { BarMark(x: .value("n", $0), y: .value("v", $0 % 7 + 1), width: 10) }
        .chartXScale(domain: 0 ... 60).chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 12).chartScrollPosition(initialX: 20)
        .chartGesture { proxy in SpatialTapGesture().onEnded { v in there = "tapped \(proxy.value(atX: v.location.x, as: Int.self)!) \(Int(g[proxy.plotFrame!].minX)) \(Int(g[proxy.plotContainerFrame!].minX))" } }
    }.frame(width: 300, height: 180)
    Text(there)
  }
}
struct SelectionY: View {
  @State private var height: Double?
  @State private var shop: String?
  @State private var heights: ClosedRange<Double>?
  var body: some View {
    Chart(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)) }.chartYScale(domain: 0 ... 10).chartYSelection(value: $height).frame(width: 300, height: 180)
      .onChange(of: height) { _, h in print("height \(h.map { String(Int($0.rounded())) } ?? "nil")") }
    Chart(sales) { BarMark(x: .value("Sold", $0.count), y: .value("Shop", $0.shop)) }.chartYSelection(value: $shop).frame(width: 300, height: 180)
      .onChange(of: shop) { _, s in print("row \(s ?? "nil")") }
    Chart(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)) }.chartYScale(domain: 0 ... 10).chartYSelection(range: $heights).frame(width: 300, height: 180)
    Text(heights.map { "from \(Int($0.lowerBound.rounded())) to \(Int($0.upperBound.rounded()))" } ?? "no heights")
  }
}
struct Days: View {
  @State private var x = day(3, 4)
  @State private var months = day(1, 1)
  func chart(_ b: Binding<Date>, _ days: Int, _ how: ValueAlignedChartScrollTargetBehavior) -> some View {
    Chart(0 ..< 90, id: \.self) { BarMark(x: .value("d", day(1, 1).addingTimeInterval(Double($0) * 86400), unit: .day, calendar: calendar), y: .value("v", $0 % 7 + 1)) }
      .chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 86400 * days).chartScrollPosition(x: b).chartScrollTargetBehavior(how).frame(width: 300, height: 180)
  }
  func said(_ d: Date) -> String { let c = calendar.dateComponents([.month, .day, .hour, .minute], from: d); return "\(c.month!)-\(c.day!) \(c.hour!):\(c.minute!)" }
  var body: some View {
    chart($x, 10, .valueAligned(matching: DateComponents(calendar: calendar, hour: 0)))
    Text("day " + said(x))
    chart($months, 20, .valueAligned(matching: DateComponents(calendar: calendar, hour: 0), majorAlignment: .matching(DateComponents(calendar: calendar, day: 1))))
    Text("month " + said(months))
  }
}

// MARK: Looks and plots

struct Looks: View {
  var body: some View {
    let three = [("one", 1.0), ("two", 2), ("three", 3)]
    Chart(three, id: \.0) { PointMark(x: .value("n", $0.0), y: .value("v", 1)).symbol(by: .value("Kind", $0.0)).symbolSize(400) }
      .chartSymbolScale(["one": BasicChartSymbolShape.square, "two": .circle, "three": .diamond]).frame(width: 300, height: 120)
    Chart(three, id: \.0) { PointMark(x: .value("n", $0.0), y: .value("v", 1)).symbol(by: .value("Kind", $0.0)).symbolSize(400) }
      .chartSymbolScale(domain: ["three", "two", "one"], range: [BasicChartSymbolShape.square, .circle, .diamond]).frame(width: 300, height: 120)
    Chart(three, id: \.0) { t in ForEach(0 ..< 2, id: \.self) { LineMark(x: .value("x", $0), y: .value("v", t.1), series: .value("s", t.0)).lineStyle(by: .value("Kind", t.0)) } }
      .chartLineStyleScale(["one": StrokeStyle(lineWidth: 2), "two": StrokeStyle(lineWidth: 8), "three": StrokeStyle(lineWidth: 4, dash: [10, 10])])
      .chartXAxis(.hidden).chartYAxis(.hidden).frame(width: 300, height: 120)
    Chart(three, id: \.0) { PointMark(x: .value("n", $0.0), y: .value("v", 1)).symbolSize(by: .value("Size", $0.1)) }
      .chartSymbolSizeScale(domain: 1 ... 3, range: 100 ... 900).frame(width: 300, height: 120)
    Chart(three, id: \.0) { PointMark(x: .value("n", $0.0), y: .value("v", 1)).symbolSize(by: .value("Kind", $0.0)) }
      .chartSymbolSizeScale(["one": 900, "two": 400, "three": 100]).frame(width: 300, height: 120)
  }
}
struct Cell: Identifiable { var column: Int, row: Int, color: Color; var part = 1.0, name = ""; var id: Int { column * 10 + row }; var right: Int { column + 1 }; var top: Int { row + 1 } }
struct MorePlots: View {
  let cells = (0 ..< 4).map { Cell(column: $0 % 2, row: $0 / 2, color: $0 == 0 ? .red : $0 == 3 ? .green : .blue, name: "c\($0)") }
  let parts = [Cell(column: 0, row: 0, color: .red, part: 2, name: "half"), Cell(column: 1, row: 0, color: .green, name: "quarter"), Cell(column: 2, row: 0, color: .orange, name: "last")]
  var body: some View {
    Chart { RectanglePlot(cells, x: .value("Column", \.column), y: .value("Row", \.row), width: .fixed(40), height: .fixed(30)).foregroundStyle(\.color) }.frame(width: 300, height: 140)
    Chart { RectanglePlot(cells.prefix(1), xStart: .value("a", \.column), xEnd: .value("b", \.right), yStart: .value("c", \.row), yEnd: .value("d", \.top)).foregroundStyle(.orange) }.chartXScale(domain: 0 ... 2).chartYScale(domain: 0 ... 2).frame(width: 300, height: 140)
    Chart { SectorPlot(parts, angle: .value("Part", \.part)).foregroundStyle(\.color) }.frame(width: 160, height: 160)
    Chart { SectorPlot(parts, angle: .value("Part", \.part), innerRadius: .ratio(0.5), angularInset: 2).foregroundStyle(by: .value("Name", \.name)) }.frame(width: 160, height: 190)
  }
}
/// Annotations that the scale makes room for.
struct Room: View {
  var body: some View {
    Chart(sales) { s in
      BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)).annotation(overflowResolution: .init(y: .padScale)) { Text("tall \(Int(s.count))").frame(height: 40).background(.yellow) }
    }.chartYScale(domain: 0 ... 9).frame(width: 300, height: 200)
    Chart(sales) { s in BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)) }.chartYScale(domain: 0 ... 9).frame(width: 300, height: 200)
    Chart(sales) { s in
      BarMark(x: .value("Sold", s.count), y: .value("Shop", s.shop)).annotation(position: .trailing, overflowResolution: .init(x: .padScale)) { Text("a wide one \(Int(s.count))").font(.caption2).background(.yellow) }
    }.chartXScale(domain: 0 ... 9).frame(width: 300, height: 150)
  }
}
