// What iOS 18 and 26 added, as far as it needs no UIKit.
import Foundation
import SwiftUI

private func word(_ s: String) -> Text { Text(verbatim: s) }

private struct Acting: View {
  @State var n = 1
  var body: some View {
    VStack(spacing: 0) {
      Button { n += 1 } label: { word("n\(n)") }
      Section { word("a") } header: { word("h") } footer: { word("f") }.sectionActions { word("add"); word("more\(n)") }
      Group(sections: Group { Section("i") { word("b"); word("c") }.sectionActions { word("one"); word("two\(n)") }; Section("j") { word("d") } }) { all in
        ForEach(all) { s in Group(subviews: s.actions) { word("\(s.content.count) \($0.count)") }; HStack(spacing: 0) { s.actions }; s.content }
      }
    }
  }
}
func sectionActions() {
  let w = _ApxTestWindow(Acting())
  expect(w.texts, ["n1", "h", "a", "f", "add", "more1", "2 2", "one", "two1", "b", "c", "1 0", "d"], "in no list they stand after the section")
  w.tap("n1")
  expect(w.texts, ["n2", "h", "a", "f", "add", "more2", "2 2", "one", "two2", "b", "c", "1 0", "d"])
}

/// In containers that know sections, wherever the actions stand: each section has its own.
private struct Sectioned: View {
  @State var both = true
  @State var n = 0
  private var button: some View { Counts() }
  private struct Counts: View { @State private var n = 0; var body: some View { Button { n += 1 } label: { word("add\(n)") } } }
  var body: some View {
    VStack(spacing: 0) {
      Button { both.toggle() } label: { word("less") }; Button { n += 1 } label: { word("n") }
      ScrollView { LazyVStack(spacing: 0) {
        Group { Section { word("a") } header: { word("A") }; if both { Section { word("b") } header: { word("B") } } }.sectionActions { button; word("\(n)") }
      } }
    }
  }
}
func actionsInRows() {
  func texts(_ v: some View) -> [String] { _ApxTestWindow(ScrollView { v }).texts }
  expect(texts(LazyVStack(spacing: 0) { ForEach(0 ..< 2) { word("r\($0)") }.sectionActions { word("add") }; word("z") }), ["r0", "r1", "add", "z"], "no section around")
  expect(texts(LazyVStack(spacing: 0) { Section { ForEach(0 ..< 2) { word("r\($0)") }.sectionActions { word("add") } } header: { word("h") } footer: { word("f") } }), ["r0", "r1", "add", "f", "h"], "within one, whose header is put on last")
  expect(texts(LazyVGrid(columns: [GridItem(.fixed(9))], spacing: 0) { ForEach(0 ..< 2) { word("r\($0)") }.sectionActions { word("add") } }), ["r0", "r1", "add"], "in a grid")
  expect(texts(LazyVStack(spacing: 0) { Section { word("a") }.sectionActions { Section { word("own") } } }), ["a", "own"], "a section among the actions is one after it")
  // Two at different places, each with a state of its own.
  let w = _ApxTestWindow(Sectioned()); func rows() -> [String] { Array(w.texts.dropFirst(2)) }
  expect(rows().sorted(), ["0", "0", "A", "B", "a", "add0", "add0", "b"])
  expect(Set(w.screen.filter { $0.contains("add0") }).count, 2, "at two places")
  w.tap("add0"); expect(rows().filter { $0.hasPrefix("add") }, ["add1", "add0"], "the first one was pressed")
  w.tap("n"); expect(rows().filter { $0 == "1" }.count, 2, "both are brought up to date"); expect(rows().filter { $0.hasPrefix("add") }, ["add1", "add0"], "and keep their state")
  w.tap("less"); expect(rows().filter { $0.hasPrefix("add") }, ["add1"])
  w.tap("less"); expect(rows().filter { $0.hasPrefix("add") }, ["add1", "add0"], "a new section, new actions")
  // The same in what an app makes of sections itself.
  let g = _ApxTestWindow(VStack(spacing: 0) { Group(sections: Group { Section { word("a") }; Section { word("b") } }.sectionActions { word("add") }) { all in ForEach(all) { s in s.content; s.actions } } })
  expect(g.texts, ["a", "add", "b", "add"]); expect(Set(g.screen.filter { $0.hasPrefix("add") }).count, 2, "at two places")
}

func corners() {
  expect(Edge.Corner.Set.top.contains(.topTrailing), true); expect(Edge.Corner.Set.top.contains(.bottomLeading), false)
  expect(Edge.Corner.Set.top.union(.bottom), .all); expect(Edge.Corner.Set.leading.intersection(.top), .topLeading)
  expect(Edge.Corner.Style.concentric, .concentric(minimum: 0)); expect(Edge.Corner.Style.concentric == 0, false); expect(Edge.Corner.Style.fixed(3), 3)
  expect(RoundedRectangularShapeCorners(topLeading: 4)[.topLeading], 4); expect(RoundedRectangularShapeCorners(topLeading: 4)[.bottomLeading], 0)
  var i = RectangleCornerInsets(); i.topLeading = CGSize(width: 5, height: 7); i.bottomLeading = CGSize(width: 9, height: 2)
  expect(EdgeInsets(top: 1, leading: 1, bottom: 1, trailing: 1).inset(by: i), EdgeInsets(top: 8, leading: 10, bottom: 3, trailing: 1))
  expect(EdgeInsets().inset(by: i, edges: .bottom), EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
  var c = EdgeInsets(top: 1, leading: 1, bottom: 1, trailing: 1)
  expect(_ApxTestWindow(GeometryReader { g in let _ = c = EdgeInsets().inset(by: g.containerCornerInsets); word("x") }).texts, ["x"])
  expect(c, EdgeInsets(), "no corner of the window is covered")
}

/// What moves with its group keeps its place in it.
func groups() {
  expect(_ApxTestWindow(HStack(spacing: 0) { word("ab"); word("c") }.geometryGroup().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)).screen, ["ab at 0,0", "c at 2,0"])
  expect(_ApxTestWindow(VStack(spacing: 0) { Group { word("a"); word("b") }.geometryGroup() }).texts, ["a", "b"], "one for each view")
}

