// The first thing that a Swift program needs: the standard library, its bridging classes and generic metadata.
var ages = ["Ada": 36, "Grace": 85]
ages["Alan"] = 41
for (name, age) in ages.sorted(by: { $0.key < $1.key }) { print("\(name) is \(age)") }
print("DONE \(ages.count) people, 0 failed")
