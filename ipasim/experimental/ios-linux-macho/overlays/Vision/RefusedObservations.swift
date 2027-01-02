// What the requests of Refused.swift would find, so that an app that reads it can be built and starts. None is ever made by a request here.
@_exported import Vision  // Clang module
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

public struct Joint: Codable, Hashable, Sendable, CustomStringConvertible {
    public var description: String { "\(jointName) at \(location), confidence \(confidence)" }
    public let location: NormalizedPoint
    public let jointName: String
    public let confidence: Float
    init(_ p: VNRecognizedPoint) { (location, jointName, confidence) = (NormalizedPoint(normalizedPoint: p.location), p.identifier.rawValue, p.confidence) }
    public func distance(to joint: Joint) -> CGFloat { hypot(location.x - joint.location.x, location.y - joint.location.y) }
}
public protocol PoseProviding {
    associatedtype PoseJointName: Codable, Hashable, RawRepresentable
    associatedtype PoseJointsGroupName: CaseIterable, RawRepresentable
    var availableJointNames: [PoseJointName] { get }
    var availableJointsGroupNames: [PoseJointsGroupName] { get }
    func joint(for jointName: PoseJointName) -> Joint?
    func allJoints(in groupName: PoseJointsGroupName?) -> [PoseJointName: Joint]
}

public struct HumanBodyPoseObservation: VisionObservation, PoseProviding {
    public enum JointName: String, Codable, Hashable, Sendable {
        case nose, leftEye, rightEye, leftEar, rightEar, neck, leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist, root
        case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle
    }
    public enum JointsGroupName: String, CaseIterable, Hashable, Sendable { case face, torso, leftArm, rightArm, leftLeg, rightLeg }
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let leftHand, rightHand: HumanHandPoseObservation?
    public init(_ observation: VNHumanBodyPoseObservation) {
        (uuid, confidence, originatingRequestDescriptor, leftHand, rightHand) = (observation.uuid, observation.confidence, nil, nil, nil)
    }
    public var availableJointNames: [JointName] { [] }
    public var availableJointsGroupNames: [JointsGroupName] { [] }
    public func joint(for jointName: JointName) -> Joint? { nil }
    public func allJoints(in groupName: JointsGroupName? = nil) -> [JointName: Joint] { [:] }
}
public struct HumanHandPoseObservation: VisionObservation, PoseProviding {
    public enum JointName: String, Codable, Hashable, Sendable {
        case wrist, thumbCMC, thumbMP, thumbIP, thumbTip, indexMCP, indexPIP, indexDIP, indexTip, middleMCP, middlePIP, middleDIP, middleTip
        case ringMCP, ringPIP, ringDIP, ringTip, littleMCP, littlePIP, littleDIP, littleTip
    }
    public enum JointsGroupName: String, CaseIterable, Hashable, Sendable { case thumb, indexFinger, middleFinger, ringFinger, littleFinger }
    public enum Chirality: Codable, Hashable, Sendable { case left, right }
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let chirality: Chirality?
    public init(_ observation: VNHumanHandPoseObservation) {
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        chirality = observation.chirality == .left ? .left : observation.chirality == .right ? .right : nil
    }
    public var availableJointNames: [JointName] { [] }
    public var availableJointsGroupNames: [JointsGroupName] { [] }
    public func joint(for jointName: JointName) -> Joint? { nil }
    public func allJoints(in groupName: JointsGroupName? = nil) -> [JointName: Joint] { [:] }
}
public struct AnimalBodyPoseObservation: VisionObservation, PoseProviding {
    public enum JointName: String, Codable, Hashable, Sendable {
        case nose, leftEye, rightEye, leftEarTop, leftEarMiddle, leftEarBottom, rightEarTop, rightEarMiddle, rightEarBottom, neck
        case leftFrontElbow, leftFrontKnee, leftFrontPaw, rightFrontElbow, rightFrontKnee, rightFrontPaw
        case leftBackElbow, leftBackKnee, leftBackPaw, rightBackElbow, rightBackKnee, rightBackPaw, tailTop, tailMiddle, tailBottom
    }
    public enum JointsGroupName: String, CaseIterable, Hashable, Sendable { case head, trunk, forelegs, hindlegs, tail }
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public init(_ observation: VNAnimalBodyPoseObservation) { (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil) }
    public var availableJointNames: [JointName] { [] }
    public var availableJointsGroupNames: [JointsGroupName] { [] }
    public func joint(for jointName: JointName) -> Joint? { nil }
    public func allJoints(in groupName: JointsGroupName? = nil) -> [JointName: Joint] { [:] }
}
public struct HumanBodyPose3DObservation: VisionObservation {
    public enum JointName: String, Codable, Hashable, Sendable {
        case root, spine, centerShoulder, centerHead, topHead, leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
        case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle
    }
    public enum JointsGroupName: String, CaseIterable, Hashable, Sendable { case head, torso, leftArm, rightArm, leftLeg, rightLeg }
    public enum EstimationTechnique: Codable, Hashable, Sendable { case measured, reference }
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let bodyHeight: Measurement<UnitLength>
    public let heightEstimationTechnique: EstimationTechnique
    public var availableJointNames: [JointName] { [] }
    public var availableJointsGroupNames: [JointsGroupName] { [] }
}

