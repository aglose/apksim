// The requests of iOS 18 that need a trained model or have not been written. An app can make them, read what they would find and ask for it; it
// gets VisionError.unsupportedRequest, and the log has the older request's class as a gap. Names and defaults are from Apple's documentation;
// where that says nothing, the text of the joints is their Swift name. Left out: CoreMLRequest, and members of types of Core ML and simd.
@_exported import Vision  // Clang module
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

public protocol _ApxRefused: ImageProcessingRequest {}
extension _ApxRefused {
    public func _apxResult(_ request: VNImageBasedRequest) throws -> Result { throw VisionError.unsupportedRequest("\(Self.self)") }
    public func _apxAnswer(_ result: Result) -> VisionResult { .error(self, VisionError.unsupportedRequest("\(Self.self)")) }  // there is never a result
}

public protocol StatefulRequest: VisionRequest {
    var frameAnalysisSpacing: CMTime { get }
    var minimumLatencyFrameCount: Int { get }
}
extension StatefulRequest where Self: AnyObject {
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}
public protocol TargetedRequest: VisionRequest {}

public enum ImageCropAndScaleAction: CaseIterable, Codable, Hashable, Sendable {
    case centerCrop, scaleToFit, scaleToFill, scaleToFitPlus90CCWRotation, scaleToFillPlus90CCWRotation
}

