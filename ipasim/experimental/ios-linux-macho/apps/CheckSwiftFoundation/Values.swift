import Foundation

func checkValues() throws {
  var data = Data([1, 2, 3])
  data.append(contentsOf: [4, 5]); expect(data.count, 5); expect(Array(data[1..<3]), [2, 3]); expect("\(data)", "5 bytes")
  data.replaceSubrange(0..<2, with: [9]); expect(data, Data([9, 3, 4, 5])); expect(data.base64EncodedString(), "CQMEBQ==")
  expect(Data(base64Encoded: "CQMEBQ=="), data); expectNil(Data(base64Encoded: "C*"))
  expect(data.firstRange(of: Data([4, 5])), 2..<4); expect(data.subdata(in: 1..<3), Data([3, 4])); expect(data.dropFirst().startIndex, 1)
  var big = Data(count: 100_000); big[99_999] = 7; let copy = big; big[0] = 1
  expect(copy[0], 0); expect(big[0], 1); expect(copy.last, 7); expect(big.withUnsafeBytes { $0.count }, 100_000); expect(MemoryLayout<Data>.size, 16)
  expect(big.hashValue == copy.hashValue, false); expect(Data(repeating: 65, count: 3).map { $0 }, [65, 65, 65])
  expect(big.advanced(by: 99_999), Data([7])); expect(Data(buffer: UnsafeBufferPointer(start: [1, 2] as [UInt16], count: 2)).count, 4)

  expect(moment.timeIntervalSinceReferenceDate, 788_262_065); expect(moment + 60 > moment); expect(moment.distance(to: moment + 5), 5)
  expect("\(Date(timeIntervalSinceReferenceDate: 0))", "2001-01-01 00:00:00 +0000"); expect(Date.distantPast < Date.distantFuture)
  expect(Date(timeInterval: 10, since: moment).timeIntervalSince(moment), 10); expect(MemoryLayout<Date>.size, 8)

  let id = UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!
  expect(id.uuidString, "E621E1F8-C36C-495A-93FC-0C247A3E6E5F"); expect(id.uuid.0, 0xE6); expectNil(UUID(uuidString: "E621")); expect(UUID() == UUID(), false)
  expect("\(id)", id.uuidString); expect(MemoryLayout<UUID>.size, 16)

  let url = URL(string: "https://me:secret@example.com:8080/a%20b/c.txt?q=1&r=x%26y#end")!
  expect(url.scheme, "https"); expect(url.host, "example.com"); expect(url.port, 8080); expect(url.path, "/a b/c.txt"); expect(url.query, "q=1&r=x%26y")
  expect(url.fragment, "end")
  expect(url.user, "me"); expect(url.password, "secret"); expect(url.lastPathComponent, "c.txt"); expect(url.pathExtension, "txt")
  expect(url.pathComponents, ["/", "a b", "c.txt"])
  expect(url.deletingPathExtension().lastPathComponent, "c")
  expect(url.deletingLastPathComponent().absoluteString, "https://me:secret@example.com:8080/a%20b/?q=1&r=x%26y#end")
  expect(URL(string: "../x", relativeTo: URL(string: "http://h/a/b/c"))!.absoluteString, "http://h/a/x")
  expect(URL(string: "x", relativeTo: URL(string: "http://h/a/"))!.absoluteURL.path, "/a/x")
  expectNil(URL(string: "")); expect(URL(fileURLWithPath: "/tmp/ä").absoluteString, "file:///tmp/%C3%A4")
  expect(URL(fileURLWithPath: "/tmp/x", isDirectory: true).hasDirectoryPath)
  if #available(iOS 16, *) {
    expect(url.host(), "example.com"); expect(url.path(), "/a%20b/c.txt"); expect(url.path(percentEncoded: false), "/a b/c.txt"); expect(url.query(), "q=1&r=x%26y")
    expect(URL(string: "http://h/a")!.appending(path: "b/c").absoluteString, "http://h/a/b/c")
    expect(URL(string: "http://h/a")!.appending(queryItems: [URLQueryItem(name: "k", value: "v w")]).absoluteString, "http://h/a?k=v%20w")
    expect(URL(filePath: "/tmp/f.txt").path(), "/tmp/f.txt"); expect(URL(string: "http://h/a")!.appending(components: "x", "y").absoluteString, "http://h/a/x/y")
    expect(URL.documentsDirectory.lastPathComponent, "Documents"); expect(URL.temporaryDirectory.isFileURL)
  }
  expect(URL(string: "http://h/a")!.appendingPathComponent("b").absoluteString, "http://h/a/b"); expect(url == URL(string: url.absoluteString))
  expect(Set([url, url]).count, 1)

  var parts = URLComponents(string: "https://example.com/search?q=a%20b&empty")!
  expect(parts.queryItems, [URLQueryItem(name: "q", value: "a b"), URLQueryItem(name: "empty", value: nil)]); expect(parts.path, "/search")
  parts.queryItems = [URLQueryItem(name: "x", value: "1+1=2&3")]; parts.path = "/ü"; parts.fragment = "f"
  expect(parts.string, "https://example.com/%C3%BC?x=1+1%3D2%263#f"); expect(parts.percentEncodedPath, "/%C3%BC"); expect(parts.url?.host, "example.com")
  parts = URLComponents(); parts.scheme = "app"; parts.host = "h"; parts.path = "/p"; expect(parts.url?.absoluteString, "app://h/p")

  var request = URLRequest(url: url, timeoutInterval: 5)
  request.httpMethod = "POST"; request.setValue("a", forHTTPHeaderField: "X-One"); request.addValue("b", forHTTPHeaderField: "x-one"); request.httpBody = data
  let other = request; request.httpMethod = "PUT"
  expect(other.httpMethod, "POST"); expect(other.value(forHTTPHeaderField: "x-ONE"), "a,b"); expect(other.timeoutInterval, 5); expect(other.httpBody, data)
  expect(other == request, false)
  expect(other.allHTTPHeaderFields ?? [:], ["X-One": "a,b"])

  let path: IndexPath = [1, 2]
  expect(path.count, 2); expect(path[1], 2); expect(path.appending(3), [1, 2, 3]); expect(path < [1, 3]); expect(path.dropLast(), [1]); expect("\(path)", "[1, 2]")
  var set = IndexSet(integersIn: 3...5); set.insert(9); set.remove(4)
  expect(Array(set), [3, 5, 9]); expect(set.contains(4), false); expect(set.rangeView.map { $0 }, [3..<4, 5..<6, 9..<10]); expect(set.count, 3)
  expect(set.integerGreaterThan(5), 9)
  expect(set.union([4]), [3, 4, 5, 9]); expect(set.filteredIndexSet { $0 > 3 }, [5, 9]); expect(set.first, 3)

  var letters = CharacterSet(charactersIn: "a"..."c"); letters.insert(charactersIn: "xyz")
  expect(letters.contains("b")); expect(letters.contains("d"), false); expect(letters.inverted.contains("d"))
  expect("--ab-".trimmingCharacters(in: letters.inverted), "ab")
  expect(CharacterSet.decimalDigits.isSuperset(of: CharacterSet(charactersIn: "059")))
  expect("a b&c".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), "a%20b&c")
  expect("a/b?".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), "a/b%3F"); expect(CharacterSet.whitespacesAndNewlines.contains("\n"))

  let far = Measurement(value: 5, unit: UnitLength.kilometers)
  expect(far.converted(to: .meters).value, 5000); expect(far + Measurement(value: 500, unit: .meters) == Measurement(value: 5.5, unit: .kilometers))
  expect((far * 2).value, 10)
  expect(Measurement(value: 1, unit: UnitLength.miles) > Measurement(value: 1, unit: .kilometers)); expect("\(far)", "5.0 km")
  expect(Measurement(value: 100, unit: UnitTemperature.celsius).converted(to: .fahrenheit).value.rounded(), 212)

  let price = Decimal(string: "19.99")!
  expect(price * 3, Decimal(string: "59.97")); expect("\(price / 2)", "9.995"); expect((price as NSDecimalNumber).doubleValue, 19.99)
  expect(Decimal(1) / 3 * 3 == 1, false); expect(MemoryLayout<Decimal>.size, 20)
  expect(Decimal(sign: .minus, exponent: -2, significand: 5), -0.05); expect(price.isLess(than: 20)); expect(NSDecimalNumber(decimal: price).stringValue, "19.99")
  let interval = DateInterval(start: moment, duration: 60)
  expect(interval.contains(moment + 30)); expect(interval.intersection(with: DateInterval(start: moment + 50, duration: 60))?.duration, 10)
  expect(interval.end, moment + 60)
  var name = PersonNameComponents(); name.givenName = "Ada"; name.familyName = "Lovelace"
  expect(PersonNameComponentsFormatter.localizedString(from: name, style: .default), "Ada Lovelace"); expect(name == name)
  expect(NSRange(1..<4), NSRange(location: 1, length: 3)); expect(Range(NSRange(location: 1, length: 3)), 1..<4)
  let text = "héllo wörld"; let r = text.range(of: "wörld")!
  expect(NSRange(r, in: text), NSRange(location: 6, length: 5)); expect(text[Range(NSRange(location: 0, length: 5), in: text)!], "héllo")
}
