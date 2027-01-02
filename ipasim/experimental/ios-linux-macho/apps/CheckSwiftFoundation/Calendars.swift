import Foundation

func checkCalendars() throws {
  var g = Calendar(identifier: .gregorian); g.timeZone = utc; g.locale = english
  let c = g.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: moment)
  expect([c.year, c.month, c.day, c.hour, c.minute, c.second, c.weekday], [2025, 12, 24, 9, 41, 5, 4]); expect(g.component(.weekOfYear, from: moment), 52)
  expect(g.date(from: DateComponents(year: 2025, month: 12, day: 24, hour: 9, minute: 41, second: 5)), moment); expect(g.startOfDay(for: moment), moment - 34_865)
  expect(g.date(byAdding: .month, value: 2, to: moment).map { g.component(.month, from: $0) }, 2)
  expect(g.date(byAdding: .day, value: 10, to: moment).map { g.component(.year, from: $0) }, 2026)
  expect(g.date(from: DateComponents(year: 2024, month: 1, day: 31)).flatMap { g.date(byAdding: .month, value: 1, to: $0) }.map { g.component(.day, from: $0) }, 29)
  expect(g.dateComponents([.day, .hour], from: moment, to: moment + 100_000), DateComponents(day: 1, hour: 3)); expect(g.isDate(moment, inSameDayAs: moment + 60))
  expect(g.isDate(moment, equalTo: moment + 86400 * 5, toGranularity: .month)); expect(g.compare(moment, to: moment + 1, toGranularity: .minute), .orderedSame)
  expect(g.range(of: .day, in: .month, for: moment), 1..<32); expect(g.dateInterval(of: .month, for: moment)?.duration, 31 * 86400)
  expect(g.isDateInWeekend(moment), false); expect(g.nextWeekend(startingAfter: moment)?.start, g.date(from: DateComponents(year: 2025, month: 12, day: 27)))
  expect(g.nextDate(after: moment, matching: DateComponents(hour: 8), matchingPolicy: .nextTime), g.date(from: DateComponents(year: 2025, month: 12, day: 25, hour: 8)))
  expect(g.date(bySettingHour: 7, minute: 5, second: 0, of: moment), g.date(from: DateComponents(year: 2025, month: 12, day: 24, hour: 7, minute: 5)))
  var mondays: [Int] = []; g.enumerateDates(startingAfter: moment, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime) { d, _, stop in mondays.append(g.component(.day, from: d!)); stop = mondays.count == 3 }; expect(mondays, [29, 5, 12])
  expect(g.weekdaySymbols[0], "Sunday"); expect(g.shortMonthSymbols[11], "Dec"); expect(g.amSymbol, "AM"); expect(g.firstWeekday, 1)
  expect(Calendar(identifier: .iso8601).firstWeekday, 2); expect(Calendar(identifier: .iso8601).minimumDaysInFirstWeek, 4)
  if #available(iOS 18, *) { expect(g.component(.dayOfYear, from: moment), 358); expect(Array(g.dates(byAdding: .day, startingAt: moment).prefix(3)).map { g.component(.day, from: $0) }, [24, 25, 26]) }
  var berlin = g; berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
  expect(berlin.component(.hour, from: moment), 10); let spring = berlin.date(from: DateComponents(year: 2025, month: 3, day: 30))!; expect(berlin.date(byAdding: .day, value: 1, to: spring), spring + 82_800)
  expect(berlin.date(from: DateComponents(year: 2025, month: 3, day: 30, hour: 2, minute: 30)).map { berlin.component(.hour, from: $0) }, 3)
  expect(Calendar(identifier: .buddhist).component(.year, from: moment), 2568); var hebrew = Calendar(identifier: .hebrew); hebrew.timeZone = utc; expect(hebrew.dateComponents([.year, .month, .day], from: moment), DateComponents(year: 5786, month: 4, day: 4))
  var japanese = Calendar(identifier: .japanese); japanese.timeZone = utc; expect(japanese.component(.year, from: moment), 7)
  expect(DateComponents(calendar: g, year: 2025, month: 2, day: 30).isValidDate, false)

  let zone = TimeZone(identifier: "America/New_York")!; expect(zone.secondsFromGMT(for: moment), -18000); expect(zone.abbreviation(for: moment), "EST")
  expect(zone.isDaylightSavingTime(for: moment), false); expect(zone.daylightSavingTimeOffset(for: moment + 86400 * 200), 3600)
  expect(zone.nextDaylightSavingTimeTransition(after: moment), Date(timeIntervalSince1970: 1_772_953_200)); expect(TimeZone(secondsFromGMT: 5400)?.identifier, "GMT+0130")
  expectNil(TimeZone(identifier: "No/Where")); expect(TimeZone(abbreviation: "CET")?.identifier, "Europe/Paris")
  expect(TimeZone.knownTimeZoneIdentifiers.contains("Asia/Tokyo")); expect(zone.localizedName(for: .standard, locale: english), "Eastern Standard Time")

  let german = Locale(identifier: "de_AT"); expect(german.languageCode, "de"); expect(german.regionCode, "AT"); expect(german.currencyCode, "EUR")
  expect(german.decimalSeparator, ","); expect(english.localizedString(forRegionCode: "DE"), "Germany"); expect(english.localizedString(forLanguageCode: "fr"), "French")
  expect(english.usesMetricSystem, false)
  if #available(iOS 16, *) {
    let l = Locale(languageCode: .english, languageRegion: .unitedKingdom); expect(l.identifier, "en_GB"); expect(l.language.languageCode, .english)
    expect(l.region, .unitedKingdom); expect(l.measurementSystem, .uk); expect(l.currency?.identifier, "GBP")
    expect(Locale.Language(identifier: "zh-Hant-TW").script, .hanTraditional); expect(Locale.Language(identifier: "zh-TW").maximalIdentifier, "zh-Hant-TW")
    expect(Locale(identifier: "en_US").hourCycle, .oneToTwelve); expect(Locale(identifier: "de_DE").firstDayOfWeek, .monday)
    expect(Locale.Language(identifier: "ar").characterDirection, .rightToLeft); expect(Locale.IdentifierType.bcp47 == .bcp47); expect(english.identifier(.bcp47), "en-US")
  }
  expect(Locale.identifier(fromComponents: ["kCFLocaleLanguageCodeKey": "en", "kCFLocaleCountryCodeKey": "US"]), "en_US")
  expect(Locale.canonicalLanguageIdentifier(from: "EN-us"), "en-US"); expect(Locale.availableIdentifiers.contains("de_DE"))
  expect(Locale.preferredLanguages.isEmpty, false)
}