// ---- Of one picture ----
public struct CalculateImageAestheticsScoresRequest: _ApxRefused {
    public typealias Result = ImageAestheticsScoresObservation
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var cropAndScaleAction = ImageCropAndScaleAction.scaleToFill  // UNDOCUMENTED
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var descriptor: RequestDescriptor { .calculateImageAestheticsScoresRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNCalculateImageAestheticsScoresRequest() }
}
public struct DetectAnimalBodyPoseRequest: _ApxRefused {
    public typealias Result = [AnimalBodyPoseObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var supportedJointNames: [AnimalBodyPoseObservation.JointName] { [] }
    public var supportedJointsGroupNames: [AnimalBodyPoseObservation.JointsGroupName] { [] }
    public var descriptor: RequestDescriptor { .detectAnimalBodyPoseRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectAnimalBodyPoseRequest() }
}
public struct DetectContoursRequest: _ApxRefused {
    public typealias Result = ContoursObservation
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var contrastAdjustment: Float = 2
    public var contrastPivot: Float? = 0.5
    public var detectsDarkOnLight = true
    public var maximumImageDimension = 512
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var descriptor: RequestDescriptor { .detectContoursRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectContoursRequest() }
}
public struct DetectDocumentSegmentationRequest: _ApxRefused {
    public typealias Result = DetectedDocumentObservation?
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var descriptor: RequestDescriptor { .detectDocumentSegmentationRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectDocumentSegmentationRequest() }
}
public struct DetectFaceCaptureQualityRequest: _ApxRefused {
    public typealias Result = [FaceObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision3 }
    public static let supportedRevisions: [Revision] = [.revision3]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var inputFaceObservations: [FaceObservation]?
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision3 }
    public var descriptor: RequestDescriptor { .detectFaceCaptureQualityRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectFaceCaptureQualityRequest() }
}
public struct DetectFaceLandmarksRequest: _ApxRefused {
    public typealias Result = [FaceObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision3 }
    public static let supportedRevisions: [Revision] = [.revision3]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var inputFaceObservations: [FaceObservation]?
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision3 }
    public var descriptor: RequestDescriptor { .detectFaceLandmarksRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectFaceLandmarksRequest() }
}
public struct DetectHorizonRequest: _ApxRefused {
    public typealias Result = HorizonObservation?
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var descriptor: RequestDescriptor { .detectHorizonRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectHorizonRequest() }
}
public struct DetectHumanBodyPoseRequest: _ApxRefused {
    public typealias Result = [HumanBodyPoseObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision2 }
    public static let supportedRevisions: [Revision] = [.revision2]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var detectsHands = true
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision2 }
    public var supportedJointNames: [HumanBodyPoseObservation.JointName] { [] }
    public var supportedJointsGroupNames: [HumanBodyPoseObservation.JointsGroupName] { [] }
    public var descriptor: RequestDescriptor { .detectHumanBodyPoseRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectHumanBodyPoseRequest() }
}
public struct DetectHumanHandPoseRequest: _ApxRefused {
    public typealias Result = [HumanHandPoseObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var maximumHandCount = 2
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var supportedJointNames: [HumanHandPoseObservation.JointName] { [] }
    public var supportedJointsGroupNames: [HumanHandPoseObservation.JointsGroupName] { [] }
    public var descriptor: RequestDescriptor { .detectHumanHandPoseRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectHumanHandPoseRequest() }
}
public struct DetectTextRectanglesRequest: _ApxRefused {
    public typealias Result = [TextObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var reportCharacterBoxes = false
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var descriptor: RequestDescriptor { .detectTextRectanglesRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectTextRectanglesRequest() }
}
public struct GenerateAttentionBasedSaliencyImageRequest: _ApxRefused {
    public typealias Result = SaliencyImageObservation
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision2 }
    public static let supportedRevisions: [Revision] = [.revision2]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision2 }
    public var descriptor: RequestDescriptor { .generateAttentionBasedSaliencyImageRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNGenerateAttentionBasedSaliencyImageRequest() }
}
public struct GenerateObjectnessBasedSaliencyImageRequest: _ApxRefused {
    public typealias Result = SaliencyImageObservation
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision2 }
    public static let supportedRevisions: [Revision] = [.revision2]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision2 }
    public var descriptor: RequestDescriptor { .generateObjectnessBasedSaliencyImageRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNGenerateObjectnessBasedSaliencyImageRequest() }
}
public struct GenerateForegroundInstanceMaskRequest: _ApxRefused {
    public typealias Result = InstanceMaskObservation?
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var descriptor: RequestDescriptor { .generateForegroundInstanceMaskRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNGenerateForegroundInstanceMaskRequest() }
}
public struct GeneratePersonInstanceMaskRequest: _ApxRefused {
    public typealias Result = InstanceMaskObservation?
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var descriptor: RequestDescriptor { .generatePersonInstanceMaskRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNGeneratePersonInstanceMaskRequest() }
}
public struct GenerateImageFeaturePrintRequest: _ApxRefused {
    public typealias Result = FeaturePrintObservation
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision2 }
    public static let supportedRevisions: [Revision] = [.revision2]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var cropAndScaleAction = ImageCropAndScaleAction.scaleToFill
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision2 }
    public var descriptor: RequestDescriptor { .generateImageFeaturePrintRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNGenerateImageFeaturePrintRequest() }
}
public struct RecognizeAnimalsRequest: _ApxRefused {
    public typealias Result = [RecognizedObjectObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision2 }
    public enum Animal: String, Codable, Hashable, Sendable { case cat = "Cat", dog = "Dog" }
    public static let supportedRevisions: [Revision] = [.revision2]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision2 }
    public var supportedAnimals: [Animal] { [] }
    public var descriptor: RequestDescriptor { .recognizeAnimalsRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNRecognizeAnimalsRequest() }
}

