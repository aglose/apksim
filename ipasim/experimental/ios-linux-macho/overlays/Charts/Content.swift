// What is in a chart: the protocol, what the builders make, and how all of it becomes one list of marks.
import CoreGraphics
import Foundation
import SwiftUI

// The five functions below are not documented, but programs that Xcode built import their names: their own content has an entry for each.
// The chart asks only `_collectChartContent`, whose default goes into the body.
public struct _ChartContentInputs {}
public struct _ChartContentOutputs {}
public struct _ChartContentLayoutInputs {}
public struct _ChartContentRenderInputs {}
public struct _ChartContentRenderOutputs {}
public struct _ChartContentCollectInputs {
  let into: Collector
  var look = Look()
  /// Said for each element of a plot of many (`VectorizedChartContent`), from the outermost.
  var each: [@MainActor (Any, inout Look) -> Void] = []
  /// Says which mark is which when the data has changed.
  var id = 0
  func below(_ part: some Hashable) -> _ChartContentCollectInputs { var i = self; var h = Hasher(); h.combine(id); h.combine(part); i.id = h.finalize(); return i }
}
public struct _ChartContentCollectOutputs {}

@MainActor @preconcurrency public protocol ChartContent {
  associatedtype Body: ChartContent
  @ChartContentBuilder @MainActor @preconcurrency var body: Self.Body { get }
  static func _makeChartContent(content: _GraphValue<Self>, inputs: _ChartContentInputs) -> _ChartContentOutputs
  static func _chartContentCount(inputs: _ChartContentInputs) -> Int?
  static func _layoutChartContent(_ content: Self, _ inputs: _ChartContentLayoutInputs)
  static func _renderChartContent(_ content: Self, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs
  static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs
}
extension ChartContent {
  public static func _makeChartContent(content: _GraphValue<Self>, inputs: _ChartContentInputs) -> _ChartContentOutputs { _ChartContentOutputs() }
  public static func _chartContentCount(inputs: _ChartContentInputs) -> Int? { nil }
  public static func _layoutChartContent(_ content: Self, _ inputs: _ChartContentLayoutInputs) {}
  public static func _renderChartContent(_ content: Self, _ inputs: _ChartContentRenderInputs) -> _ChartContentRenderOutputs { _ChartContentRenderOutputs() }
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    if Body.self == Never.self { gap("content of the type \(Self.self)"); return _ChartContentCollectOutputs() }
    return Body._collectChartContent(content: content.body, inputs: inputs)
  }
}
extension ChartContent where Body == Never { public var body: Never { noBody() } }
func noBody() -> Never { fatalError("this chart content has no body") }
extension Never: ChartContent {}

typealias Inputs = _ChartContentCollectInputs
typealias Outputs = _ChartContentCollectOutputs

/// The marks of a chart, in the order of the content.
@MainActor final class Collector {
  var marks: [Mark] = [], groups: [Group] = []
  private var seen: Set<Int> = [], times: [Int: Int] = [:]
  func add(_ m: Mark, _ i: Inputs) {
    var m = m, id = i.id
    while !seen.insert(id).inserted { let n = times[i.id, default: 0] + 1; times[i.id] = n; id = i.below(n).id }  // elements with the same id
    m.id = id; m.look = i.look; marks.append(m)
  }
  func group(_ g: Group) -> Int { groups.append(g); return groups.count - 1 }
}
@MainActor func collect<C: ChartContent>(_ c: C) -> Collector {
  let to = Collector()
  _ = C._collectChartContent(content: c, inputs: Inputs(into: to))
  return to
}

// MARK: What the builders make

// The app builds these itself. In our CheckCharts from Xcode the first is nothing, the second its tuple, and of the third the first case has the tag 0.
@frozen public struct BuilderEmpty { @inlinable public init() {} }                    // LAYOUT: read
public struct BuilderPair<First, Second> { let first: First, second: Second }
@frozen public struct BuilderTuple<each T> {                                          // LAYOUT: read
  public var content: (repeat each T)
  @inlinable public init(_ content: repeat each T) { self.content = (repeat each content) }
}
@frozen public struct BuilderConditional<TrueContent, FalseContent> {                 // LAYOUT: read
  @frozen public enum Storage { case trueContent(TrueContent), falseContent(FalseContent) }
  public var storage: Storage
  @inlinable public init(storage: Storage) { self.storage = storage }
}

