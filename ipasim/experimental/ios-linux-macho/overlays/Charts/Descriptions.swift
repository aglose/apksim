// What the options of a chart say of themselves.
// UNDOCUMENTED: the texts. Here what an app writes for them.
import CoreGraphics
import Foundation

extension AxisMarkPosition: CustomStringConvertible { public var description: String { "\(kind)" } }
extension AxisMarkPreset: CustomStringConvertible { public var description: String { "\(kind)" } }
extension AxisValueLabelOrientation: CustomStringConvertible { public var description: String { "\(kind)" } }
extension AxisValueLabelCollisionResolution: CustomStringConvertible {
  public var description: String {
    guard case .greedy(let priority, let spacing) = kind else { return "\(kind)" }
    return "greedy(priority: \(priority), minimumSpacing: \(said(spacing)))"
  }
}
extension AxisMarkValues: CustomStringConvertible {
  public var description: String {
    var parts: [String] = [], name = "stride"
    switch kind {
    case .automatic(let stride, let count):
      name = "automatic"
      if let stride { parts.append("minimumStride: \(stride)") }
      if let count { parts.append("desiredCount: \(count)") }
    case .stride(let step): parts.append("by: \(step)")
    case .calendar(let component, let count, _): parts += ["by: \(component)", "count: \(count)"]
    case .these(let values): return "\(values.map(\.text))"
    }
    if let low { parts.append("roundLowerBound: \(low)") }
    if let high { parts.append("roundUpperBound: \(high)") }
    return parts.isEmpty ? name : "\(name)(\(parts.joined(separator: ", ")))"
  }
}
extension AxisTick.Length: CustomStringConvertible {
  public var description: String {
    switch kind {
    case .automatic: return "automatic"
    case .label(let more): return "label(extendPastBy: \(more))"
    case .longestLabel(let more): return "longestLabel(extendPastBy: \(more))"
    case .points(let length): return "\(length)"
    }
  }
}
extension InterpolationMethod: CustomStringConvertible {
  public var description: String {
    switch kind {
    case .cardinal: return "cardinal(tension: \(value))"
    case .catmullRom: return "catmullRom(alpha: \(value))"
    default: return "\(kind)"
    }
  }
}
extension MarkDimension: CustomStringConvertible { public var description: String { kind == .automatic ? "automatic" : "\(kind)(\(value))" } }
extension MarkStackingMethod: CustomStringConvertible { public var description: String { "\(kind)" } }

private func said(_ v: CGFloat?) -> String { v.map { "\($0)" } ?? "nil" }
private extension _ApxDatum {
  var text: String {
    switch self { case .number(let n): "\(n)"; case .date(let n): "\(Date(timeIntervalSinceReferenceDate: n))"; case .category(let s): s }
  }
}
