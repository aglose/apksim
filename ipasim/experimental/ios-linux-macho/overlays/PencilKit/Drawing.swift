// PencilKit's values in Swift, from Apple's documentation (https://developer.apple.com/documentation/pencilkit): structures around the
// Objective-C objects, which do not change.
@_exported import PencilKit  // Clang module
import CoreGraphics
import Foundation
import UIKit

public struct PKInk: @unchecked Sendable {
    public typealias InkType = PKInkingTool.InkType
    var reference: PKInkReference
    init(reference: PKInkReference) { self.reference = reference }
    public init(_ inkType: InkType, color: UIColor = .black) { reference = PKInkReference(inkType: inkType.reference, color: color) }
    public var inkType: InkType {
        get { InkType(reference.inkType) }
        set { self = PKInk(newValue, color: color) }
    }
    public var color: UIColor {
        get { reference.color }
        set { self = PKInk(inkType, color: newValue) }
    }
    public var requiredContentVersion: PKContentVersion { reference.requiredContentVersion }
}

public struct PKStrokePoint: @unchecked Sendable {
    let reference: PKStrokePointReference
    init(reference: PKStrokePointReference) { self.reference = reference }
    public init(location: CGPoint, timeOffset: TimeInterval, size: CGSize, opacity: CGFloat, force: CGFloat, azimuth: CGFloat, altitude: CGFloat) {
        self.init(location: location, timeOffset: timeOffset, size: size, opacity: opacity, force: force, azimuth: azimuth, altitude: altitude, secondaryScale: 1)
    }
    public init(location: CGPoint, timeOffset: TimeInterval, size: CGSize, opacity: CGFloat, force: CGFloat, azimuth: CGFloat, altitude: CGFloat,
                secondaryScale: CGFloat) {
        reference = PKStrokePointReference(location: location, timeOffset: timeOffset, size: size, opacity: opacity, force: force, azimuth: azimuth,
                                           altitude: altitude, secondaryScale: secondaryScale)
    }
    public init(location: CGPoint, timeOffset: TimeInterval, size: CGSize, opacity: CGFloat, force: CGFloat, azimuth: CGFloat, altitude: CGFloat,
                secondaryScale: CGFloat, threshold: CGFloat) {
        reference = PKStrokePointReference(location: location, timeOffset: timeOffset, size: size, opacity: opacity, force: force, azimuth: azimuth,
                                           altitude: altitude, secondaryScale: secondaryScale, threshold: threshold)
    }
    public var location: CGPoint { reference.location }
    public var timeOffset: TimeInterval { reference.timeOffset }
    public var size: CGSize { reference.size }
    public var opacity: CGFloat { reference.opacity }
    public var force: CGFloat { reference.force }
    public var azimuth: CGFloat { reference.azimuth }
    public var altitude: CGFloat { reference.altitude }
    public var secondaryScale: CGFloat { reference.secondaryScale }
    public var threshold: CGFloat { reference.threshold }
}

public struct PKStrokePath: RandomAccessCollection, @unchecked Sendable {
    let reference: PKStrokePathReference
    init(reference: PKStrokePathReference) { self.reference = reference }
    public init() { self.init(controlPoints: [], creationDate: Date()) }
    public init<T: Sequence>(controlPoints: T, creationDate: Date) where T.Element == PKStrokePoint {
        reference = PKStrokePathReference(controlPoints: controlPoints.map(\.reference), creationDate: creationDate)
    }
    public var creationDate: Date { reference.creationDate }
    public var startIndex: Int { 0 }
    public var endIndex: Int { Int(reference.count) }
    public subscript(i: Int) -> PKStrokePoint { PKStrokePoint(reference: reference.point(at: i)) }
    public func interpolatedLocation(at parametricValue: CGFloat) -> CGPoint { reference.interpolatedLocation(at: parametricValue) }
    public func interpolatedPoint(at parametricValue: CGFloat) -> PKStrokePoint { PKStrokePoint(reference: reference.interpolatedPoint(at: parametricValue)) }
    public func parametricValue(_ parametricValue: CGFloat, offsetBy step: InterpolatedSlice.Stride) -> CGFloat {
        switch step {
        case .distance(let d): return reference.parametricValue(parametricValue, offsetByDistance: d)
        case .time(let t): return reference.parametricValue(parametricValue, offsetByTime: t)
        case .parametricStep(let s): return Swift.min(CGFloat(Swift.max(0, count - 1)), Swift.max(0, parametricValue + s))
        }
    }
    public func interpolatedPoints(in range: ClosedRange<CGFloat>? = nil, by stride: InterpolatedSlice.Stride) -> InterpolatedSlice {
        InterpolatedSlice(path: self, u: count == 0 ? nil : range?.lowerBound ?? 0, end: Swift.min(range?.upperBound ?? .infinity, CGFloat(count - 1)), stride: stride)
    }
    public struct InterpolatedSlice: Sequence, IteratorProtocol, Sendable {
        public enum Stride: Sendable {
            case distance(CGFloat)
            case time(TimeInterval)
            case parametricStep(CGFloat)
        }
        let path: PKStrokePath
        var u: CGFloat?
        let end: CGFloat, stride: Stride
        public mutating func next() -> PKStrokePoint? {
            guard let u, u <= end else { return nil }
            let to = path.parametricValue(u, offsetBy: stride)
            self.u = to > u ? to : nil
            return path.interpolatedPoint(at: u)
        }
    }
}