extension BuilderEmpty: ChartContent { public typealias Body = Never; public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { .init() } }
extension EmptyView: ChartContent { public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs { .init() } }
extension TupleContent: ChartContent where repeat each Content: ChartContent {
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    BuilderTuple._collectChartContent(content: BuilderTuple(repeat each content.content), inputs: inputs)
  }
}
extension BuilderPair: ChartContent where First: ChartContent, Second: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    _ = First._collectChartContent(content: content.first, inputs: inputs.below(0))
    return Second._collectChartContent(content: content.second, inputs: inputs.below(1))
  }
}
extension BuilderPair where First: ChartContent, Second: ChartContent { public init(_ first: First, _ second: Second) { self.first = first; self.second = second } }
extension BuilderTuple: ChartContent where repeat each T: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    var n = 0
    func one<C: ChartContent>(_ c: C) { _ = C._collectChartContent(content: c, inputs: inputs.below(n)); n += 1 }
    repeat one(each content.content)
    return .init()
  }
}
extension BuilderConditional: ChartContent where TrueContent: ChartContent, FalseContent: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    switch content.storage {
    case .trueContent(let c): return TrueContent._collectChartContent(content: c, inputs: inputs.below(true))
    case .falseContent(let c): return FalseContent._collectChartContent(content: c, inputs: inputs.below(false))
    }
  }
}
extension Optional: ChartContent where Wrapped: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    content.map { Wrapped._collectChartContent(content: $0, inputs: inputs) } ?? .init()
  }
}
// What a builder of Xcode 27.2 makes of its content: written out there word by word, the content or its box, the type at 24, the conformance at 32.
@MainActor @preconcurrency @frozen public struct AnyChartContent: ChartContent {      // LAYOUT: read
  public typealias Body = Never
  @usableFromInline var content: any ChartContent
  @inlinable public init(_ content: any ChartContent) { self.content = content }
  @inlinable public init(erasing content: some ChartContent) { self.content = content }
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    func go<C: ChartContent>(_ c: C) -> Outputs { C._collectChartContent(content: c, inputs: inputs.below(ObjectIdentifier(C.self))) }
    return go(content.content)
  }
}
extension ForEach: ChartContent where Content: ChartContent {
  public typealias Body = Never
  public static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    for e in content.data { _ = Content._collectChartContent(content: content.content(e), inputs: inputs.below(content._apxID(e))) }
    return .init()
  }
}
// Programs of Xcode 16.4 and 26.3 ask for the first two here, those of 27.2 have them inside and ask for SwiftUI's own functions.
extension ForEach where Content: ChartContent {
  public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ChartContentBuilder content: @escaping (Data.Element) -> Content) { self = .create(data, id: id, content: content) }
}
extension ForEach where Content: ChartContent, ID == Data.Element.ID, Data.Element: Identifiable {
  public init(_ data: Data, @ChartContentBuilder content: @escaping (Data.Element) -> Content) { self = .create(data, content: content) }
}
extension ForEach where Data == Range<Int>, ID == Int, Content: ChartContent {
  public init(_ data: Range<Int>, @ChartContentBuilder content: @escaping (Int) -> Content) { self = .create(data, id: \.self, content: content) }
}

@resultBuilder public struct ChartContentBuilder {
  @_alwaysEmitIntoClient public static func buildExpression<Content: ChartContent>(_ content: Content) -> Content { content }
  @_alwaysEmitIntoClient public static func buildBlock() -> some ChartContent { BuilderEmpty() }
  @_alwaysEmitIntoClient public static func buildBlock<C: ChartContent>(_ content: C) -> C { content }
  @_disfavoredOverload @_alwaysEmitIntoClient public static func buildBlock<each C: ChartContent>(_ content: repeat each C) -> some ChartContent { BuilderTuple(repeat each content) }
  @_alwaysEmitIntoClient public static func buildIf<T: ChartContent>(_ content: T?) -> T? { content }
  @_alwaysEmitIntoClient public static func buildEither<T1: ChartContent, T2: ChartContent>(first: T1) -> BuilderConditional<T1, T2> { .init(storage: .trueContent(first)) }
  @_alwaysEmitIntoClient public static func buildEither<T1: ChartContent, T2: ChartContent>(second: T2) -> BuilderConditional<T1, T2> { .init(storage: .falseContent(second)) }
  @_alwaysEmitIntoClient public static func buildLimitedAvailability(_ content: some ChartContent) -> AnyChartContent { AnyChartContent(erasing: content) }
}

@MainActor @preconcurrency public struct Plot<Content: ChartContent>: ChartContent {
  let content: Content
  public init(@ChartContentBuilder content: () -> Content) { self.content = content() }
  public var body: some ChartContent { content }
}
