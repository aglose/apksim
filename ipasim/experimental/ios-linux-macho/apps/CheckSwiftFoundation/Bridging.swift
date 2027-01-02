import Foundation

final class Observed: NSObject { @objc dynamic var level = 1; @objc dynamic var name: String? = nil }
struct Plain: Equatable { var x = 1 }

func checkBridging() throws {
  let text: NSString = "héllo"; expect(text as String, "héllo"); expect(("wörld" as NSString).length, 5); expect(text.appending("!"), "héllo!")
  let short = NSString(data: Data([97, 0, 98]), encoding: String.Encoding.utf8.rawValue)!
  let small = short as String
  expect(Array(small.utf8), [97, 0, 98])
  expect((small as NSString) === short, true)
  let long = String(repeating: "abc", count: 1000); expect((long as NSString).length, 3000); expect((long as NSString) as String, long)
  let list = [1, 2, 3] as NSArray; expect(list.count, 3); expect(list as? [Int], [1, 2, 3]); expectNil(list as? [String]); expect(list[1] as? Int, 2)
  expect(list.map { $0 as! Int }, [1, 2, 3])
  let dict = ["a": 1, "b": 2] as NSDictionary; expect(dict["a"] as? Int, 1); expect(dict as? [String: Int], ["a": 1, "b": 2])
  expect(Set(dict.allKeys as! [String]), ["a", "b"])
  let set = Set(["x", "y"]) as NSSet; expect(set.contains("x")); expect(set as? Set<String>, ["x", "y"])
  let mixed: [Any] = [1, "two", 3.5, true, Plain(), Date(timeIntervalSince1970: 0), URL(string: "http://h")!, UUID(), Data([1])]
  let array = mixed as NSArray; expect(array.count, 9); expect(array[4] as? Plain, Plain()); expect(array[5] is NSDate); expect(array[6] is NSURL)
  expect(array[7] is NSUUID); expect(array[8] is NSData)
  expect((array[3] as? NSNumber) === (true as NSNumber)); expect(array[0] is NSNumber); expect(array[2] as? Double, 3.5)
  expect((5 as NSNumber).intValue, 5); expect((5 as NSNumber) as? UInt8, 5); expectNil((300 as NSNumber) as? UInt8); expectNil((1.5 as NSNumber) as? Int)
  expect((1 as NSNumber) as? Bool, true)
  expect(NSNumber(value: 2.5) as? Double, 2.5); expect(NSNumber(value: true).boolValue); expect(CGFloat(2.5) as NSNumber, 2.5)
  let date = moment as NSDate; expect(date.timeIntervalSince1970, 1_766_569_265); expect(date as Date, moment)
  let data = Data([1, 2, 3]) as NSData; expect(data.length, 3); expect(data as Data, Data([1, 2, 3])); expect(NSMutableData(data: data as Data).length, 3)
  let url = URL(string: "http://example.com/a?b#c")! as NSURL; expect(url.host, "example.com"); expect(url.absoluteString, "http://example.com/a?b#c")
  expect(url as URL, URL(string: "http://example.com/a?b#c")!)
  expect(NSURL(string: "http://example.com/x")! as URL == URL(string: "http://example.com/x")!); expect(url.query, "b")
  expect(url.isEqual(NSURL(string: "http://example.com/a?b#c")))
  let id = UUID(); expect((id as NSUUID).uuidString, id.uuidString); expect(NSUUID(uuidString: id.uuidString)! as UUID, id)
  expect(NSDictionary() as? [String: Any] != nil); expect((NSDictionary() as! [NSAttributedString.Key: Any]).isEmpty); expect(NSArray() as? [Int], []); expect(NSSet() as? Set<Int>, [])
  let path = IndexPath(indexes: [1, 3]); expect((path as NSIndexPath).length, 2); expect((path as NSIndexPath) as IndexPath, path)
  expect((IndexSet([1, 2, 5]) as NSIndexSet).count, 3); expect(NSIndexSet(index: 4) as IndexSet, [4])
  expect((CharacterSet(charactersIn: "ab") as NSCharacterSet).characterIsMember(97))
  let locale = Locale(identifier: "de_DE") as NSLocale; expect(locale.localeIdentifier, "de_DE"); expect(locale as Locale, Locale(identifier: "de_DE"))
  expect(NSLocale(localeIdentifier: "fr_FR") as Locale, Locale(identifier: "fr_FR"))
  let zone = TimeZone(identifier: "Europe/Berlin")! as NSTimeZone; expect(zone.name, "Europe/Berlin"); expect(zone.secondsFromGMT(for: moment), 3600)
  expect((zone as TimeZone).identifier, "Europe/Berlin")
  let calendar = Calendar(identifier: .gregorian) as NSCalendar; expect(calendar.calendarIdentifier, .gregorian); expect((calendar as Calendar).identifier, .gregorian)
  expect((DateComponents(year: 2025, month: 12) as NSDateComponents).month, 12); expect((URLQueryItem(name: "a", value: "b") as NSURLQueryItem).value, "b")
  let c = URLComponents(string: "http://h/p?q")! as NSURLComponents; expect(c.path, "/p"); c.path = "/z"; expect(c.string, "http://h/z?q")
  expect((c as URLComponents).path, "/z")
  expect((URLRequest(url: URL(string: "http://h")!) as NSURLRequest).url?.host, "h"); expect((Decimal(string: "1.5")! as NSDecimalNumber).stringValue, "1.5")
  expect(NSValue(range: NSRange(location: 1, length: 2)).rangeValue.length, 2)
  expect((Measurement(value: 1, unit: UnitMass.grams) as NSMeasurement).doubleValue, 1); expect((moment as AnyObject) is NSDate); expect((id as Any) as? UUID, id)

  let o = Observed(); var seen: [String] = []
  let token = o.observe(\.level, options: [.old, .new]) { _, change in seen.append("\(change.oldValue!)>\(change.newValue!)") }
  o.level = 2; o.level = 5; token.invalidate(); o.level = 6; expect(seen, ["1>2", "2>5"])
  let nameToken = o.observe(\.name, options: [.initial, .new]) { o, _ in seen.append(o.name ?? "-") }; o.name = "n"; expect(Array(seen.dropFirst(2)), ["-", "n"]); nameToken.invalidate()
  expect(o.value(forKey: "level") as? Int, 6); expect(NSExpression(forKeyPath: \Observed.level).keyPath, "level")

  let center = NotificationCenter(), name = Notification.Name("N"); var got: Notification?
  let observer = center.addObserver(forName: name, object: nil, queue: nil) { got = $0 }
  center.post(name: name, object: o, userInfo: ["k": 1]); expect(got?.userInfo?["k"] as? Int, 1); expect(got?.object as? Observed === o)
  expect(got?.name, name); center.removeObserver(observer)
  center.post(Notification(name: name, object: 7)); expect(got?.object as? Observed === o)

  expect(NSArray(array: [3, 1, 2]).sortedArray(using: [NSSortDescriptor(key: "self", ascending: true)]) as? [Int], [1, 2, 3])
  let people = [["n": "b", "a": 2], ["n": "a", "a": 3]] as NSArray
  expect((people.filtered(using: NSPredicate(format: "a > %d AND n == %@", 2, "a"))).count, 1); expect(NSPredicate(format: "SELF BEGINSWITH 'ab'").evaluate(with: "abc"))
  let bytes = try NSKeyedArchiver.archivedData(withRootObject: ["x": [1, 2]] as NSDictionary, requiringSecureCoding: true)
  expect(try NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSDictionary.self, NSArray.self, NSString.self, NSNumber.self], from: bytes) as? [String: [Int]], ["x": [1, 2]])
  UserDefaults.standard.set(["a", "b"], forKey: "list"); UserDefaults.standard.set(URL(string: "http://h/x"), forKey: "u")
  expect(UserDefaults.standard.stringArray(forKey: "list"), ["a", "b"]); expect(UserDefaults.standard.url(forKey: "u")?.path, "/x")
  let scan = Scanner(string: "12 apples 3.5"); expect(scan.scanInt(), 12); expect(scan.scanUpToString("3"), "apples "); expect(scan.scanDouble(), 3.5)
  expect(scan.isAtEnd)
  let undo = UndoManager(); undo.registerUndo(withTarget: o) { $0.level = 0 }; undo.undo(); expect(o.level, 0)
  let progress = Progress(totalUnitCount: 4); progress.completedUnitCount = 1; expect(progress.fractionCompleted, 0.25)
}
