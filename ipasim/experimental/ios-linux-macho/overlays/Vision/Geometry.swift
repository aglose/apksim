// Coordinates from 0 to 1 of iOS 18's Vision, from Apple's documentation (https://developer.apple.com/documentation/vision).
@_exported import Vision  // Clang module
import CoreGraphics
import Foundation

public enum CoordinateOrigin: Hashable, Sendable {
    case lowerLeft
    case upperLeft
}

public struct NormalizedPoint: Codable, Hashable, Sendable, CustomStringConvertible {
    public let cgPoint: CGPoint
    public init(x: CGFloat, y: CGFloat) { cgPoint = CGPoint(x: x, y: y) }
    public init(normalizedPoint: CGPoint) { cgPoint = normalizedPoint }
    public init(imagePoint: CGPoint, in imageSize: CGSize) {
        self.init(x: imagePoint.x / imageSize.width, y: imagePoint.y / imageSize.height)
    }
    public init(imagePoint: CGPoint, in imageSize: CGSize, normalizedTo regionOfInterest: NormalizedRect) {
        let r = regionOfInterest.cgRect
        self.init(x: (imagePoint.x / imageSize.width - r.minX) / r.width, y: (imagePoint.y / imageSize.height - r.minY) / r.height)
    }
    public static var zero: NormalizedPoint { NormalizedPoint(x: 0, y: 0) }
    public var x: CGFloat { cgPoint.x }
    public var y: CGFloat { cgPoint.y }
    public func verticallyFlipped() -> NormalizedPoint { NormalizedPoint(x: x, y: 1 - y) }
    public func toImageCoordinates(_ imageSize: CGSize, origin: CoordinateOrigin = .lowerLeft) -> CGPoint {
        CGPoint(x: x * imageSize.width, y: (origin == .lowerLeft ? y : 1 - y) * imageSize.height)
    }
    public func toImageCoordinates(from regionOfInterest: NormalizedRect, imageSize: CGSize, origin: CoordinateOrigin = .lowerLeft) -> CGPoint {
        let r = regionOfInterest.cgRect
        return NormalizedPoint(x: r.minX + x * r.width, y: r.minY + y * r.height).toImageCoordinates(imageSize, origin: origin)
    }
    public var description: String { "(\(x), \(y))" }
    public static func == (lhs: NormalizedPoint, rhs: NormalizedPoint) -> Bool { lhs.cgPoint == rhs.cgPoint }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(x)
        hasher.combine(y)
    }
}

public struct NormalizedRect: Codable, Hashable, Sendable, CustomStringConvertible {
    public let cgRect: CGRect
    public init(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) { cgRect = CGRect(x: x, y: y, width: width, height: height) }
    public init(normalizedRect: CGRect) { cgRect = normalizedRect }
    public init(imageRect: CGRect, in imageSize: CGSize) {
        self.init(x: imageRect.minX / imageSize.width, y: imageRect.minY / imageSize.height,
                  width: imageRect.width / imageSize.width, height: imageRect.height / imageSize.height)
    }
    public init(imageRect: CGRect, in imageSize: CGSize, normalizedTo regionOfInterest: NormalizedRect) {
        let r = regionOfInterest.cgRect
        let p = NormalizedPoint(imagePoint: CGPoint(x: imageRect.minX, y: imageRect.minY), in: imageSize, normalizedTo: regionOfInterest)
        self.init(x: p.x, y: p.y, width: imageRect.width / imageSize.width / r.width, height: imageRect.height / imageSize.height / r.height)
    }
    public static var fullImage: NormalizedRect { NormalizedRect(x: 0, y: 0, width: 1, height: 1) }
    public var origin: CGPoint { cgRect.origin }
    public var width: CGFloat { cgRect.width }
    public var height: CGFloat { cgRect.height }
    public func verticallyFlipped() -> NormalizedRect { NormalizedRect(x: cgRect.minX, y: 1 - cgRect.maxY, width: width, height: height) }
    public func toImageCoordinates(_ imageSize: CGSize, origin: CoordinateOrigin = .lowerLeft) -> CGRect {
        let r = origin == .lowerLeft ? cgRect : verticallyFlipped().cgRect
        return CGRect(x: r.minX * imageSize.width, y: r.minY * imageSize.height, width: r.width * imageSize.width, height: r.height * imageSize.height)
    }
    public func toImageCoordinates(from regionOfInterest: NormalizedRect, imageSize: CGSize, origin: CoordinateOrigin = .lowerLeft) -> CGRect {
        let r = regionOfInterest.cgRect
        return NormalizedRect(x: r.minX + cgRect.minX * r.width, y: r.minY + cgRect.minY * r.height, width: width * r.width, height: height * r.height)
            .toImageCoordinates(imageSize, origin: origin)
    }
    public var description: String { "(\(cgRect.minX), \(cgRect.minY), \(width), \(height))" }
    public static func == (lhs: NormalizedRect, rhs: NormalizedRect) -> Bool { lhs.cgRect == rhs.cgRect }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(cgRect.minX)
        hasher.combine(cgRect.minY)
        hasher.combine(width)
        hasher.combine(height)
    }
}