/// A plane of numbers.
public struct PixelBufferObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let pixelFormat: OSType
    public let size: CGSize
    let rows: Data, perRow: Int
    public init?(_ observation: VNPixelBufferObservation) {
        guard let b = observation.pixelBuffer as CVPixelBuffer?, !CVPixelBufferIsPlanar(b), CVPixelBufferLockBaseAddress(b, .readOnly) == 0 else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let from = CVPixelBufferGetBaseAddress(b) else { return nil }
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        (pixelFormat, perRow) = (CVPixelBufferGetPixelFormatType(b), CVPixelBufferGetBytesPerRow(b))
        size = CGSize(width: CVPixelBufferGetWidth(b), height: CVPixelBufferGetHeight(b))
        rows = Data(bytes: from, count: perRow * CVPixelBufferGetHeight(b))
    }
    public func withUnsafePointer<R>(_ body: (UnsafeRawPointer) -> R) -> R { rows.withUnsafeBytes { body($0.baseAddress!) } }
    public func hash(into hasher: inout Hasher) { hasher.combine(uuid) }
}
public struct OpticalFlowObservation: VisionObservation {
    let plane: PixelBufferObservation
    public init?(_ observation: VNPixelBufferObservation) {
        guard let plane = PixelBufferObservation(observation) else { return nil }
        self.plane = plane
    }
    public var uuid: UUID { plane.uuid }
    public var confidence: Float { plane.confidence }
    public var originatingRequestDescriptor: RequestDescriptor? { plane.originatingRequestDescriptor }
    public var timeRange: CMTimeRange? { nil }
    public var pixelFormat: OSType { plane.pixelFormat }
    public var size: CGSize { plane.size }
    public func withUnsafePointer<R>(_ body: (UnsafeRawPointer) -> R) -> R { plane.withUnsafePointer(body) }
}
public struct SaliencyImageObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let heatMap: PixelBufferObservation
    public let salientObjects: [RectangleObservation]
    public init?(_ observation: VNSaliencyImageObservation) {
        guard let map = PixelBufferObservation(observation) else { return nil }
        (uuid, confidence, originatingRequestDescriptor, heatMap) = (observation.uuid, observation.confidence, nil, map)
        salientObjects = (observation.salientObjects ?? []).map { RectangleObservation($0) }
    }
}
public struct InstanceMaskObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let allInstances: IndexSet
    public let allInstancesMask: PixelBufferObservation
    public func generateMask(for instances: IndexSet) throws -> CVPixelBuffer { throw Self.none }
    public func generateScaledMask(for instances: IndexSet, scaledToImageFrom requestHandler: ImageRequestHandler) throws -> CVPixelBuffer { throw Self.none }
    public func generateMaskedImage(for instances: IndexSet, imageFrom requestHandler: ImageRequestHandler, croppedToInstancesExtent: Bool = false) throws -> CVPixelBuffer {
        throw Self.none
    }
    static var none: VisionError { .unsupportedRequest("Masks of instances are not made") }
}
public struct DetectedDocumentObservation: VisionObservation, QuadrilateralProviding {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let topLeft, topRight, bottomRight, bottomLeft: NormalizedPoint
    public let globalSegmentationMask: PixelBufferObservation
    public init?(_ observation: VNRectangleObservation) {
        guard let mask = observation.globalSegmentationMask.flatMap({ PixelBufferObservation($0) }) else { return nil }
        let r = RectangleObservation(observation)
        (uuid, confidence, originatingRequestDescriptor, globalSegmentationMask) = (r.uuid, r.confidence, nil, mask)
        (topLeft, topRight, bottomRight, bottomLeft) = (r.topLeft, r.topRight, r.bottomRight, r.bottomLeft)
    }
    public var boundingBox: NormalizedRect { box(self) }
}

