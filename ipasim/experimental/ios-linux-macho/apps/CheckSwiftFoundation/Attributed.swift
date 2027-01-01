import Foundation

func checkAttributed() throws {
  var s = AttributedString("Hello, World"); s.link = URL(string: "http://h"); let r = s.range(of: "World")!
  s[r].inlinePresentationIntent = .stronglyEmphasized; expect(s.runs.count, 2); expect(String(s.characters), "Hello, World"); expect(s[r].link?.host, "h")
  expect(s.runs[\.inlinePresentationIntent].count, 2)
  s.replaceSubrange(r, with: AttributedString("Moon")); expect(String(s.characters), "Hello, Moon"); expect(s.runs.count, 2); s.characters.append("!")
  expect(s.characters.count, 12)
  var container = AttributeContainer(); container.link = URL(string: "http://x"); s.mergeAttributes(container)
  expect(s.runs.count, 1); s.setAttributes(AttributeContainer()); expect(s, AttributedString("Hello, Moon!")); expect(s + "x" == AttributedString("Hello, Moon!x"))
  let sub = AttributedString(s[s.startIndex ..< s.index(s.startIndex, offsetByCharacters: 5)]); expect(String(sub.characters), "Hello")
  expect("\(sub)".contains("Hello"))

  func runs(_ m: String, _ o: AttributedString.MarkdownParsingOptions = .init()) throws -> [String] {
    try AttributedString(markdown: m, options: o).runsForCheck
  }
  let inline = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
  expect(try runs("Hello **bold** _it_ `code` ~~gone~~", inline), ["Hello |", "bold|2", " |", "it|1", " |", "code|4", " |", "gone|32"])
  expect(try runs("***both*** a*b*c \\*no\\*", inline), ["both|3", " a|", "b|1", "c *no*|"])
  expect(try runs("[text](https://h.com/p 'title')", inline), ["text|<https://h.com/p>"])
  expect(try runs("<https://h.com> 2 < 3 & 4 &amp; 5", inline), ["https://h.com|<https://h.com>", " 2 < 3 & 4 & 5|"]); expect(try runs("a\nb", inline), ["a\nb|"])
  expect(try runs("snake_case_name **open", inline), ["snake_case_name **open|"])
  expect(try runs("[a **b**](x)", inline), ["a |<x>", "b|2<x>"]); expect(try runs("![alt](http://h/i.png)", inline), ["alt|"])
  expect(try AttributedString(markdown: "![alt](http://h/i.png)").runs.first?.imageURL?.lastPathComponent, "i.png")
  expect(try String(AttributedString(markdown: "[a]: <\n").characters), "[a]: <")  // no address, no definition
  expect(try runs("[] ![] [ab] ![cd] [e f][ab]\n\n[ab]: http://h/1\n[cd]: http://h/2.png\n"),
         ["[] ![] |", "ab|<http://h/1>", " |", "cd|", " |", "e f|<http://h/1>"])
  expect(try runs("[a](<b c> (t)) [a](<b<c>) [a](x (t(u)) <b c='>'>d</b><!-- e -->", inline),
         ["a|<b%20c>", " [a](<b|", "<c>|256", ") [a](x (t(u)) |", "<b c='>'>|256", "d|", "</b><!-- e -->|256"])
  expect(try runs("(www.a.b/(c))) http://h.com/x). http://h www. *a _b* c_ **d*", inline),
         ["(|", "www.a.b/(c)|<http://www.a.b/(c)>", ")) |", "http://h.com/x|<http://h.com/x>", "). http://h www. |", "a _b|1", " c_ *|", "d|1"])
  let long = String(repeating: "n", count: 999)
  expect(try runs("[\(long)] [\(long)n]\n\n[\(long)]: /u\n").count, 2)
  let begun = Date()  // small texts that must not take the square of their length
  for text in [String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000), "[x]: /u\n\n" + String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000), String(repeating: "[a](", count: 10000),
               String(repeating: "[a](<", count: 10000), String(repeating: "[a](x (", count: 10000), String(repeating: "<", count: 40000) + ">", String(repeating: "<!--", count: 10000),
               String(repeating: "<a b='", count: 10000), "[x]: /u\n\n" + String(repeating: "[", count: 5000) + String(repeating: "][x", count: 5000),
               String(repeating: "(http://a", count: 10000), "www.a.b" + String(repeating: ")", count: 20000), String(repeating: "*a ", count: 20000) + String(repeating: "a_ ", count: 20000)] {
    expect(try AttributedString(markdown: text).characters.count > 1000, true)
  }
  var extended = AttributedString.MarkdownParsingOptions(); extended.allowsExtendedAttributes = true
  expect(try AttributedString(markdown: String(repeating: "^[a](\\'", count: 20000), options: extended).characters.count > 1000, true)
  let slow = max(1, ProcessInfo.processInfo.environment["APKSIM_TEST_SLOW"].flatMap(Double.init) ?? 1)  // as in tests/apptest.py
  expect(Date().timeIntervalSince(begun) < 20 * slow, true)
  let full = try AttributedString(markdown: "# Title\n\nOne\ntwo.\n\n- a\n- b\n\n1. x\n\n> q\n\n```swift\nlet x\n```\n\n| A | B |\n|---|--:|\n| 1 | 2 |\n\n---")
  expect(full.runs.map { r in String(full[r.range].characters) }, ["Title", "One", " ", "two.", "a", "b", "x", "q", "let x\n", "A", "B", "1", "2", "\u{2E3B}"])
  let kinds = full.runs.compactMap { $0.presentationIntent?.components.map(\.kind) }
  expect(kinds[0], [.header(level: 1)]); expect(kinds[1], [.paragraph]); expect(kinds[4], [.paragraph, .listItem(ordinal: 1), .unorderedList])
  expect(kinds[6], [.paragraph, .listItem(ordinal: 1), .orderedList]); expect(kinds[7], [.paragraph, .blockQuote]); expect(kinds[8], [.codeBlock(languageHint: "swift")])
  expect(kinds[13], [.thematicBreak])
  expect(kinds[9].dropLast(), [.tableCell(columnIndex: 0), .tableHeaderRow]); if case .table(let columns)? = kinds[9].last { expect(columns.map(\.alignment), [.left, .right]) } else { fail("no table") }

  let ns = NSAttributedString(try AttributedString(markdown: "a **b**")); expect(ns.length, 3)
  expect(ns.attribute(.inlinePresentationIntent, at: 2, effectiveRange: nil) as? UInt, 2)
  let link = NSMutableAttributedString(string: "xy"); link.addAttribute(NSAttributedString.Key("NSLink"), value: URL(string: "http://h")!, range: NSRange(location: 1, length: 1)); let back = AttributedString(link)
  expect(back.runs.count, 2); expect(back.runs.map { $0.link?.host }, [nil, "h"])
  expect(try JSONDecoder().decode(AttributedString.self, from: JSONEncoder().encode(full)), full)
}
extension AttributedString {
  /// "text|intent<link>" of each run.
  var runsForCheck: [String] {
    runs.map { r in
      String(self[r.range].characters) + "|" + (r.inlinePresentationIntent.map { "\($0.rawValue)" } ?? "") + (r.link.map { "<\($0.absoluteString)>" } ?? "")
    }
  }
}
