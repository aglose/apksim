@_exported import UIKit

/// How round a corner is: so many points, or what the corner of the view around it leaves.
public struct UICornerRadius: Hashable, CustomStringConvertible, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
  let object: __UICornerRadius
  public static func fixed(_ radius: Double) -> UICornerRadius { UICornerRadius(object: .fixedRadius(radius)) }
  public static func containerConcentric(minimum: CGFloat? = nil) -> UICornerRadius {
    UICornerRadius(object: minimum.map { __UICornerRadius.containerConcentric(minimum: $0) } ?? __UICornerRadius.containerConcentric())
  }
  init(object: __UICornerRadius) { self.object = object }
  public init(floatLiteral value: Double) { self = .fixed(value) }
  public init(integerLiteral value: Int) { self = .fixed(Double(value)) }
  public var description: String { object.description }
}

/// The corners of a view: each for itself, some of them alike, or a capsule.
public struct UICornerConfiguration: Hashable, CustomStringConvertible {
  let object: __UICornerConfiguration
  init(_ object: __UICornerConfiguration) { self.object = object }
  public static func corners(radius: UICornerRadius) -> UICornerConfiguration { Self(__UICornerConfiguration(radius: radius.object)) }
  public static func corners(topLeftRadius: UICornerRadius?, topRightRadius: UICornerRadius?, bottomLeftRadius: UICornerRadius?, bottomRightRadius: UICornerRadius?) -> UICornerConfiguration {
    Self(__UICornerConfiguration(topLeftRadius: topLeftRadius?.object, topRightRadius: topRightRadius?.object, bottomLeftRadius: bottomLeftRadius?.object, bottomRightRadius: bottomRightRadius?.object))
  }
  public static func capsule(maximumRadius: Double? = nil) -> UICornerConfiguration { Self(maximumRadius.map { __UICornerConfiguration.capsule(maximumRadius: $0) } ?? __UICornerConfiguration.capsule()) }
  public static func uniformCorners(radius: UICornerRadius) -> UICornerConfiguration { Self(__UICornerConfiguration(uniformRadius: radius.object)) }
  public static func uniformEdges(leftRadius: UICornerRadius, rightRadius: UICornerRadius) -> UICornerConfiguration {
    Self(__UICornerConfiguration(uniformLeftRadius: leftRadius.object, uniformRightRadius: rightRadius.object))
  }
  public static func uniformEdges(topRadius: UICornerRadius, bottomRadius: UICornerRadius) -> UICornerConfiguration {
    Self(__UICornerConfiguration(uniformTopRadius: topRadius.object, uniformBottomRadius: bottomRadius.object))
  }
  public static func uniformBottomRadius(_ bottomRadius: UICornerRadius, topLeftRadius: UICornerRadius? = nil, topRightRadius: UICornerRadius? = nil) -> UICornerConfiguration {
    Self(__UICornerConfiguration(uniformBottomRadius: bottomRadius.object, topLeftRadius: topLeftRadius?.object, topRightRadius: topRightRadius?.object))
  }
  public static func uniformLeftRadius(_ leftRadius: UICornerRadius, topRightRadius: UICornerRadius? = nil, bottomRightRadius: UICornerRadius? = nil) -> UICornerConfiguration {
    Self(__UICornerConfiguration(uniformLeftRadius: leftRadius.object, topRightRadius: topRightRadius?.object, bottomRightRadius: bottomRightRadius?.object))
  }
  public static func uniformRightRadius(_ rightRadius: UICornerRadius, topLeftRadius: UICornerRadius? = nil, bottomLeftRadius: UICornerRadius? = nil) -> UICornerConfiguration {
    Self(__UICornerConfiguration(uniformRightRadius: rightRadius.object, topLeftRadius: topLeftRadius?.object, bottomLeftRadius: bottomLeftRadius?.object))
  }
  public static func uniformTopRadius(_ topRadius: UICornerRadius, bottomLeftRadius: UICornerRadius? = nil, bottomRightRadius: UICornerRadius? = nil) -> UICornerConfiguration {
    Self(__UICornerConfiguration(uniformTopRadius: topRadius.object, bottomLeftRadius: bottomLeftRadius?.object, bottomRightRadius: bottomRightRadius?.object))
  }
  public var description: String { object.description }
}

extension UIView {
  @MainActor @preconcurrency public var cornerConfiguration: UICornerConfiguration {
    get { UICornerConfiguration(__cornerConfiguration) }
    set { __cornerConfiguration = newValue.object }
  }
}
