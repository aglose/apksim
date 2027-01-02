import Charts
import Observation
import SwiftUI

struct Spin: CustomAnimation {
  let speed: Double
  func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? { time * speed >= 1 ? nil : value.scaled(by: time * speed) }
}
struct Nudge: ViewModifier, Animatable {
  var by: CGFloat
  var animatableData: CGFloat { get { by } set { by = newValue } }
  func body(content: Content) -> some View { content.offset(x: by) }
}
func outline(_ s: some InsettableShape, _ r: CGRect) -> CGRect { s.inset(by: 5).path(in: r).boundingRect }

@MainActor func checkSwiftUI() async throws {
  codes(Angle.degrees(30)); codes(UnitPoint.topTrailing); codes(HorizontalEdge.trailing); codes(VerticalEdge.bottom)
  for s in Font.TextStyle.allCases { codes(s) }
  for s in [Text.DateStyle.time, .date, .relative, .offset, .timer] { codes(s) }
  let red = Color.Resolved(red: 0.5, green: 0.25, blue: 0, opacity: 0.5)
  codes(red)

  expect([ControlSize.large, .mini, .regular, .extraLarge, .small].sorted(), [.mini, .small, .regular, .large, .extraLarge])
  expect(GridItem(.fixed(20)) == GridItem(.fixed(20)) && GridItem(.fixed(20)) != GridItem(.flexible()))
  expect(ProjectionTransform(CGAffineTransform(scaleX: 2, y: 2)) != ProjectionTransform())
  let mesh = { (c: Color) in MeshGradient(width: 2, height: 2, points: [[0, 0], [1, 0], [0, 1], [1, 1]], colors: [c, .red, .red, .red]) }
  expect(mesh(.blue) == mesh(.blue) && mesh(.blue) != mesh(.red))

  expect("\(Axis.horizontal) \(Axis.vertical)", "horizontal vertical")
  describes(DropProposal(operation: .copy)); describes(KeyPress.Phases.all); describes(ScrollPhase.tracking)
  describes(ScrollGeometry(contentOffset: .zero, contentSize: CGSize(width: 1, height: 2), contentInsets: EdgeInsets(), containerSize: .zero))
  expect(!Mirror(reflecting: Animation.linear).children.isEmpty)

  let square = CGRect(x: 0, y: 0, width: 100, height: 40)
  expect(ButtonBorderShape.capsule.path(in: square).boundingRect, square)
  expect(ButtonBorderShape.circle.path(in: square).boundingRect, CGRect(x: 30, y: 0, width: 40, height: 40))
  expect(outline(ButtonBorderShape.roundedRectangle(radius: 9), square), CGRect(x: 5, y: 5, width: 90, height: 30))
  expect(ButtonBorderShape.roundedRectangle(radius: 20).path(in: square).contains(CGPoint(x: 2, y: 2)), false)

  var both = ModifiedContent(content: Nudge(by: 3), modifier: Nudge(by: 4))
  expect(both.animatableData.first + both.animatableData.second, 7)
  both.animatableData.second = 9
  expect(both.modifier.by, 9)

  let picture = ImageRenderer(content: Text("a"))
  var told = 0
  withObservationTracking { _ = picture.scale } onChange: { told += 1 }
  picture.isOpaque = true; expect(told, 0)
  picture.scale = 3; expect(told, 1)
  picture.scale = 4; expect(told, 1)

  tells(Spin(speed: 1), Spin(speed: 2))
  let kept = await sends(Animation(Spin(speed: 1)))
  expect(kept, Animation(Spin(speed: 1)))
  let text = await sends(Text("a"))
  expect(text, Text("a"))
  _ = await sends(AnimatablePair(1.0, CGFloat(2))); _ = await sends(Binding.constant(1)); _ = await sends(PresentationAdaptation.sheet)
}
@MainActor func checkCharts() async throws {
  describes(AxisMarkPosition.leading); describes(AxisMarkValues.automatic(desiredCount: 4)); describes(InterpolationMethod.catmullRom); describes(MarkDimension.fixed(3))
  expect(MarkStackingMethod.center != .standard)
  let bins = NumberBins(thresholds: [0, 10, 20, 30])
  expect(bins.count, 3)
  expect(bins == NumberBins(thresholds: [0, 10, 20, 30]) && bins != NumberBins(thresholds: [0, 10]))
  expect(bins[1].lowerBound == 10 && bins[1].contains(12) && !bins[1].contains(20) && bins[2].contains(30))
  // A range expression: it takes a part of a collection.
  expect(Array(Array(0 ... 40)[bins[0]]), Array(0 ..< 10))
  expect(Circle().perceptualUnitRect, CGRect(x: 0, y: 0, width: 1, height: 1))
  _ = Chart { PointMark(x: .value("x", 1), y: .value("y", 2)).symbol(Circle()) }.chartScrollTargetBehavior(.paging)
  _ = Chart { EmptyView() }.chartForegroundStyleScale(range: Color.blue.gradient)
}
