// Charts through the public API. A page for each, opened by its name in a URL: checkcharts://Bars.
import Charts
import SwiftUI

@main
struct CheckChartsApp: App {
  init() { setvbuf(stdout, nil, _IOLBF, 0) }  // check.py reads what is printed
  var body: some Scene { WindowGroup { Pages() } }
}
struct Pages: View {
  @State private var page = "none"
  var body: some View {
    VStack(spacing: 0) {
      Text("page \(page)").font(.caption)
      switch page {
      case "Bars": Bars()
      case "Lying": Lying()
      case "Stacks": Stacks()
      case "Lines": Lines()
      case "Curves": Curves()
      case "Areas": Areas()
      case "Points": Points()
      case "Rules": Rules()
      case "Heat": Heat()
      case "Sectors": Sectors()
      case "Dates": Dates()
      case "Axes": Axes()
      case "Titles": Titles()
      case "Scales": Scales()
      case "Notes": Notes()
      case "Effects": Effects()
      case "Proxy": Proxy()
      case "Selection": Selection()
      case "Scrolling": Scrolling()
      case "Changing": Changing()
      case "Turned": Turned()
      case "Spoken": Spoken()
      case "Plots": Plots()
      case "Functions": Functions()
      case "Own": Own()
      case "Bins": Bins()
      case "Odd": Odd()
      case "Many": Many()
      case "Gaps": Gaps()
      default: MorePages(page: page)
      }
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity)
    .onOpenURL { page = $0.host ?? "none" }
  }
}

struct MorePages: View {
  let page: String
  var body: some View {
    switch page {
    case "LogZero": LogZero()
    case "Whole": Whole()
    case "Styles": Styles()
    case "Long": Long()
    case "Heavy": Heavy()
    case "NoNumbers": NoNumbers()
    case "Clock": Clock()
    case "Thirds": Thirds()
    case "Touches": Touches()
    case "MorePlots": MorePlots()
    case "Bent": Bent()
    case "Looks": Looks()
    case "SelectionY": SelectionY()
    case "Days": Days()
    case "Room": Room()
    default: Text("none")
    }
  }
}

struct Sale: Identifiable { let id = UUID(); var shop: String, kind: String, count: Double }
let sales = [Sale(shop: "North", kind: "Tea", count: 5), Sale(shop: "South", kind: "Tea", count: 9), Sale(shop: "West", kind: "Tea", count: 7)]
let more = [("North", "Tea", 4.0), ("South", "Tea", 2.0), ("North", "Cake", 3.0), ("South", "Cake", 6.0), ("North", "Bread", 5.0), ("South", "Bread", -3.0)].map { Sale(shop: $0.0, kind: $0.1, count: $0.2) }

// MARK: Bars

struct Bars: View {
  var body: some View {
    Chart(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)) }.frame(width: 300, height: 200)
    Chart(sales, id: \.shop) { s in
      BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count), width: .fixed(20)).foregroundStyle(.red).cornerRadius(6)
    }.frame(width: 300, height: 200)
  }
}
struct Lying: View {
  var body: some View {
    Chart(sales) { BarMark(x: .value("Sold", $0.count), y: .value("Shop", $0.shop)) }.frame(width: 300, height: 150)
    Chart {  // two bars in one row, and intervals
      BarMark(xStart: .value("From", 0), xEnd: .value("To", 15), y: .value("Job", "One"))
      BarMark(xStart: .value("From", 5), xEnd: .value("To", 25), y: .value("Job", "Two")).foregroundStyle(.green)
      BarMark(xStart: .value("From", 20), xEnd: .value("To", 35), y: .value("Job", "One")).foregroundStyle(.red)
    }.frame(width: 300, height: 150)
    Chart(more.prefix(5)) { BarMark(x: .value("Sold", $0.count)).foregroundStyle(by: .value("Kind", $0.kind)) }.frame(width: 300, height: 100)  // one direction
  }
}
struct Stacks: View {
  var body: some View {
    Chart(more) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)).foregroundStyle(by: .value("Kind", $0.kind)) }.frame(width: 300, height: 170)
    Chart(more.prefix(5)) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count), stacking: .normalized).foregroundStyle(by: .value("Kind", $0.kind)) }.frame(width: 300, height: 170)
    Chart(more) { s in
      BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)).foregroundStyle(by: .value("Kind", s.kind)).position(by: .value("Kind", s.kind))
    }.frame(width: 300, height: 170)
  }
}