public struct PKStroke: @unchecked Sendable {
    let reference: PKStrokeReference
    init(reference: PKStrokeReference) { self.reference = reference }
    public init(ink: PKInk, path: PKStrokePath, transform: CGAffineTransform = .identity, mask: UIBezierPath? = nil) {
        self.init(ink: ink, path: path, transform: transform, mask: mask, randomSeed: .random(in: 0...UInt32.max))
    }
    public init(ink: PKInk, path: PKStrokePath, transform: CGAffineTransform = .identity, mask: UIBezierPath? = nil, randomSeed: UInt32) {
        reference = PKStrokeReference(ink: ink.reference, strokePath: path.reference, transform: transform, mask: mask, randomSeed: randomSeed)
    }
    public var ink: PKInk {
        get { PKInk(reference: reference.ink) }
        set { self = PKStroke(ink: newValue, path: path, transform: transform, mask: mask, randomSeed: randomSeed) }
    }
    public var path: PKStrokePath {
        get { PKStrokePath(reference: reference.path) }
        set { self = PKStroke(ink: ink, path: newValue, transform: transform, mask: mask, randomSeed: randomSeed) }
    }
    public var transform: CGAffineTransform {
        get { reference.transform }
        set { self = PKStroke(ink: ink, path: path, transform: newValue, mask: mask, randomSeed: randomSeed) }
    }
    public var mask: UIBezierPath? {
        get { reference.mask }
        set { self = PKStroke(ink: ink, path: path, transform: transform, mask: newValue, randomSeed: randomSeed) }
    }
    public var randomSeed: UInt32 {
        get { reference.randomSeed }
        set { self = PKStroke(ink: ink, path: path, transform: transform, mask: mask, randomSeed: newValue) }
    }
    public var renderBounds: CGRect { reference.renderBounds }
    public var maskedPathRanges: [ClosedRange<CGFloat>] { reference.maskedPathRanges.map { $0.lowerBound...$0.upperBound } }
    public var requiredContentVersion: PKContentVersion { reference.requiredContentVersion }
}

public struct PKDrawing: Equatable, Codable, @unchecked Sendable {
    var reference: PKDrawingReference
    init(reference: PKDrawingReference) { self.reference = reference }
    public init() { reference = PKDrawingReference() }
    public init(data: Data) throws { reference = try PKDrawingReference(data: data) }
    public init<S: Sequence>(strokes: S) where S.Element == PKStroke { reference = PKDrawingReference(strokes: strokes.map(\.reference)) }
    public var strokes: [PKStroke] {
        get { reference.strokes.map(PKStroke.init(reference:)) }
        set { self = PKDrawing(strokes: newValue) }
    }
    public var bounds: CGRect { reference.bounds }
    public var requiredContentVersion: PKContentVersion { reference.requiredContentVersion }
    public func dataRepresentation() -> Data { reference.dataRepresentation() }
    public func image(from rect: CGRect, scale: CGFloat) -> UIImage { reference.image(from: rect, scale: scale) }
    public mutating func transform(using transform: CGAffineTransform) { self = transformed(using: transform) }
    public func transformed(using transform: CGAffineTransform) -> PKDrawing { PKDrawing(reference: reference.applying(transform)) }
    public mutating func append(_ toAppend: PKDrawing) { self = appending(toAppend) }
    public func appending(_ toAppend: PKDrawing) -> PKDrawing { PKDrawing(reference: reference.appending(toAppend.reference)) }

    public init(from decoder: any Decoder) throws { try self.init(data: decoder.singleValueContainer().decode(Data.self)) }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(dataRepresentation())
    }
}
extension PKDrawing: _ObjectiveCBridgeable {
    public func _bridgeToObjectiveC() -> PKDrawingReference { reference }
    public static func _forceBridgeFromObjectiveC(_ source: PKDrawingReference, result: inout PKDrawing?) { result = PKDrawing(reference: source) }
    public static func _conditionallyBridgeFromObjectiveC(_ source: PKDrawingReference, result: inout PKDrawing?) -> Bool {
        result = PKDrawing(reference: source)
        return true
    }
    public static func _unconditionallyBridgeFromObjectiveC(_ source: PKDrawingReference?) -> PKDrawing {
        source.map(PKDrawing.init(reference:)) ?? PKDrawing()
    }
}