func labels() {
  func screen(_ v: some View) -> [String] { _ApxTestWindow(v.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)).screen }
  let l = Label { word("t") } icon: { word("i") }
  expect(screen(l), ["i at 0,0", "t at 9,0"])
  expect(screen(l.labelIconToTitleSpacing(2)), ["i at 0,0", "t at 3,0"])
  expect(screen(l.labelIconToTitleSpacing(2).labelReservedIconWidth(5)), ["i at 2,0", "t at 7,0"], "the icon is in the middle of its room")
}

/// The outputs are those of the documentation, but for what is said to be ours.
func timeFormats() {
  let start = Date(timeIntervalSinceReferenceDate: 700_000_000), us = Locale(identifier: "en_US")
  func text<F: FormatStyle>(_ f: F, _ s: Double) -> String where F.FormatInput == Date, F.FormatOutput == AttributedString { String(f.locale(us).format(start.addingTimeInterval(s)).characters) }
  func watch(_ s: Double, _ fields: Int = 4, _ precision: Duration = .milliseconds(10)) -> String { text(.stopwatch(startingAt: start, maxFieldCount: fields, maxPrecision: precision), s) }
  expect(watch(5.23), "00:05.23"); expect(watch(83, 4, .seconds(1)), "01:23"); expect(watch(83.4, 4, .milliseconds(100)), "01:23.4"); expect(watch(1385, 4, .seconds(60)), "23 minutes"); expect(watch(3600, 4, .seconds(60)), "1 hour")
  expect(watch(5025.67), "01:23:45.67"); expect(watch(5025.67, 3), "01:23:45"); expect(watch(5025.67, 2), "1:23"); expect(watch(-5), "00:00.00", "before it began")
  func left(_ s: Double, of all: Double, hours: Bool = true, _ precision: Duration = .seconds(1)) -> String { text(.timer(countingDownIn: start ..< start.addingTimeInterval(all), showsHours: hours, maxPrecision: precision), s) }
  expect(left(0, of: 600), "10:00"); expect(left(600, of: 600), "0:00"); expect(left(900, of: 600), "0:00"); expect(left(0, of: 3600), "1:00:00"); expect(left(1, of: 3600), "59:59")
  expect(left(0, of: 5400, hours: false), "90:00"); expect(left(0, of: 300, .seconds(60)), "5 minutes"); expect(left(0.4, of: 600), "10:00", "ours: rounded up")
  expect(text(.timer(countingUpIn: start ..< start.addingTimeInterval(600)), 272), "4:32")
  expect(text(.offset(to: start), 222), "3 minutes, 42 seconds"); expect(text(.offset(to: start), 5), "5 seconds"); expect(text(.offset(to: start), -5), "\u{2212}5 seconds"); expect(text(.offset(to: start, sign: .never), -5), "5 seconds")
  expect(text(.offset(to: start, sign: .always(includingZero: false)), 5), "+5 seconds"); expect(text(.offset(to: start, sign: .always(includingZero: false)), 0), "0 seconds")
  expect(text(.offset(to: start, allowedFields: [.hour, .minute, .second], maxFieldCount: 3), 5025), "1:23:45"); expect(text(.offset(to: start), 2 * 86400 + 3 * 3600), "2 days, 3 hours")
  let egypt = String(SystemFormatStyle.Stopwatch(startingAt: start, maxPrecision: .milliseconds(100)).locale(Locale(identifier: "ar_EG")).format(start.addingTimeInterval(65.4)).characters)
  expect(egypt.filter(\.isNumber), "٠١٠٥٤", "a clock in the digits of the locale")
  // When it reads differently, and not before.
  let f = SystemFormatStyle.Timer(countingDownIn: start ..< start.addingTimeInterval(10)), next = f.discreteInput(after: start.addingTimeInterval(2.5))
  expect(next.map { ($0.timeIntervalSince(start) * 100).rounded() }, 300); expect(f.discreteInput(after: start.addingTimeInterval(10)), nil)
  let now = Date()
  expect(_ApxTestWindow(Text(.currentDate, format: .timer(countingDownIn: now ..< now.addingTimeInterval(600)))).texts, ["10:00"])
  expect(_ApxTestWindow(Text(start, format: .stopwatch(startingAt: start))).texts, ["00:00.00"], "a value that stands still")
}

let recentTests: [(String, () -> Void)] = [("section actions", sectionActions), ("actions in rows", actionsInRows), ("corners", corners), ("geometry groups", groups), ("labels", labels), ("time formats", timeFormats)]