// MARK: Lines

struct Reading: Identifiable { var id: String { "\(place)\(at)" }; var place: String, at: Int, value: Double }
let readings = (0 ... 6).map { Reading(place: "Hill", at: $0, value: [2, 6, 3, 8, 5, 9, 7][$0]) } + (0 ... 6).map { Reading(place: "Lake", at: $0, value: [1, 2, 4, 3, 2, 4, 3][$0]) }
struct Lines: View {
  var body: some View {
    Chart(readings) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)).foregroundStyle(by: .value("Place", $0.place)) }.frame(width: 300, height: 170)
    Chart(readings) { r in
      LineMark(x: .value("Hour", r.at), y: .value("Height", r.value)).foregroundStyle(by: .value("Place", r.place)).symbol(by: .value("Place", r.place))
    }.frame(width: 300, height: 170)
    Chart(readings) { r in
      LineMark(x: .value("Hour", r.at), y: .value("Height", r.value), series: .value("Place", r.place)).lineStyle(by: .value("Place", r.place))
    }.chartXAxis(.hidden).chartYAxis(.hidden).frame(width: 300, height: 170)
  }
}
struct Curves: View {
  let ways: [(String, InterpolationMethod)] = [("linear", .linear), ("monotone", .monotone), ("cardinal", .cardinal), ("catmullRom", .catmullRom), ("start", .stepStart), ("center", .stepCenter), ("end", .stepEnd)]
  var body: some View {
    LazyVGrid(columns: [GridItem(), GridItem()]) {
      ForEach(ways, id: \.0) { w in
        VStack(spacing: 0) {
          Text(w.0).font(.caption2)
          Chart(readings.prefix(7)) { r in
            LineMark(x: .value("Hour", r.at), y: .value("Height", r.value)).interpolationMethod(w.1)
            PointMark(x: .value("Hour", r.at), y: .value("Height", r.value)).symbolSize(12).foregroundStyle(.red)
          }.chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 110)
        }
      }
    }
  }
}
struct Areas: View {
  func chart(_ m: MarkStackingMethod) -> some View {
    Chart(readings) { AreaMark(x: .value("Hour", $0.at), y: .value("Height", $0.value), stacking: m).foregroundStyle(by: .value("Place", $0.place)) }.frame(width: 300, height: 140)
  }
  var body: some View {
    chart(.standard); chart(.normalized); chart(.center)
    Chart(readings.prefix(7)) { r in
      AreaMark(x: .value("Hour", r.at), yStart: .value("Low", r.value - 1), yEnd: .value("High", r.value + 1)).interpolationMethod(.monotone).opacity(0.3)
      LineMark(x: .value("Hour", r.at), y: .value("Height", r.value)).interpolationMethod(.monotone)
    }.frame(width: 300, height: 140)
  }
}

// MARK: Points, rules, rectangles, sectors

