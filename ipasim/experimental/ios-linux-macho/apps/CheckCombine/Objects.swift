import Combine

private class Base: ObservableObject {
  @Published var name = "a"
  var plain = 0
}
private class Derived: Base {
  @Published var count = 0
}
private final class Generic<Element>: ObservableObject {
  var before: Element
  @Published var items: [Element] = []
  init(_ before: Element) { self.before = before }
}
private final class Below: Derived { let more = "x"; @Published var last: Int? }
private final class Silent: ObservableObject { var value = 0 { willSet { objectWillChange.send() } } }
private final class Own: ObservableObject {
  let objectWillChange = PassthroughSubject<Int, Never>()
  @Published var value = 0
}
private final class Follower { @Published var value = 0; @Published var text = "" }

func objects() {
  let object = Derived()
  var changes = 0
  let sink = object.objectWillChange.sink { changes += 1 }
  object.name = "b"
  object.count += 1
  object.plain = 1
  expect(changes, 2, "of both classes")
  expect(object.objectWillChange === object.objectWillChange, true)

  // The old value is still there when they hear of it.
  var seen: [String] = []
  let watcher = object.$name.sink { seen.append("\(object.name)>\($0)") }
  object.name = "c"
  expect(seen, ["b>b", "b>c"])
  expect(object.name, "c")
  let will = object.objectWillChange.sink { seen.append("will \(object.name)") }
  object.name = "d"
  expect(seen, ["b>b", "b>c", "will c", "c>d"])

  let below = Below()
  var count = 0
  let belows = below.objectWillChange.sink { count += 1 }
  below.last = 1
  below.count = 2
  below.name = "z"
  expect(count, 3)

  let generic = Generic((1, "x", 2.0))
  let generics = generic.objectWillChange.sink { count += 1 }
  generic.items.append((2, "y", 3))
  expect(count, 4)
  expect(generic.items.count, 1)

  // Two objects of a class are two.
  let other = Derived()
  other.name = "q"
  expect(changes, 4, "two of c and d, none of another object's")

  let silent = Silent()
  let silents = silent.objectWillChange.sink { count += 1 }
  silent.value = 1
  expect(count, 5)
  expect(silent.objectWillChange === silent.objectWillChange, true)
  expect(silent.objectWillChange === Silent().objectWillChange, false)

  let own = Own()
  let owns = own.objectWillChange.sink { count += $0 }
  own.value = 3
  own.objectWillChange.send(10)
  expect(count, 15)
  expect(own.$value.all(), "3")
  _ = (sink, watcher, will, belows, generics, silents, owns)

  // A subscription to a property does not keep the object, and the object ends one to itself.
  weak var gone: Follower?
  let subject = PassthroughSubject<Int, Never>()
  let source = Source<Int, Never>()
  do {
    let follower = Follower()
    gone = follower
    subject.assign(to: &follower.$value)
    subject.map { "\($0)" }.assign(to: &follower.$text)
    source.assign(to: &follower.$value)
    subject.send(7)
    expect(follower.value, 7)
    expect(follower.text, "7")
    source.send(8)
    expect(follower.value, 8)
  }
  expect(gone == nil, true)
  expect(source.log(), "unlimited cancel")
  subject.send(9)

  // A publisher outlives the object and says no more.
  var publisher: Published<Int>.Publisher?
  do {
    let follower = Follower()
    publisher = follower.$value
  }
  expect(publisher!.all(), "0")
  // One property's publisher put in place of another's
  let one = Derived(), two = Derived()
  var told = 0
  let tells = one.objectWillChange.sink { told += 1 }
  one.$count = two.$count
  one.count = 5
  expect(two.count, 5)
  expect(told, 1)
  _ = tells
}