public protocol BoundingBoxProviding {
    var boundingBox: NormalizedRect { get }
}
public protocol QuadrilateralProviding: BoundingBoxProviding {
    var topLeft: NormalizedPoint { get }
    var topRight: NormalizedPoint { get }
    var bottomRight: NormalizedPoint { get }
    var bottomLeft: NormalizedPoint { get }
}

public enum VisionError: Error, LocalizedError, Sendable {
    case dataUnavailable(String), internalError(String), invalidArgument(String), invalidFormat(String), invalidImage(String), invalidModel(String)
    case invalidOperation(String), ioError(String), operationFailed(String), outOfBoundsError(String), outOfMemory(String)
    case pixelBufferCreationFailed(CVReturn)
    case requestCancelled(String), timeout(String), timeStampNotFound(String), unsupportedComputeDevice(String), unsupportedComputeStage(String)
    case unsupportedRequest(String), unsupportedRevision(String)

    public var description: String {
        switch self {
        case .dataUnavailable(let s), .internalError(let s), .invalidArgument(let s), .invalidFormat(let s), .invalidImage(let s), .invalidModel(let s),
             .invalidOperation(let s), .ioError(let s), .operationFailed(let s), .outOfBoundsError(let s), .outOfMemory(let s), .requestCancelled(let s),
             .timeout(let s), .timeStampNotFound(let s), .unsupportedComputeDevice(let s), .unsupportedComputeStage(let s), .unsupportedRequest(let s),
             .unsupportedRevision(let s): return s
        case .pixelBufferCreationFailed(let code): return "A pixel buffer could not be made: \(code)"
        }
    }
    public var errorDescription: String? { description }

    init(_ error: any Error) {
        let e = error as NSError, s = e.localizedDescription
        guard e.domain == VNErrorDomain, let code = VNErrorCode(rawValue: e.code) else {
            self = .ioError(s)
            return
        }
        switch code {
        case .dataUnavailable: self = .dataUnavailable(s)
        case .invalidArgument, .invalidOption, .missingOption: self = .invalidArgument(s)
        case .invalidFormat: self = .invalidFormat(s)
        case .invalidImage: self = .invalidImage(s)
        case .invalidModel: self = .invalidModel(s)
        case .invalidOperation: self = .invalidOperation(s)
        case .ioError: self = .ioError(s)
        case .operationFailed: self = .operationFailed(s)
        case .outOfBoundsError: self = .outOfBoundsError(s)
        case .outOfMemory: self = .outOfMemory(s)
        case .requestCancelled: self = .requestCancelled(s)
        case .timeout: self = .timeout(s)
        case .timeStampNotFound: self = .timeStampNotFound(s)
        case .unsupportedRequest, .notImplemented: self = .unsupportedRequest(s)
        case .unsupportedRevision: self = .unsupportedRevision(s)
        default: self = .internalError(s)
        }
    }
}