struct Points: View {
  let shapes: [(String, BasicChartSymbolShape)] = [("circle", .circle), ("square", .square), ("triangle", .triangle), ("diamond", .diamond), ("pentagon", .pentagon), ("plus", .plus), ("cross", .cross), ("asterisk", .asterisk)]
  var body: some View {
    Chart { ForEach(shapes, id: \.0) { s in PointMark(x: .value("Name", s.0), y: .value("Row", 1)).symbol(s.1).symbolSize(300); PointMark(x: .value("Name", s.0), y: .value("Row", 2)).symbol(s.1.strokeBorder(lineWidth: 2)).symbolSize(300) } }.frame(width: 370, height: 170)
    Chart(more) { PointMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)).symbol(by: .value("Kind", $0.kind)).foregroundStyle(by: .value("Kind", $0.kind)) }.frame(width: 300, height: 170)
    Chart(readings.prefix(7)) { r in
      PointMark(x: .value("Hour", r.at), y: .value("Height", r.value)).symbolSize(by: .value("Height", r.value))
      if r.at == 3 { PointMark(x: .value("Hour", r.at), y: .value("Height", 2)).symbol { Text("here").font(.caption).padding(2).background(.yellow) } }
    }.frame(width: 300, height: 170)
  }
}
struct Rules: View {
  var body: some View {
    Chart {
      ForEach(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)) }
      RuleMark(y: .value("Goal", 6)).foregroundStyle(.red)
      RuleMark(x: .value("Shop", "South")).foregroundStyle(.green).lineStyle(StrokeStyle(lineWidth: 4, dash: [6, 6]))
    }.frame(width: 300, height: 200)
    Chart {
      RuleMark(xStart: .value("From", 1), xEnd: .value("To", 4), y: .value("Who", "Ann")).lineStyle(StrokeStyle(lineWidth: 10, lineCap: .round))
      RuleMark(xStart: .value("From", 3), xEnd: .value("To", 8), y: .value("Who", "Bob")).foregroundStyle(.orange).lineStyle(StrokeStyle(lineWidth: 10, lineCap: .round))
    }.frame(width: 300, height: 200)
  }
}
struct Heat: View {
  var body: some View {
    Chart {
      ForEach(0 ..< 3, id: \.self) { a in ForEach(0 ..< 3, id: \.self) { b in RectangleMark(x: .value("Column", "c\(a)"), y: .value("Row", "r\(b)")).foregroundStyle(by: .value("Number", a * 3 + b)) } }
    }.frame(width: 300, height: 220)
    Chart {
      RectangleMark(xStart: .value("a", 2), xEnd: .value("b", 4), yStart: .value("c", 1), yEnd: .value("d", 3)).foregroundStyle(.red)
      RectangleMark(x: .value("a", 8), yStart: 0, yEnd: 40, width: 30).foregroundStyle(.green)
    }.frame(width: 300, height: 200)
  }
}
struct Sectors: View {
  let parts = [("Rent", 50.0), ("Food", 25), ("Fun", 25)]
  @State private var at: Double?
  var body: some View {
    Chart(parts, id: \.0) { SectorMark(angle: .value("Part", $0.1)).foregroundStyle(by: .value("Name", $0.0)) }.frame(width: 200, height: 230)
    Chart(parts, id: \.0) { p in
      SectorMark(angle: .value("Part", p.1), innerRadius: .ratio(0.6), angularInset: 3).cornerRadius(6).foregroundStyle(by: .value("Name", p.0)).annotation(position: .overlay) { Text(p.0).font(.caption2) }
    }
    .chartLegend(.hidden).chartAngleSelection(value: $at).frame(width: 200, height: 200)
    Text("angle \(at.map { String(Int($0)) } ?? "nil")")
  }
}

// MARK: Dates and axes

