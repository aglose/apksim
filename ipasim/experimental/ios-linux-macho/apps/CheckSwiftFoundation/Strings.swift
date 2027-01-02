import Foundation

func checkStrings() throws {
  expect(String(format: "%d %5.2f %@ %x %05d %ld", 5, 3.14159, "s", 255, 42, 7), "5  3.14 s ff 00042 7")
  expect(String(format: "%.1f", locale: Locale(identifier: "de_DE"), 1.5), "1,5"); expect(String(format: "%2$@ %1$@", "a", "b"), "b a")
  expect("%03d".withCString { String(cString: $0) }, "%03d")
  expect("a,b,,c".components(separatedBy: ","), ["a", "b", "", "c"]); expect("Hello".replacingOccurrences(of: "l", with: "L"), "HeLLo")
  expect("x1y22".replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression), "x#y#"); expect("ß".uppercased(with: english), "SS")
  expect("hello world".capitalized, "Hello World")
  expect("abc".range(of: "B", options: .caseInsensitive) != nil); expect("abc".contains("bc"))
  expect("résumé".folding(options: .diacriticInsensitive, locale: english), "resume"); expect("a".caseInsensitiveCompare("A"), .orderedSame)
  expect("file10".localizedStandardCompare("file9"), .orderedDescending); expect("Äb".localizedCaseInsensitiveContains("äB"))
  expect("abc".data(using: .utf16)?.count, 8); expect(String(data: Data([0xC3, 0xA4]), encoding: .utf8), "ä"); expectNil(String(data: Data([0xFF]), encoding: .utf8))
  expect(String(data: Data([0xE4]), encoding: .isoLatin1), "ä"); expect("ä".data(using: .ascii, allowLossyConversion: true)?.count, 1)
  expect("héé".lengthOfBytes(using: .utf8), 5)
  expect("a%20b".removingPercentEncoding, "a b"); expect("a b".padding(toLength: 5, withPad: ".", startingAt: 0), "a b..")
  expect("one two".components(separatedBy: .whitespaces).count, 2); expect("/a/b.txt".hasSuffix("txt")); expect(("/a/b.txt" as NSString).deletingPathExtension, "/a/b")
  expect("e\u{301}".precomposedStringWithCanonicalMapping.unicodeScalars.count, 1)
  var words: [String] = []; "One two, three.".enumerateSubstrings(in: "One two, three.".startIndex..., options: .byWords) { w, _, _, _ in words.append(w!) }; expect(words, ["One", "two", "three"]); var lines: [String] = []; "a\nb".enumerateLines { l, _ in lines.append(l) }; expect(lines, ["a", "b"])
  expect(try NSRegularExpression(pattern: "(\\w)(\\d)").matches(in: "a1 b2", range: NSRange(location: 0, length: 5)).map { $0.range(at: 2).location }, [1, 4])
  if #available(iOS 16, *) { expect("a-b".firstMatch(of: #/(\w)-(\w)/#)?.output.2, "b") }

  expect(String(localized: "plain"), "plain"); expect(String(localized: "greeting", defaultValue: "Hi \("Ada")"), "Hi Ada")
  expect(String(localized: "\(3) of \("x")"), "3 of x"); expect(NSLocalizedString("k", value: "v", comment: ""), "v")
  var value = String.LocalizationValue("n"); expect(value == "n"); value = "\(5, format: .number.locale(english)) items"; expect(String(localized: value), "5 items")
  expect(try JSONDecoder().decode(String.LocalizationValue.self, from: JSONEncoder().encode(value)) == value)
  if #available(iOS 16, *) { let resource = LocalizedStringResource("res", defaultValue: "R \(2)", table: "T"); expect(resource.key, "res"); expect(resource.table, "T"); expect(String(localized: resource), "R 2") }
  expect(String(AttributedString(localized: "**b** \(1)").characters), "b 1"); expect(String.localizedStringWithFormat("%d", 5), "5")
  expect(String.localizedName(of: .utf8).isEmpty, false)
  for (n, want) in [(1, "One file here"), (3, "3 files here")] {  // the forms of a .stringsdict
    expect(String.localizedStringWithFormat(NSLocalizedString("%lld files", comment: ""), n), want); expect(String(format: NSLocalizedString("%lld files", comment: ""), n), want)
    expect(String(localized: "\(n) files"), want); expect(String(AttributedString(localized: "\(n) files").characters), want)
  }
  expect(String(localized: "moved \("a") to \("b")"), "b has a")
  if let german = Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)) { expect(String(localized: "moved \("a") to \("b")", bundle: german), "a nach b") } else { fail("no de.lproj") }
}
