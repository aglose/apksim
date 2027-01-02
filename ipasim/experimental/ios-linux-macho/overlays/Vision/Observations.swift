// What iOS 18's requests return. The structures hold values; only barcodes and rectangles are ever found here.
@_exported import Vision  // Clang module
import CoreMedia
import Foundation

public enum BarcodeSymbology: CaseIterable, Codable, Hashable, Sendable {
    case aztec, codabar, code128, code39, code39Checksum, code39FullASCII, code39FullASCIIChecksum, code93, code93i, dataMatrix, ean13, ean8
    case gs1DataBar, gs1DataBarExpanded, gs1DataBarLimited, i2of5, i2of5Checksum, itf14, microPDF417, microQR, msiPlessey, pdf417, qr, upce

    static let names: [BarcodeSymbology: VNBarcodeSymbology] = [
        .aztec: .aztec, .codabar: .codabar, .code128: .code128, .code39: .code39, .code39Checksum: .code39Checksum, .code39FullASCII: .code39FullASCII,
        .code39FullASCIIChecksum: .code39FullASCIIChecksum, .code93: .code93, .code93i: .code93i, .dataMatrix: .dataMatrix, .ean13: .ean13, .ean8: .ean8,
        .gs1DataBar: .gs1DataBar, .gs1DataBarExpanded: .gs1DataBarExpanded, .gs1DataBarLimited: .gs1DataBarLimited, .i2of5: .i2of5,
        .i2of5Checksum: .i2of5Checksum, .itf14: .itf14, .microPDF417: .microPDF417, .microQR: .microQR, .msiPlessey: .msiPlessey, .pdf417: .pdf417,
        .qr: .qr, .upce: .upce,
    ]
    static let kinds = Dictionary(uniqueKeysWithValues: names.map { ($1, $0) })
}

public protocol VisionObservation: CustomStringConvertible, Decodable, Encodable, Hashable, Sendable {
    var uuid: UUID { get }
    var confidence: Float { get }
    var timeRange: CMTimeRange? { get }
    var originatingRequestDescriptor: RequestDescriptor? { get }
}
extension VisionObservation {
    public var description: String { "\(Self.self)(\(uuid), confidence: \(confidence))" }
}

public struct RectangleObservation: VisionObservation, QuadrilateralProviding {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let topLeft, topRight, bottomRight, bottomLeft: NormalizedPoint
    public init(topLeft: NormalizedPoint, topRight: NormalizedPoint, bottomRight: NormalizedPoint, bottomLeft: NormalizedPoint) {
        (uuid, confidence, originatingRequestDescriptor) = (UUID(), 1, nil)
        (self.topLeft, self.topRight, self.bottomRight, self.bottomLeft) = (topLeft, topRight, bottomRight, bottomLeft)
    }
    public init(_ observation: VNRectangleObservation) { self.init(observation, nil) }
    init(_ o: VNRectangleObservation, _ from: RequestDescriptor?) {
        (uuid, confidence, originatingRequestDescriptor) = (o.uuid, o.confidence, from)
        (topLeft, topRight) = (NormalizedPoint(normalizedPoint: o.topLeft), NormalizedPoint(normalizedPoint: o.topRight))
        (bottomRight, bottomLeft) = (NormalizedPoint(normalizedPoint: o.bottomRight), NormalizedPoint(normalizedPoint: o.bottomLeft))
    }
    public var boundingBox: NormalizedRect { box(self) }
}
func box(_ q: some QuadrilateralProviding) -> NormalizedRect {
    let all = [q.topLeft, q.topRight, q.bottomRight, q.bottomLeft], x = all.map(\.x), y = all.map(\.y)
    return NormalizedRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!)
}