let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
func day(_ m: Int, _ d: Int, _ h: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2024, month: m, day: d, hour: h))! }
struct Dates: View {
  var body: some View {
    Chart { ForEach(1 ..< 7, id: \.self) { m in BarMark(x: .value("Month", day(m, 9), unit: .month, calendar: calendar), y: .value("Rain", m * 3)) } }.frame(width: 300, height: 160)
    Chart { ForEach(1 ..< 7, id: \.self) { m in BarMark(x: .value("Month", day(m, 9), unit: .month, calendar: calendar), y: .value("Rain", m * 3)) } }
      .chartXAxis { AxisMarks(values: .stride(by: .month, calendar: calendar)) { _ in AxisTick(); AxisValueLabel(format: .dateTime.month(.wide), centered: true) } }
      .frame(width: 340, height: 160)
    Chart { ForEach(0 ..< 25, id: \.self) { h in LineMark(x: .value("Time", day(3, 1, h)), y: .value("Heat", 10 + 5 * sin(Double(h) / 4))) } }.frame(width: 300, height: 160)
  }
}
struct Axes: View {
  var body: some View {
    Chart(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)) }
      .chartYAxis {
        AxisMarks(position: .leading, values: [0, 6, 12]) { v in
          AxisGridLine(stroke: StrokeStyle(lineWidth: 2)).foregroundStyle(.red)
          AxisValueLabel { if let n = v.as(Int.self) { Text("\(n) pc #\(v.index) of \(v.count)") } }
        }
      }
      .chartXAxis { AxisMarks { AxisValueLabel().font(.headline).foregroundStyle(.green) } }
      .frame(width: 300, height: 170)
    Chart(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value / 10)) }
      .chartYAxis { AxisMarks(format: Decimal.FormatStyle.Percent.percent, values: .automatic(desiredCount: 3)) }
      .chartXAxis { AxisMarks(position: .top, values: .stride(by: 2)) { AxisGridLine(); AxisTick(length: 10, stroke: StrokeStyle(lineWidth: 2)).foregroundStyle(.red); AxisValueLabel(anchor: .bottom) } }
      .frame(width: 300, height: 170)
    Chart(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)) }
      .chartYAxis { AxisMarks(preset: .inset) }
      .chartXAxis { if sales.count > 5 { AxisMarks() } else { AxisMarks(values: [1, 5]) { AxisGridLine(); AxisValueLabel(orientation: .vertical) } } }
      .frame(width: 300, height: 170)
  }
}
struct Titles: View {
  var body: some View {
    Chart(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)).foregroundStyle(by: .value("Shop", $0.shop)) }
      .chartXAxisLabel("Shops here").chartYAxisLabel("Pieces sold").chartLegend(position: .top, alignment: .trailing)
      .chartForegroundStyleScale(["North": Color.red, "South": .green, "West": .black])
      .chartPlotStyle { $0.background(.yellow.opacity(0.3)).border(.gray) }
      .chartXAxisStyle { $0.background(.mint) }
      .frame(width: 300, height: 250)
    Chart(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)).foregroundStyle(by: .value("Shop", $0.shop)) }
      .chartYAxisLabel("Turned", position: .leading).chartLegend { Text("My own legend") }
      .chartForegroundStyleScale(domain: ["North", "South", "West"], range: [Color.purple, .orange])
      .frame(width: 300, height: 200)
    Chart(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)).foregroundStyle(by: .value("Shop", $0.shop)) }.chartLegend(.hidden)
      .chartPlotStyle { $0.frame(width: 100, height: 60).background(.pink.opacity(0.4)) }.frame(width: 300, height: 120)
  }
}
struct Scales: View {
  var body: some View {
    Chart([20, 30, 50, 70, 85], id: \.self) { PointMark(x: .value("Value", $0)) }.chartXScale(domain: .automatic(includesZero: false)).frame(width: 300, height: 90)
    Chart([20, 30, 50, 70, 85], id: \.self) { PointMark(x: .value("Value", $0)) }.chartXScale(domain: .automatic(reversed: true)).frame(width: 300, height: 90)
    Chart([1.0, 10, 100, 1000], id: \.self) { PointMark(x: .value("Value", $0)) }.chartXScale(type: .log).frame(width: 300, height: 90)
    Chart([20, 30, 50, 70, 85], id: \.self) { PointMark(x: .value("Value", $0)) }.chartXScale(domain: 0 ... 200, range: .plotDimension(padding: 50)).frame(width: 300, height: 90)
    Chart(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)) }
      .chartXScale(domain: .automatic(dataType: String.self) { $0.reverse(); $0.append("Other") }).chartYScale(domain: .automatic(dataType: Double.self) { $0.append(100) }).frame(width: 300, height: 130)
    Chart([1.0, 4, 9, 16], id: \.self) { PointMark(x: .value("Value", $0), y: .value("Root", $0)) }.chartXScale(type: .squareRoot).chartYScale(domain: [16, 0]).frame(width: 300, height: 150)
  }
}

// MARK: Annotations and effects

struct Notes: View {
  var body: some View {
    Chart(sales) { s in
      BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count))
        .annotation(position: .top, alignment: .center, spacing: 2) { Text("n\(Int(s.count))").font(.caption) }
        .annotation(position: .overlay, alignment: .bottom) { c in Text("w\(Int(c.targetSize.width))").font(.caption2).foregroundStyle(.white) }
    }.frame(width: 300, height: 200)
    Chart {
      ForEach(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)) }
      RuleMark(x: .value("Hour", 6)).foregroundStyle(.gray)
        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { Text("the last of the hours").font(.caption).padding(4).background(.yellow) }
    }.padding(.top, 30).frame(width: 300, height: 200)
  }
}
struct Effects: View {
  var body: some View {
    Chart(sales) { s in
      BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)).foregroundStyle(.linearGradient(colors: [.red, .blue], startPoint: .top, endPoint: .bottom)).alignsMarkStylesWithPlotArea()
    }.frame(width: 300, height: 140)
    Chart(sales) { s in BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)).clipShape(Capsule()).shadow(color: .black, radius: 4, x: 4, y: 4).opacity(0.8) }.frame(width: 300, height: 140)
    Chart {
      RectangleMark().foregroundStyle(.linearGradient(colors: [.green, .orange], startPoint: .leading, endPoint: .trailing)).mask { ForEach(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)).lineStyle(StrokeStyle(lineWidth: 8)) } }
      ForEach(readings.prefix(7)) { PointMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)).offset(y: 20).foregroundStyle(.gray) }
    }.frame(width: 300, height: 140)
    Chart {
      BarMark(x: .value("x", "a"), y: .value("y", 5)).foregroundStyle(.red).zIndex(1).offset(x: 40)
      BarMark(x: .value("x", "b"), y: .value("y", 5)).foregroundStyle(.blue).blur(radius: 3)
    }.frame(width: 300, height: 140)
  }
}

