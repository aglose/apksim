import Foundation
import RegexBuilder

func checkFormats() throws {
  // A space that does not break, which formats have before AM and PM.
  let nnbsp = "\u{202F}"
  var g = Calendar(identifier: .gregorian); g.timeZone = utc; g.locale = english
  let style = Date.FormatStyle(locale: english, calendar: g, timeZone: utc)
  expect(moment.formatted(style.year().month().day()), "Dec 24, 2025")
  expect(moment.formatted(style.year().month(.wide).day().weekday(.wide)), "Wednesday, December 24, 2025")
  expect(moment.formatted(style.hour().minute()), "9:41\(nnbsp)AM"); expect(moment.formatted(style.month(.twoDigits).day(.twoDigits)), "12/24")
  expect(moment.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: english, calendar: g, timeZone: utc)), "December 24, 2025 at 9:41\(nnbsp)AM")
  expect(moment.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: Locale(identifier: "de_DE"), calendar: g, timeZone: utc)), "24.12.2025")
  expect(moment.formatted(.iso8601), "2025-12-24T09:41:05Z"); expect(moment.ISO8601Format(), "2025-12-24T09:41:05Z")
  expect(try Date("2025-12-24T09:41:05Z", strategy: .iso8601), moment)
  expect(try Date("Dec 24, 2025", strategy: style.year().month().day().parseStrategy), g.startOfDay(for: moment))
  if #available(iOS 16, *) { expect(moment.formatted(.verbatim("\(year: .defaultDigits)|\(month: .twoDigits)", locale: english, timeZone: utc, calendar: g)), "2025|12") }
  expect((moment ..< moment + 3600).formatted(Date.IntervalFormatStyle(date: .omitted, time: .shortened, locale: english, calendar: g, timeZone: utc)), "9:41\u{2009}–\u{2009}10:41\(nnbsp)AM")
  expect(Date(timeIntervalSinceNow: -7201).formatted(.relative(presentation: .named).locale(english)), "2 hours ago")
  expect((moment ..< moment + 3725).formatted(.components(style: .narrow, fields: [.hour, .minute]).locale(english)), "1h 2m")

  expect(1234567.891.formatted(.number.locale(english)), "1,234,567.891"); expect(1234.formatted(.number.locale(Locale(identifier: "de_DE"))), "1.234")
  expect(3.14159.formatted(.number.precision(.fractionLength(2)).locale(english)), "3.14"); expect(0.256.formatted(.percent.locale(english)), "25.6%")
  expect(9.99.formatted(.currency(code: "EUR").locale(english)), "€9.99")
  expect(Decimal(string: "1234.5")!.formatted(.currency(code: "USD").locale(english)), "$1,234.50")
  expect(1500.formatted(.number.notation(.compactName).locale(english)), "1.5K"); expect(1e6.formatted(.number.notation(.scientific).locale(english)), "1E6")
  expect(5.formatted(.number.sign(strategy: .always()).locale(english)), "+5")
  expect(7.formatted(.number.precision(.integerLength(3)).locale(english)), "007"); expect(1234.formatted(.number.grouping(.never).locale(english)), "1234")
  expect(try Int("1,234", format: .number.locale(english)), 1234); expect(try Decimal("$5.25", format: .currency(code: "USD").locale(english)), 5.25)
  expect(["a", "b", "c"].formatted(.list(type: .and).locale(english)), "a, b, and c")
  expect(["a", "b"].formatted(.list(type: .or, width: .short).locale(english)), "a or b")
  expect([1, 2].formatted(.list(memberStyle: .number.locale(english), type: .and, width: .narrow).locale(english)), "1, 2")
  expect(Int64(1_500_000).formatted(.byteCount(style: .file).locale(english)), "1.5 MB")
  expect(Int64(2048).formatted(.byteCount(style: .memory).locale(english)), "2 kB"); expect(Int64(0).formatted(.byteCount(style: .file).locale(english)), "Zero kB")
  expect(Measurement(value: 5, unit: UnitLength.kilometers).formatted(.measurement(width: .abbreviated, usage: .asProvided).locale(english)), "5 km")
  expect(Measurement(value: 5, unit: UnitLength.kilometers).formatted(.measurement(width: .wide, usage: .asProvided).locale(english)), "5 kilometers")
  expect(Measurement(value: 20, unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, usage: .asProvided).locale(english)), "20°C")
  if #available(iOS 16, *) {
    expect(Duration.seconds(3725).formatted(.time(pattern: .hourMinuteSecond).locale(english)), "1:02:05")
    expect(Duration.seconds(3725).formatted(.units(allowed: [.hours, .minutes], width: .wide).locale(english)), "1 hour, 2 minutes")
    let url = URL(string: "https://www.h.com/a?b=1")!; expect(url.formatted(), "https://www.h.com/a"); expect(url.formatted(.url.scheme(.never).host(.omitSpecificSubdomains(["www"])).query()), "h.com/a?b=1")
  }
  var name = PersonNameComponents(); name.givenName = "Ada"; name.familyName = "Lovelace"; expect(name.formatted(.name(style: .short).locale(english)), "Ada")
  expect(name.formatted(.name(style: .abbreviated).locale(english)), "AL")

  let old = DateFormatter(); old.locale = Locale(identifier: "en_US_POSIX"); old.timeZone = utc; old.dateFormat = "yyyy-MM-dd'T'HH:mm"; expect(old.string(from: moment), "2025-12-24T09:41")
  expect(old.date(from: "2025-12-24T09:41"), moment - 5)
  let number = NumberFormatter(); number.locale = english; number.numberStyle = .currency; expect(number.string(from: 5.5), "$5.50")
  expect(ISO8601DateFormatter().string(from: moment), "2025-12-24T09:41:05Z"); expect(ByteCountFormatter.string(fromByteCount: 1000, countStyle: .file), "1 KB")

  struct P: Equatable { var n: String; var a: Int }
  let all = [P(n: "b", a: 1), P(n: "A", a: 2), P(n: "a10", a: 1), P(n: "a9", a: 2)]
  expect(all.sorted(using: KeyPathComparator(\.a, order: .reverse)).first?.a, 2); expect(["b", "a"].sorted(using: .localizedStandard), ["a", "b"])
  if #available(iOS 17, *) {
    expect(all.sorted(using: SortDescriptor(\.n)).map(\.n), ["A", "a9", "a10", "b"])
    expect(all.sorted(using: [SortDescriptor(\.a, order: .reverse), SortDescriptor(\.n, comparator: .lexical)]).map(\.n), ["A", "a9", "a10", "b"])
    let two = 2, old = #Predicate<P> { $0.a == two && $0.n.contains("9") }; expect(try all.filter(old).map(\.n), ["a9"])
    expect(try #Predicate<P> { $0.a + 1 > 2 || $0.n.isEmpty }.evaluate(all[1])); expect(try #Predicate<[Int]> { $0.contains { $0 > 3 } }.evaluate([1, 4]))
    if #available(iOS 18, *) { expect(try #Expression<Int, Int> { $0 * 2 }.evaluate(4), 8) }
  }
  if #available(iOS 16, *) {
    let page = URL(string: "https://user@example.com:8080/a/b?q=1#f")!
    expect(page.formatted(), "https://example.com/a/b"); expect(page.formatted(.url.port()), "https://example.com:8080/a/b"); expect(page.formatted(.url.scheme(.never).port(.never).path(.never)), "example.com")
    expect(try URL("https://example.com/a", strategy: .url), URL(string: "https://example.com/a")!); expect(thrown { _ = try URL("example.com", strategy: .url) } is CocoaError)
    expect(try URL("example.com:81/x", strategy: .url.scheme(.defaultValue("https"))).absoluteString, "https://example.com:81/x")
    expect(try URL("ftp://h/", strategy: URL.ParseStrategy(port: .defaultValue(21))).port, 21); expect(thrown { _ = try URL("http://h/", strategy: .url.query()) } is CocoaError)
    expect("see http://a.b/c now".firstMatch(of: Regex { One(.url()) })?.output.absoluteString.description, "http://a.b/c")
  }
}
