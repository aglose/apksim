import Foundation

struct Trip: Codable, Equatable {
  struct Stop: Codable, Equatable { var city: String; var at: Date; var tags: Set<String> = [] }
  enum Kind: String, Codable { case rail, road }
  enum Extra: Codable, Equatable { case none, price(Decimal, currency: String) }
  var id: UUID; var name: String; var kind: Kind; var stops: [Stop]; var link: URL?; var photo: Data; var scores: [String: Double]; var extra: Extra
}

func checkCoding() throws {
  let trip = Trip(id: UUID(), name: "Über \"land\"\n/", kind: .rail, stops: [.init(city: "Ulm", at: moment, tags: ["a"])], link: URL(string: "http://h/x"), photo: Data([1, 2]), scores: ["b": 1.5, "a": 2], extra: .price(Decimal(string: "19.99")!, currency: "EUR"))
  let json = JSONEncoder(); expect(try JSONDecoder().decode(Trip.self, from: json.encode(trip)), trip)
  json.dateEncodingStrategy = .iso8601; json.keyEncodingStrategy = .convertToSnakeCase; json.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  struct Small: Codable, Equatable { var firstName: String?; var bornAt: Date; var path = "/a"; var n = 1.0; var big = Int64.max }
  let small = Small(firstName: nil, bornAt: moment)
  expect(String(decoding: try json.encode(small), as: UTF8.self), #"{"big":9223372036854775807,"born_at":"2025-12-24T09:41:05Z","n":1,"path":"/a"}"#)
  let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; decoder.keyDecodingStrategy = .convertFromSnakeCase; expect(try decoder.decode(Small.self, from: json.encode(small)), small)
  json.outputFormatting = [.prettyPrinted, .sortedKeys]; json.keyEncodingStrategy = .useDefaultKeys; expect(String(decoding: try json.encode(["a": [1, 2], "b": []]), as: UTF8.self), "{\n  \"a\" : [\n    1,\n    2\n  ],\n  \"b\" : [\n\n  ]\n}")
  if case DecodingError.typeMismatch(_, let c) = thrown({ _ = try JSONDecoder().decode([String: Int].self, from: Data(#"{"a":"x"}"#.utf8)) }) { expect(c.codingPath.map(\.stringValue), ["a"]) } else { fail("no typeMismatch") }
  if case DecodingError.keyNotFound(let k, _) = thrown({ _ = try JSONDecoder().decode(Small.self, from: Data("{}".utf8)) }) { expect(k.stringValue, "bornAt") } else { fail("no keyNotFound") }
  if case DecodingError.dataCorrupted = thrown({ _ = try JSONDecoder().decode([Int].self, from: Data("[1,".utf8)) }) { passed += 1 } else { fail("no dataCorrupted") }
  if case EncodingError.invalidValue = thrown({ _ = try JSONEncoder().encode([Double.nan]) }) { passed += 1 } else { fail("no invalidValue") }
  json.dateEncodingStrategy = .secondsSince1970; json.outputFormatting = []; expect(String(decoding: try json.encode([moment]), as: UTF8.self), "[1766569265]")
  json.dataEncodingStrategy = .custom { d, e in var c = e.singleValueContainer(); try c.encode(d.count) }; expect(String(decoding: try json.encode([Data([1, 2])]), as: UTF8.self), "[2]")

  for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
    let plist = PropertyListEncoder(); plist.outputFormat = format
    let data = try plist.encode(trip); expect(try PropertyListDecoder().decode(Trip.self, from: data), trip)
    let object = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]; expect(object?["kind"] as? String, "rail")
    expect((object?["photo"] as? Data)?.count, 2); expect((object?["stops"] as? [[String: Any]])?[0]["at"] as? Date, moment)
  }
  let any = try JSONSerialization.jsonObject(with: Data(#"{"a":[1,2.5,true,null,"x"]}"#.utf8)) as? [String: Any]; let items = any?["a"] as? [Any]
  expect(items?[0] as? Int, 1); expect(items?[1] as? Double, 2.5); expect(items?[2] as? Bool, true); expect(items?[3] is NSNull); expect(items?[4] as? String, "x")
  let written = try JSONSerialization.data(withJSONObject: ["k": ["a", 1, false]] as [String: Any])
  expect(String(decoding: written, as: UTF8.self), #"{"k":["a",1,false]}"#)

  let archiver = NSKeyedArchiver(requiringSecureCoding: true); try archiver.encodeEncodable(trip, forKey: "t"); archiver.finishEncoding()
  let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData); expect(unarchiver.decodeDecodable(Trip.self, forKey: "t"), trip)
  func round<T: Codable & Equatable>(_ v: T, line: Int = #line) { expect(try JSONDecoder().decode([T].self, from: JSONEncoder().encode([v])), [v], line: line) }
  round(IndexPath(indexes: [2, 1])); round(IndexSet([1, 5])); round(Locale(identifier: "de_DE")); round(TimeZone(identifier: "Asia/Tokyo")!)
  round(DateComponents(year: 2025, month: 2)); round(Calendar(identifier: .buddhist))
  round(Measurement(value: 2, unit: UnitLength.feet)); round(DateInterval(start: moment, duration: 3)); round(URLComponents(string: "http://h/p?q#f")!)
  round(CharacterSet(charactersIn: "ab")); round(PersonNameComponents()); round(Decimal(string: "0.1")!)
  round(NSRange(location: 1, length: 2)); round(Data([5])); round(UUID())
}