// MARK: Talking with a chart

struct Proxy: View {
  @State private var said = "none"
  var body: some View {
    Chart(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)) }
      .chartOverlay { proxy in
        GeometryReader { g in
          let f = g[proxy.plotFrame!]
          Rectangle().stroke(.red, lineWidth: 1).frame(width: f.width, height: f.height).offset(x: f.minX, y: f.minY)
          if let p = proxy.position(for: (x: 3, y: 8.0)) { Circle().stroke(.green, lineWidth: 2).frame(width: 20, height: 20).position(x: f.minX + p.x, y: f.minY + p.y) }
          Rectangle().fill(.clear).contentShape(Rectangle()).onTapGesture { p in
            let (x, y) = proxy.value(at: CGPoint(x: p.x - f.minX, y: p.y - f.minY), as: (Int, Double).self)!
            said = "at \(x) \(Int(y.rounded())) domain \(proxy.xDomain(dataType: Int.self)) \(proxy.yDomain(dataType: Double.self)) \(proxy.plotSize == f.size)"
          }
        }
      }
      .frame(width: 300, height: 200)
    Text(said)
    Chart(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)).foregroundStyle(by: .value("Shop", $0.shop)) }
      .chartBackground(alignment: .topLeading) { p in Text("bg \(p.foregroundStyleDomain(dataType: String.self).joined()) \(p.positionRange(forX: "West").map { Int($0.upperBound - $0.lowerBound) } ?? 0) \(Int(p.plotSize.width / 3))").font(.caption).background(.mint) }
      .frame(width: 300, height: 200)
  }
}
struct Selection: View {
  @State private var shop: String?
  @State private var hours: ClosedRange<Double>?
  var body: some View {
    Chart(sales) { s in
      BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)).opacity(shop == nil || shop == s.shop ? 1 : 0.3)
    }.chartXSelection(value: $shop).frame(width: 300, height: 200)
      .onChange(of: shop) { _, s in print("selected \(s ?? "nil")") }
    Chart {
      ForEach(readings.prefix(7)) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value)) }
      if let h = hours { RectangleMark(xStart: .value("a", h.lowerBound), xEnd: .value("b", h.upperBound)).foregroundStyle(.orange.opacity(0.3)) }
    }.chartXSelection(range: $hours).frame(width: 300, height: 200)
    Text(hours.map { "from \(Int($0.lowerBound.rounded())) to \(Int($0.upperBound.rounded()))" } ?? "no range")
  }
}
struct Scrolling: View {
  @State private var x = 0
  var body: some View {
    Chart(0 ..< 60, id: \.self) { BarMark(x: .value("n", $0), y: .value("v", $0 % 7 + 1), width: 10).foregroundStyle($0 == 20 ? .red : .blue) }
      .chartXScale(domain: 0 ... 60).chartScrollableAxes(.horizontal).chartXVisibleDomain(length: 12).chartScrollPosition(x: $x)
      .chartScrollTargetBehavior(.valueAligned(unit: 5)).frame(width: 300, height: 200)
    Text("x is \(x)")
    Button("Go to 40") { x = 40 }
    Chart(0 ..< 20, id: \.self) { BarMark(x: .value("v", $0 % 7 + 1), y: .value("n", "row \($0)")) }
      .chartScrollableAxes(.vertical).chartYVisibleDomain(length: 5).chartScrollPosition(initialY: "row 10").frame(width: 300, height: 200)
  }
}
struct Changing: View {
  @State private var isHigh = false
  @State private var showsAll = true
  var body: some View {
    Chart {
      BarMark(x: .value("Shop", "A"), y: .value("Sold", isHigh ? 10 : 2)).foregroundStyle(.red)
      if showsAll { BarMark(x: .value("Shop", "B"), y: .value("Sold", 5)).foregroundStyle(.green) }
    }.chartYScale(domain: 0 ... 10).chartXScale(domain: ["A", "B"]).frame(width: 300, height: 200)
    Button("Grow") { withAnimation(.linear(duration: 2)) { isHigh.toggle() } }
    Button("Remove") { showsAll.toggle() }
  }
}