public struct ImageAestheticsScoresObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let overallScore: Float
    public let isUtility: Bool
    public init(_ observation: VNImageAestheticsScoresObservation) {
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        (overallScore, isUtility) = (observation.overallScore, observation.isUtility)
    }
}
public struct HorizonObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let angle: Measurement<UnitAngle>
    public let transform: CGAffineTransform
    public init(_ observation: VNHorizonObservation) {
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        (angle, transform) = (Measurement(value: observation.angle, unit: .radians), observation.transform)
    }
    public func hash(into hasher: inout Hasher) { hasher.combine(uuid) }
}
public struct FeaturePrintObservation: VisionObservation {
    public enum ElementType: Codable, Hashable, Sendable { case float, double }
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let data: Data
    public let elementCount: Int
    public let elementType: ElementType
    public init(_ observation: VNFeaturePrintObservation) {
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        (data, elementCount, elementType) = (observation.data, Int(observation.elementCount), observation.elementType == .double ? .double : .float)
    }
    public func distance(to featurePrint: FeaturePrintObservation) throws -> Double { throw VisionError.unsupportedRequest("Feature prints are not compared") }
}
public struct RecognizedObjectObservation: VisionObservation, BoundingBoxProviding {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let boundingBox: NormalizedRect
    public let labels: [ClassificationObservation]
    public init(_ observation: VNRecognizedObjectObservation) {
        (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil)
        (boundingBox, labels) = (NormalizedRect(normalizedRect: observation.boundingBox), observation.labels.map { ClassificationObservation($0) })
    }
}
public struct TextObservation: VisionObservation, QuadrilateralProviding {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let topLeft, topRight, bottomRight, bottomLeft: NormalizedPoint
    public let characterBoxes: [RectangleObservation]?
    public init(_ observation: VNTextObservation) {
        let r = RectangleObservation(observation)
        (uuid, confidence, originatingRequestDescriptor) = (r.uuid, r.confidence, nil)
        (topLeft, topRight, bottomRight, bottomLeft) = (r.topLeft, r.topRight, r.bottomRight, r.bottomLeft)
        characterBoxes = observation.characterBoxes?.map { RectangleObservation($0) }
    }
    public var boundingBox: NormalizedRect { box(self) }
}
public struct TrajectoryObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let detectedPoints, projectedPoints: [NormalizedPoint]
    public let movingAverageRadius: CGFloat
    public init(_ observation: VNTrajectoryObservation) {
        (uuid, confidence, originatingRequestDescriptor, movingAverageRadius) = (observation.uuid, observation.confidence, nil, observation.movingAverageRadius)
        (detectedPoints, projectedPoints) = (observation.detectedPoints.map { NormalizedPoint(x: $0.x, y: $0.y) }, observation.projectedPoints.map { NormalizedPoint(x: $0.x, y: $0.y) })
    }
}
public struct ImageTranslationAlignmentObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let alignmentTransform: CGAffineTransform
    public init(_ observation: VNImageTranslationAlignmentObservation) {
        (uuid, confidence, originatingRequestDescriptor, alignmentTransform) = (observation.uuid, observation.confidence, nil, observation.alignmentTransform)
    }
    public func applyTransform(to image: CIImage) -> CIImage { image.transformed(by: alignmentTransform) }
    public func hash(into hasher: inout Hasher) { hasher.combine(uuid) }
}
public struct ImageHomographicAlignmentObservation: VisionObservation {
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public init(_ observation: VNImageHomographicAlignmentObservation) { (uuid, confidence, originatingRequestDescriptor) = (observation.uuid, observation.confidence, nil) }
}
public struct ContoursObservation: VisionObservation {
    public struct Contour: Hashable, Sendable, CustomStringConvertible {
        public var description: String { "contour \(indexPath) of \(pointCount) points, \(childContours.count) contours in it" }
        public let indexPath: IndexPath
        public let points: [NormalizedPoint]
        public let childContours: [Contour]
        public var pointCount: Int { points.count }
    }
    public let uuid: UUID
    public let confidence: Float
    public let originatingRequestDescriptor: RequestDescriptor?
    public var timeRange: CMTimeRange? { nil }
    public let topLevelContours: [Contour]
    public var contourCount: Int { topLevelContours.reduce(0) { $0 + Self.all($1).count } }
    public func contourAtIndex(_ index: Int) -> Contour? {
        let every = topLevelContours.flatMap(Self.all)
        return every.indices.contains(index) ? every[index] : nil
    }
    static func all(_ c: Contour) -> [Contour] { [c] + c.childContours.flatMap(all) }

