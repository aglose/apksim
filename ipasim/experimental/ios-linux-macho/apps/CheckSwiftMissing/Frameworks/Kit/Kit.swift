import Foundation

@objc open class BaseController: NSObject {
  public required override init() {}
  open var greeting: String { "base" }
  public var n = 3
}