public struct BarcodeObservation: VisionObservation, QuadrilateralProviding {
    public enum CompositeType: Codable, Hashable, Sendable { case gs1TypeA, gs1TypeB, gs1TypeC, linked }
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let topLeft, topRight, bottomRight, bottomLeft: NormalizedPoint
    public let symbology: BarcodeSymbology
    public let payloadString: String?
    public let payloadData: Data?
    public let supplementalPayloadString: String?
    public let supplementalPayloadData: Data?
    public let supplementalCompositeType: CompositeType?
    public let isGS1DataCarrier: Bool
    public let isColorInverted: Bool
    public init(_ observation: VNBarcodeObservation) { self.init(observation, nil) }
    init(_ o: VNBarcodeObservation, _ from: RequestDescriptor?) {
        let r = RectangleObservation(o, from)
        (uuid, confidence, originatingRequestDescriptor) = (r.uuid, r.confidence, from)
        (topLeft, topRight, bottomRight, bottomLeft) = (r.topLeft, r.topRight, r.bottomRight, r.bottomLeft)
        symbology = BarcodeSymbology.kinds[o.symbology] ?? .qr
        (payloadString, payloadData, supplementalPayloadString, supplementalPayloadData) =
            (o.payloadStringValue, o.payloadData, o.supplementalPayloadString, o.supplementalPayloadData)
        switch o.supplementalCompositeType {
        case .gs1TypeA: supplementalCompositeType = .gs1TypeA
        case .gs1TypeB: supplementalCompositeType = .gs1TypeB
        case .gs1TypeC: supplementalCompositeType = .gs1TypeC
        case .linked: supplementalCompositeType = .linked
        default: supplementalCompositeType = nil
        }
        (isGS1DataCarrier, isColorInverted) = (o.isGS1DataCarrier, o.isColorInverted)
    }
    public var boundingBox: NormalizedRect { box(self) }
    public var description: String { "BarcodeObservation(\(uuid), \(symbology), \(payloadString ?? "nil"))" }
}

public struct DetectedObjectObservation: VisionObservation, BoundingBoxProviding {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let boundingBox: NormalizedRect
    public init(boundingBox: NormalizedRect) { (uuid, confidence, originatingRequestDescriptor, self.boundingBox) = (UUID(), 1, nil, boundingBox) }
    public init(_ observation: VNDetectedObjectObservation) {
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        boundingBox = NormalizedRect(normalizedRect: observation.boundingBox)
    }
}

public struct RecognizedText: Codable, Hashable, Sendable, CustomStringConvertible {
    public let string: String
    public let confidence: Float
    public func boundingBox(for range: Range<String.Index>) -> RectangleObservation? { nil }
    public var description: String { string }
}
public struct RecognizedTextObservation: VisionObservation, QuadrilateralProviding {
    public enum Direction: Codable, Hashable, Sendable { case leftToRight, rightToLeft, topToBottom }
    let area: RectangleObservation
    public init(_ observation: VNRecognizedTextObservation) { area = RectangleObservation(observation) }
    public var uuid: UUID { area.uuid }
    public var confidence: Float { area.confidence }
    public var originatingRequestDescriptor: RequestDescriptor? { area.originatingRequestDescriptor }
    public var timeRange: CMTimeRange? { nil }
    public var topLeft: NormalizedPoint { area.topLeft }
    public var topRight: NormalizedPoint { area.topRight }
    public var bottomRight: NormalizedPoint { area.bottomRight }
    public var bottomLeft: NormalizedPoint { area.bottomLeft }
    public var boundingBox: NormalizedRect { area.boundingBox }
    public func topCandidates(_ maxCandidateCount: Int) -> [RecognizedText] { [] }
    public var transcript: String { "" }
    public var isTitle: Bool { false }
    public var shouldWrapToNextLine: Bool? { nil }
    public var textDirection: Direction? { nil }
    public var recognitionLanguages: [Locale.Language] { [] }
}

public struct FaceObservation: VisionObservation, BoundingBoxProviding {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let boundingBox: NormalizedRect
    public let roll, yaw, pitch: Measurement<UnitAngle>
    public init(_ observation: VNFaceObservation) {
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        boundingBox = NormalizedRect(normalizedRect: observation.boundingBox)
        func angle(_ n: NSNumber?) -> Measurement<UnitAngle> { Measurement(value: n?.doubleValue ?? 0, unit: .radians) }
        (roll, yaw, pitch) = (angle(observation.roll), angle(observation.yaw), angle(observation.pitch))
    }
}
public struct HumanObservation: VisionObservation, BoundingBoxProviding {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let boundingBox: NormalizedRect
    public let isUpperBodyOnly: Bool
    public init(_ observation: VNHumanObservation) {
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        (boundingBox, isUpperBodyOnly) = (NormalizedRect(normalizedRect: observation.boundingBox), observation.upperBodyOnly)
    }
}
public struct ClassificationObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let identifier: String
    public init(_ observation: VNClassificationObservation) {
        (uuid, confidence, originatingRequestDescriptor, identifier) = (observation.uuid, observation.confidence, nil, observation.identifier)
    }
}
