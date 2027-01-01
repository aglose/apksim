// A framework of a later iOS than the app's minimum: weakly linked, and used behind #available.
public struct Glow { public var radius: Int; public init(radius: Int) { self.radius = radius } }
@available(iOS 99, *) public func shine(_ glow: Glow) -> Int { glow.radius }
