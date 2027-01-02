import Base
import Foundation
open class Branch: Node { public var leaves = 3; open override func title() -> String { super.title() + " with \(leaves)" }; open override var weight: Int { super.weight + leaves } }
open class Slider: Control { public var steps = [1, 2, 3]; open override func activate() -> Int { super.activate() + steps.count } }
extension Point: Drawable { public func draw() -> String { "point \(x),\(y)" } }
extension Control { @objc public func addedInMiddle() -> Int { value + 100 } }
