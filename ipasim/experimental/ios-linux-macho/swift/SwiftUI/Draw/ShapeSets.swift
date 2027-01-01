// Shapes and paths as sets of points: union, intersection and the others. CoreGraphics does it, with lines in the place of curves.
#if canImport(UIKit)
import CoreGraphics
import Foundation

extension Path {
  private func with(_ o: Path?, _ eo: Bool, _ f: (CGPath, CGPath, Bool) -> CGPath?) -> Path { Path(f(cgPath, o?.cgPath ?? CGMutablePath(), eo) ?? CGMutablePath()) }
  public func normalized(eoFill: Bool = true) -> Path { with(nil, eoFill) { p, _, e in CGPathCreateCopyByNormalizing(p, e) } }
  public func intersection(_ other: Path, eoFill: Bool = false) -> Path { with(other, eoFill) { CGPathCreateCopyByIntersectingPath($0, $1, $2) } }
  public func union(_ other: Path, eoFill: Bool = false) -> Path { with(other, eoFill) { CGPathCreateCopyByUnioningPath($0, $1, $2) } }
  public func subtracting(_ other: Path, eoFill: Bool = false) -> Path { with(other, eoFill) { CGPathCreateCopyBySubtractingPath($0, $1, $2) } }
  public func symmetricDifference(_ other: Path, eoFill: Bool = false) -> Path { with(other, eoFill) { CGPathCreateCopyBySymmetricDifferenceOfPath($0, $1, $2) } }
  public func lineIntersection(_ other: Path, eoFill: Bool = false) -> Path { with(other, eoFill) { CGPathCreateCopyOfLineByIntersectingPath($0, $1, $2) } }
  public func lineSubtraction(_ other: Path, eoFill: Bool = false) -> Path { with(other, eoFill) { CGPathCreateCopyOfLineBySubtractingPath($0, $1, $2) } }
}
struct _ApxSetShape<A: Shape, B: Shape>: Shape {
  enum Kind { case union, intersection, subtracting, symmetricDifference, lineIntersection, lineSubtraction }
  var a: A, b: B
  let kind: Kind, eo: Bool
  var animatableData: AnimatablePair<A.AnimatableData, B.AnimatableData> { get { .init(a.animatableData, b.animatableData) } set { a.animatableData = newValue.first; b.animatableData = newValue.second } }
  func path(in r: CGRect) -> Path {
    let p = a.path(in: r), q = b.path(in: r)
    switch kind {
    case .union: return p.union(q, eoFill: eo)
    case .intersection: return p.intersection(q, eoFill: eo)
    case .subtracting: return p.subtracting(q, eoFill: eo)
    case .symmetricDifference: return p.symmetricDifference(q, eoFill: eo)
    case .lineIntersection: return p.lineIntersection(q, eoFill: eo)
    case .lineSubtraction: return p.lineSubtraction(q, eoFill: eo)
    }
  }
  func sizeThatFits(_ p: ProposedViewSize) -> CGSize { a.sizeThatFits(p) }
}
extension Shape {
  nonisolated public func intersection<T: Shape>(_ other: T, eoFill: Bool = false) -> some Shape { _ApxSetShape(a: self, b: other, kind: .intersection, eo: eoFill) }
  nonisolated public func union<T: Shape>(_ other: T, eoFill: Bool = false) -> some Shape { _ApxSetShape(a: self, b: other, kind: .union, eo: eoFill) }
  nonisolated public func subtracting<T: Shape>(_ other: T, eoFill: Bool = false) -> some Shape { _ApxSetShape(a: self, b: other, kind: .subtracting, eo: eoFill) }
  nonisolated public func symmetricDifference<T: Shape>(_ other: T, eoFill: Bool = false) -> some Shape { _ApxSetShape(a: self, b: other, kind: .symmetricDifference, eo: eoFill) }
  nonisolated public func lineIntersection<T: Shape>(_ other: T, eoFill: Bool = false) -> some Shape { _ApxSetShape(a: self, b: other, kind: .lineIntersection, eo: eoFill) }
  nonisolated public func lineSubtraction<T: Shape>(_ other: T, eoFill: Bool = false) -> some Shape { _ApxSetShape(a: self, b: other, kind: .lineSubtraction, eo: eoFill) }
}
#endif
