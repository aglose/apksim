import Foundation

/// A color of an asset catalog: Xcode writes a constant for each, `.accent` for "Accent".
public struct ColorResource: Hashable, @unchecked Sendable {
  let name: String
  let bundle: Bundle
  public init(name: String, bundle: Bundle) { self.name = name; self.bundle = bundle }
  /// For the frameworks that show it.
  public var _apx: (name: String, bundle: Bundle) { (name, bundle) }
}

/// An image of an asset catalog.
public struct ImageResource: Hashable, @unchecked Sendable {
  let name: String
  let bundle: Bundle
  public init(name: String, bundle: Bundle) { self.name = name; self.bundle = bundle }
  public var _apx: (name: String, bundle: Bundle) { (name, bundle) }
}

/// A preview is constructed by the development host. Launching the app never runs its body.
public struct Preview {
  public enum ViewTraits {}
  public let displayName: String?
  public init(_apxName name: String?) { displayName = name }
}
public struct PreviewTrait<T> {}
