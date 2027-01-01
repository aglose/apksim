// Exercise the internal lookup used by precompiled clients without a storefront.
import Foundation

let bytes = Data(#"{"a":{"name":"value","n":23.125,"s":"2.125","bad":"7?","absent":null},"flag":true,"list":[1,2]}"#.utf8)
let root = try JSONDecoder().decode(BackingValue.self, from: bytes)
let a = root["a"]
precondition(a["absent"] == .nil && a["missing"] == .nil)
precondition(a["name"]["missing"] == .nil)
precondition(Decimal(a["n"]) == Decimal(23125) / 1000)
precondition(Decimal(a["s"]) == Decimal(2125) / 1000)
precondition(Decimal(a["bad"]) == nil && Decimal(root["flag"]) == nil)
precondition(String(root["list"]) == nil)
var calls = 0
func fallback() -> String {
    calls += 1
    return "fallback"
}
precondition(root.value(atKeyPath: "a", "name", sentinel: fallback(), transform: String.init) == "value")
precondition(calls == 0)
precondition(root.value(atKeyPath: "a", "n", sentinel: fallback(), transform: String.init) == "fallback")
precondition(root.value(atKeyPath: "a", "missing", sentinel: fallback(), transform: String.init) == "fallback")
precondition(calls == 2)
print("Backing value checks passed")