// ---- Of one picture after the other ----
public final class DetectHumanBodyPose3DRequest: _ApxRefused, StatefulRequest, @unchecked Sendable {
    public typealias Result = [HumanBodyPose3DObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public let frameAnalysisSpacing: CMTime
    public var minimumLatencyFrameCount: Int { 1 }
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil, frameAnalysisSpacing: CMTime? = nil) {
        (self.revision, self.frameAnalysisSpacing) = (revision ?? .revision1, frameAnalysisSpacing ?? .zero)
    }
    public var supportedJointNames: [HumanBodyPose3DObservation.JointName] { [] }
    public var supportedJointsGroupNames: [HumanBodyPose3DObservation.JointsGroupName] { [] }
    public var descriptor: RequestDescriptor { .detectHumanBodyPose3DRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectHumanBodyPose3DRequest() }
}
public final class DetectTrajectoriesRequest: _ApxRefused, StatefulRequest, @unchecked Sendable {
    public typealias Result = [TrajectoryObservation]
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public let frameAnalysisSpacing: CMTime
    public var minimumLatencyFrameCount: Int { 1 }
    public let trajectoryLength: Int
    public var regionOfInterest = NormalizedRect.fullImage
    public var objectMinimumNormalizedRadius: Float = 0
    public var objectMaximumNormalizedRadius: Float = 1
    public var targetFrameTime = CMTime.indefinite
    public init(trajectoryLength: Int, _ revision: Revision? = nil, frameAnalysisSpacing: CMTime? = nil) {
        (self.revision, self.frameAnalysisSpacing, self.trajectoryLength) = (revision ?? .revision1, frameAnalysisSpacing ?? .zero, trajectoryLength)
    }
    public var descriptor: RequestDescriptor { .detectTrajectoriesRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest {
        VNDetectTrajectoriesRequest(frameAnalysisSpacing: frameAnalysisSpacing, trajectoryLength: trajectoryLength)
    }
}
public final class GeneratePersonSegmentationRequest: _ApxRefused, StatefulRequest, @unchecked Sendable {
    public typealias Result = PixelBufferObservation
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public enum QualityLevel: CaseIterable, Codable, Hashable, Sendable { case accurate, balanced, fast }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public let frameAnalysisSpacing: CMTime
    public var minimumLatencyFrameCount: Int { 1 }
    public var regionOfInterest = NormalizedRect.fullImage
    public var qualityLevel = QualityLevel.accurate
    public var outputPixelFormatType: OSType = 0x4C30_3038  // L008, one byte
    public init(_ revision: Revision? = nil, frameAnalysisSpacing: CMTime? = nil) {
        (self.revision, self.frameAnalysisSpacing) = (revision ?? .revision1, frameAnalysisSpacing ?? .zero)
    }
    public var supportedOutputPixelFormats: [OSType] { [] }
    public var descriptor: RequestDescriptor { .generatePersonSegmentationRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNGeneratePersonSegmentationRequest() }
}
public final class TrackObjectRequest: _ApxRefused, StatefulRequest, @unchecked Sendable {
    public typealias Result = DetectedObjectObservation?
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision2 }
    public static let supportedRevisions: [Revision] = [.revision2]
    public let revision: Revision
    public let frameAnalysisSpacing: CMTime
    public var minimumLatencyFrameCount: Int { 1 }
    public let inputObservation: any BoundingBoxProviding & VisionObservation
    public var regionOfInterest = NormalizedRect.fullImage
    public init(detectedObject: any BoundingBoxProviding & VisionObservation, _ revision: Revision? = nil, frameAnalysisSpacing: CMTime? = nil) {
        (self.revision, self.frameAnalysisSpacing, inputObservation) = (revision ?? .revision2, frameAnalysisSpacing ?? .zero, detectedObject)
    }
    public var descriptor: RequestDescriptor { .trackObjectRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest {
        VNTrackObjectRequest(detectedObjectObservation: VNDetectedObjectObservation(boundingBox: inputObservation.boundingBox.cgRect))
    }
}
public final class TrackRectangleRequest: _ApxRefused, StatefulRequest, @unchecked Sendable {
    public typealias Result = RectangleObservation?
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public enum TrackingLevel: CaseIterable, Codable, Hashable, Sendable { case accurate, fast }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public let frameAnalysisSpacing: CMTime
    public var minimumLatencyFrameCount: Int { 1 }
    public let inputObservation: any QuadrilateralProviding & VisionObservation
    public var trackingLevel = TrackingLevel.fast  // UNDOCUMENTED
    public var regionOfInterest = NormalizedRect.fullImage
    public init(detectedRectangle: any QuadrilateralProviding & VisionObservation, _ revision: Revision? = nil, frameAnalysisSpacing: CMTime? = nil) {
        (self.revision, self.frameAnalysisSpacing, inputObservation) = (revision ?? .revision1, frameAnalysisSpacing ?? .zero, detectedRectangle)
    }
    public var descriptor: RequestDescriptor { .trackRectangleRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest {
        let q = inputObservation
        return VNTrackRectangleRequest(rectangleObservation: VNRectangleObservation(requestRevision: 1, topLeft: q.topLeft.cgPoint, topRight: q.topRight.cgPoint,
                                                                                   bottomRight: q.bottomRight.cgPoint, bottomLeft: q.bottomLeft.cgPoint))
    }
}
public final class TrackOpticalFlowRequest: _ApxRefused, StatefulRequest, TargetedRequest, @unchecked Sendable {
    public typealias Result = OpticalFlowObservation?
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public enum ComputationAccuracy: CaseIterable, Codable, Hashable, Sendable { case low, medium, high, veryHigh }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public let frameAnalysisSpacing: CMTime
    public var minimumLatencyFrameCount: Int { 1 }
    public var regionOfInterest = NormalizedRect.fullImage
    public var computationAccuracy = ComputationAccuracy.medium
    public var outputPixelFormatType: OSType = 0x3243_3066  // 2C0f, two floats; UNDOCUMENTED
    public init(_ revision: Revision? = nil, frameAnalysisSpacing: CMTime? = nil) {
        (self.revision, self.frameAnalysisSpacing) = (revision ?? .revision1, frameAnalysisSpacing ?? .zero)
    }
    public var supportedOutputPixelFormatTypes: [OSType] { [] }
    public var descriptor: RequestDescriptor { .trackOpticalFlowRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNTrackOpticalFlowRequest() }
}
public final class TrackHomographicImageRegistrationRequest: _ApxRefused, StatefulRequest, TargetedRequest, @unchecked Sendable {
    public typealias Result = ImageHomographicAlignmentObservation
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public let frameAnalysisSpacing: CMTime
    public var minimumLatencyFrameCount: Int { 1 }
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil, frameAnalysisSpacing: CMTime? = nil) {
        (self.revision, self.frameAnalysisSpacing) = (revision ?? .revision1, frameAnalysisSpacing ?? .zero)
    }
    public var descriptor: RequestDescriptor { .trackHomographicImageRegistrationRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNTrackHomographicImageRegistrationRequest() }
}
public final class TrackTranslationalImageRegistrationRequest: _ApxRefused, StatefulRequest, TargetedRequest, @unchecked Sendable {
    public typealias Result = ImageTranslationAlignmentObservation
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public let frameAnalysisSpacing: CMTime
    public var minimumLatencyFrameCount: Int { 1 }
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil, frameAnalysisSpacing: CMTime? = nil) {
        (self.revision, self.frameAnalysisSpacing) = (revision ?? .revision1, frameAnalysisSpacing ?? .zero)
    }
    public var descriptor: RequestDescriptor { .trackTranslationalImageRegistrationRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNTrackTranslationalImageRegistrationRequest() }
}