// MARK: Right to left, other languages, VoiceOver

struct Turned: View {
  var body: some View {
    Chart(readings) { LineMark(x: .value("Hour", $0.at), y: .value("Height", $0.value * 1000.5)).foregroundStyle(by: .value("Place", $0.place)) }
      .frame(width: 300, height: 200).environment(\.layoutDirection, .rightToLeft).environment(\.locale, Locale(identifier: "de_DE"))
    Chart(sales) { BarMark(x: .value("Sold", $0.count), y: .value("Shop", $0.shop)) }.frame(width: 300, height: 200).environment(\.layoutDirection, .rightToLeft)
    Chart { ForEach(1 ..< 7, id: \.self) { m in PointMark(x: .value("Month", day(m, 9), unit: .month, calendar: calendar), y: .value("Rain", m * 3)) } }.environment(\.locale, Locale(identifier: "fr_FR")).frame(width: 300, height: 160)
  }
}
struct Spoken: View {
  var body: some View {
    Chart(sales) { s in
      if s.shop == "South" { BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)).accessibilityLabel("The south").accessibilityValue("\(Int(s.count)) pieces").accessibilityIdentifier("south") }
      else if s.shop == "West" { BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)).accessibilityHidden(true) }
      else { BarMark(x: .value("Shop", s.shop), y: .value("Sold", s.count)) }
    }.frame(width: 300, height: 200)
  }
}

// MARK: Plots of iOS 18

struct House { var x: Double, y: Double, name: String, color: Color, size: CGFloat }
let houses = (0 ..< 40).map { (n: Int) -> House in
  let isEven = n % 2 == 0
  return House(x: Double(n), y: Double(n * n % 17), name: isEven ? "even" : "odd", color: isEven ? .red : .green, size: CGFloat(20 + n * 4))
}
struct Plots: View {
  var body: some View {
    Chart { PointPlot(houses, x: .value("X", \.x), y: .value("Y", \.y)).foregroundStyle(by: .value("Name", \.name)).symbolSize(\.size).opacity(0.7) }.frame(width: 300, height: 170)
    Chart { BarPlot(houses, x: .value("X", \.x), y: .value("Y", \.y), width: .fixed(4)).foregroundStyle(\.color); RulePlot(houses.prefix(3), y: .value("Y", \.y)) }.frame(width: 300, height: 170)
    Chart { AreaPlot(readings, x: .value("Hour", \.at), y: .value("Height", \.value)).foregroundStyle(by: .value("Place", \.place)); LinePlot(readings, x: .value("Hour", \.at), y: .value("Height", \.value), series: .value("Place", \.place)).foregroundStyle(.black) }.frame(width: 300, height: 170)
  }
}
struct Functions: View {
  var body: some View {
    Chart { LinePlot(x: "x", y: "y") { sin($0) }; AreaPlot(x: "x", yStart: "a", yEnd: "b") { (yStart: cos($0) / 2, yEnd: cos($0)) }.foregroundStyle(.green.opacity(0.4)) }.chartXScale(domain: -6 ... 6).chartYScale(domain: -1 ... 1).frame(width: 300, height: 170)
    Chart { LinePlot(x: "x", y: "y", domain: -4 ... 4) { $0 == 0 ? .nan : 1 / $0 } }.chartYScale(domain: -5 ... 5).chartPlotStyle { $0.clipped() }.frame(width: 300, height: 170)
    Chart { LinePlot(x: "x", y: "y", t: "t", domain: 0 ... 2 * .pi) { (x: cos($0), y: sin($0)) } }.chartXScale(domain: -1 ... 1).chartYScale(domain: -1 ... 1).frame(width: 200, height: 190)
  }
}

// MARK: Types of the app, content of the app, bins

