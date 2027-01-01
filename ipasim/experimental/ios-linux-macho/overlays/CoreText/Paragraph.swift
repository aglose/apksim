@_exported import CoreText
import CoreGraphics
import Foundation

// What an AttributedString says of a whole paragraph.
extension AttributedString {
  /// How high the lines are, by the largest font on each.
  public struct LineHeight: Hashable, Codable, Sendable {
    /// For who lays the text out.
    public enum _ApxKind: Hashable, Codable, Sendable { case fonts, points(CGFloat), size(times: CGFloat, plus: CGFloat) }
    public let _apx: _ApxKind
    private init(_ k: _ApxKind) { _apx = k }
    public static var variable: LineHeight { LineHeight(.fonts) }
    public static func exact(points: CGFloat) -> LineHeight { LineHeight(.points(points)) }
    public static func multiple(factor: CGFloat) -> LineHeight { LineHeight(.size(times: factor, plus: 0)) }
    public static func leading(increase: CGFloat) -> LineHeight { LineHeight(.size(times: 1, plus: increase)) }
    /// UNDOCUMENTED: the three factors.
    public static var tight: LineHeight { multiple(factor: 1.1) }
    public static var normal: LineHeight { multiple(factor: 1.2) }
    public static var loose: LineHeight { multiple(factor: 1.5) }
  }
  public enum TextAlignment: Hashable, CaseIterable, Codable, Sendable { case left, right, center }
}
extension AttributeScopes {
  public struct CoreTextAttributes {
    /// UNDOCUMENTED: the names.
    public enum LineHeightAttribute: CodableAttributedStringKey { public typealias Value = AttributedString.LineHeight; public static let name = "CTLineHeight" }
    public enum TextAlignmentAttribute: CodableAttributedStringKey { public typealias Value = AttributedString.TextAlignment; public static let name = "CTTextAlignment" }
  }
}