    // A contour alone cannot be coded, the observation can.
    private struct Coded: Codable {
        let indexPath: IndexPath, points: [NormalizedPoint], childContours: [Coded]
        init(_ c: Contour) { (indexPath, points, childContours) = (c.indexPath, c.points, c.childContours.map(Coded.init)) }
        var contour: Contour { Contour(indexPath: indexPath, points: points, childContours: childContours.map(\.contour)) }
    }
    private enum CodingKeys: CodingKey { case uuid, confidence, originatingRequestDescriptor, topLevelContours }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(UUID.self, forKey: .uuid)
        confidence = try c.decode(Float.self, forKey: .confidence)
        originatingRequestDescriptor = try c.decodeIfPresent(RequestDescriptor.self, forKey: .originatingRequestDescriptor)
        topLevelContours = try c.decode([Coded].self, forKey: .topLevelContours).map(\.contour)
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(uuid, forKey: .uuid)
        try c.encode(confidence, forKey: .confidence)
        try c.encodeIfPresent(originatingRequestDescriptor, forKey: .originatingRequestDescriptor)
        try c.encode(topLevelContours.map(Coded.init), forKey: .topLevelContours)
    }
}

extension FaceObservation {
    public struct CaptureQuality: Codable, Hashable, Sendable, CustomStringConvertible {
        public var description: String { "capture quality \(score)" }
        public let score: Float
        public let originatingRequestDescriptor: RequestDescriptor?
    }
    public struct Landmarks2D: Codable, Hashable, Sendable, CustomStringConvertible {
        public var description: String { "face landmarks of \(allPoints.points.count) points" }
        public struct Region: Codable, Hashable, Sendable, CustomStringConvertible {
            public var description: String { "\(points.count) points, \(pointsClassification)" }
            public enum PointsClassification: Codable, Hashable, Sendable { case closedPath, disconnected, openPath }
            public let points: [NormalizedPoint]
            public let pointsClassification: PointsClassification
            public let precisionEstimatesPerPoint: [Float]?
            public let originatingRequestDescriptor: RequestDescriptor?
            public func pointsInImageCoordinates(_ imageSize: CGSize, origin: CoordinateOrigin = .lowerLeft) -> [CGPoint] {
                points.map { $0.toImageCoordinates(imageSize, origin: origin) }
            }
        }
        public let originatingRequestDescriptor: RequestDescriptor?
        public let allPoints, faceContour, innerLips, outerLips, leftEye, rightEye, leftEyebrow, rightEyebrow, leftPupil, rightPupil: Region
        public let medianLine, nose, noseCrest: Region
    }
    public var captureQuality: CaptureQuality? { nil }
    public var landmarks: Landmarks2D? { nil }
}