enum Mood: String, Plottable, CaseIterable { case good = "Good", bad = "Bad" }
struct Weight: Plottable { var grams: Double; var primitivePlottable: Double { grams }; init?(primitivePlottable: Double) { grams = primitivePlottable }; init(_ g: Double) { grams = g } }
struct Pair: ChartContent {
  let mood: Mood, weight: Weight
  var body: some ChartContent {
    BarMark(x: .value("Mood", mood), y: .value("Weight", weight))
    RuleMark(y: .value("Weight", weight)).foregroundStyle(.red)
  }
}
struct Own: View {
  @State private var mood: Mood?
  var body: some View {
    Chart {
      Pair(mood: .good, weight: Weight(30)); Pair(mood: .bad, weight: Weight(12))
      Plot { PointMark(x: .value("Mood", Mood.good), y: .value("Weight", Weight(5))); PointMark(x: .value("Mood", Mood.bad), y: .value("Weight", Weight(6))) }.foregroundStyle(.white)
    }
    .chartXSelection(value: $mood).frame(width: 300, height: 200)
    .onChange(of: mood) { _, m in print("mood \(m?.rawValue ?? "nil")") }
  }
}
struct Bins: View {
  let numbers = (0 ..< 200).map { Double(($0 * 7919) % 100) }
  var body: some View {
    let b = NumberBins(data: numbers, desiredCount: 10)
    let counted = Dictionary(grouping: numbers) { b.index(for: $0) }.map { (bin: $0.key, range: b[$0.key], count: $0.value.count) }
    Chart(counted, id: \.bin) { BarMark(x: .value("Number", $0.range), y: .value("Count", $0.count)) }.frame(width: 300, height: 200)
    Text("bins \(b.thresholds.map { Int($0) })").font(.caption)
    let d = DateBins(unit: .month, range: day(1, 9) ... day(4, 2), calendar: calendar)
    Text("months \(d.thresholds.map { calendar.component(.month, from: $0) }) \(d.index(for: day(2, 5)))")
    let i = NumberBins(range: 0 ... 100, desiredCount: 4)
    Text("whole \(i.thresholds) \(i.index(for: 100)) \(i.index(for: 25))")
  }
}
// Data that a chart is given before there is any, and numbers that are none.
struct Odd: View {
  let none: [Sale] = [], strange = [1.0, .nan, .infinity, 4, -.infinity]
  var body: some View {
    LazyVGrid(columns: [GridItem(), GridItem(), GridItem()]) {
      Chart(none) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)) }.frame(height: 90)
      Chart {}.frame(height: 90)
      Chart { PointMark(x: .value("x", 5), y: .value("y", 5)) }.frame(height: 90)
      Chart { LineMark(x: .value("x", day(2, 1)), y: .value("y", 0)) }.frame(height: 90)
      Chart(strange.indices, id: \.self) { LineMark(x: .value("x", $0), y: .value("y", strange[$0])) }.frame(height: 90)
      Chart { BarMark(x: .value("x", "a"), y: .value("y", 0)) }.frame(height: 90)
      Chart { SectorMark(angle: .value("x", 0)) }.frame(height: 90)
      Chart { SectorMark(angle: .value("x", 3)) }.frame(height: 90)
      Chart { PointMark(x: .value("x", 1e12), y: .value("y", 1e-9)); PointMark(x: .value("x", 3e12), y: .value("y", 3e-9)) }.frame(height: 90)
      Chart { PointMark(x: .value("x", 1), y: .value("y", 1)) }.chartXScale(domain: 5 ... 5).chartYScale(type: .log).frame(height: 90)
      Chart { BarMark(x: .value("x", 1), y: .value("y", 3)); BarMark(x: .value("x", 2), y: .value("y", 5)); RuleMark(y: .value("y", 4)) }.frame(width: 0, height: 0)
      Chart { ForEach(0 ..< 30, id: \.self) { BarMark(x: .value("x", "category \($0)"), y: .value("y", $0)) } }.frame(height: 90)
    }
  }
}
struct Many: View {
  @State private var phase = 0.0
  var body: some View {
    Chart(0 ..< 3000, id: \.self) { LineMark(x: .value("n", $0), y: .value("v", sin(Double($0) / 100 + phase))) }.frame(width: 370, height: 200)
    Chart { ForEach(0 ..< 400, id: \.self) { PointMark(x: .value("n", $0), y: .value("v", sin(Double($0) / 30 + phase))).symbolSize(9) } }.frame(width: 370, height: 200)
    Button("Shift") { withAnimation(.linear(duration: 1)) { phase += 1 } }
    Text("phase \(phase)")
  }
}
struct Gaps: View {
  var body: some View { Chart(sales) { BarMark(x: .value("Shop", $0.shop), y: .value("Sold", $0.count)).annotation(overflowResolution: .init(y: .padScale)) { Text("a") } }.frame(width: 300, height: 200) }
}