/// Compares two pictures. No request of this kind has been written, so only what each refuses matters.
public final class TargetedImageRequestHandler: @unchecked Sendable {
    let target: ImageRequestHandler
    init(_ target: ImageRequestHandler) { self.target = target }
    public convenience init(source: CGImage, target: CGImage, orientation: CGImagePropertyOrientation? = nil) { self.init(ImageRequestHandler(target, orientation: orientation)) }
    public convenience init(source: CIImage, target: CIImage, orientation: CGImagePropertyOrientation? = nil) { self.init(ImageRequestHandler(target, orientation: orientation)) }
    public convenience init(source: CVPixelBuffer, target: CVPixelBuffer, orientation: CGImagePropertyOrientation? = nil) {
        self.init(ImageRequestHandler(target, orientation: orientation))
    }
    public convenience init(source: CMSampleBuffer, target: CMSampleBuffer, orientation: CGImagePropertyOrientation? = nil) {
        self.init(ImageRequestHandler(target, orientation: orientation))
    }
    public convenience init(source: Data, target: Data, orientation: CGImagePropertyOrientation? = nil) { self.init(ImageRequestHandler(target, orientation: orientation)) }
    public convenience init(sourceURL: URL, targetURL: URL, orientation: CGImagePropertyOrientation? = nil) { self.init(ImageRequestHandler(targetURL, orientation: orientation)) }

    public final func perform<T: TargetedRequest>(_ request: T) async throws -> T.Result { try await target.perform(request) }
    public final func perform<each T: TargetedRequest>(_ request: repeat each T) async throws -> (repeat (each T).Result) {
        (repeat try await target.perform(each request))
    }
    public final func performAll(_ requests: some Collection<any TargetedRequest>) -> some AsyncSequence<VisionResult, Never> {
        target.performAll(requests.map { $0 as any VisionRequest })
    }
}
