// iOS 18's requests, which are done by the older ones, and the handler. Those that find nothing here are at the end and in Refused.swift.
@_exported import Vision  // Clang module
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO

public enum ComputeStage: Codable, Hashable, Sendable {
    case main
    case postProcessing
}

public protocol VisionRequest: CustomStringConvertible, Hashable, Sendable {
    associatedtype Result: Sendable
    var descriptor: RequestDescriptor { get }
    func _apxRequest() -> VNImageBasedRequest
    func _apxResult(_ request: VNImageBasedRequest) throws -> Result
    func _apxAnswer(_ result: Result) -> VisionResult
}
extension VisionRequest {
    public var description: String { "\(Self.self)(\(descriptor))" }
}

public protocol ImageProcessingRequest: VisionRequest {
    var regionOfInterest: NormalizedRect { get set }
}
extension ImageProcessingRequest {
    public func perform(on image: CGImage, orientation: CGImagePropertyOrientation? = nil) async throws -> Result {
        try await ImageRequestHandler(image, orientation: orientation).perform(self)
    }
    public func perform(on image: CIImage, orientation: CGImagePropertyOrientation? = nil) async throws -> Result {
        try await ImageRequestHandler(image, orientation: orientation).perform(self)
    }
    public func perform(on pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation? = nil) async throws -> Result {
        try await ImageRequestHandler(pixelBuffer, orientation: orientation).perform(self)
    }
    public func perform(on sampleBuffer: CMSampleBuffer, orientation: CGImagePropertyOrientation? = nil) async throws -> Result {
        try await ImageRequestHandler(sampleBuffer, orientation: orientation).perform(self)
    }
    public func perform(on data: Data, orientation: CGImagePropertyOrientation? = nil) async throws -> Result {
        try await ImageRequestHandler(data, orientation: orientation).perform(self)
    }
    public func perform(on url: URL, orientation: CGImagePropertyOrientation? = nil) async throws -> Result {
        try await ImageRequestHandler(url, orientation: orientation).perform(self)
    }
}

public final class ImageRequestHandler: @unchecked Sendable {
    let handler: VNImageRequestHandler
    init(_ handler: VNImageRequestHandler) { self.handler = handler }
    public convenience init(_ image: CGImage, orientation: CGImagePropertyOrientation? = nil) {
        self.init(orientation.map { VNImageRequestHandler(cgImage: image, orientation: $0, options: [:]) } ?? VNImageRequestHandler(cgImage: image, options: [:]))
    }
    public convenience init(_ image: CIImage, orientation: CGImagePropertyOrientation? = nil) {
        self.init(orientation.map { VNImageRequestHandler(ciImage: image, orientation: $0, options: [:]) } ?? VNImageRequestHandler(ciImage: image, options: [:]))
    }
    public convenience init(_ pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation? = nil) {
        self.init(orientation.map { VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: $0, options: [:]) }
            ?? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:]))
    }
    public convenience init(_ sampleBuffer: CMSampleBuffer, orientation: CGImagePropertyOrientation? = nil) {
        self.init(orientation.map { VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: $0, options: [:]) }
            ?? VNImageRequestHandler(cmSampleBuffer: sampleBuffer, options: [:]))
    }
    public convenience init(_ data: Data, orientation: CGImagePropertyOrientation? = nil) {
        self.init(orientation.map { VNImageRequestHandler(data: data, orientation: $0, options: [:]) } ?? VNImageRequestHandler(data: data, options: [:]))
    }
    public convenience init(_ imageURL: URL, orientation: CGImagePropertyOrientation? = nil) {
        self.init(orientation.map { VNImageRequestHandler(url: imageURL, orientation: $0, options: [:]) } ?? VNImageRequestHandler(url: imageURL, options: [:]))
    }

    public final func perform<T: VisionRequest>(_ request: T) async throws -> T.Result {
        try await Self.away { try self.now(request) }
    }
    public final func perform<each T: VisionRequest>(_ request: repeat each T) async throws -> (repeat (each T).Result) {
        (repeat try await perform(each request))
    }
    /// What each gives, as it comes; one that fails is an `error` among them.
    public final func performAll(_ requests: some Collection<any VisionRequest>) -> some AsyncSequence<VisionResult, Never> {
        let all = Array(requests)
        return AsyncStream<VisionResult> { out in
            let task = Task.detached {
                for r in all { out.yield(self.answer(r)) }
                out.finish()
            }
            out.onTermination = { _ in task.cancel() }
        }
    }
    func answer(_ r: some VisionRequest) -> VisionResult {
        do { return r._apxAnswer(try now(r)) } catch { return .error(r, error) }
    }
    func now<T: VisionRequest>(_ request: T) throws -> T.Result {
        if Task.isCancelled { throw VisionError.requestCancelled("The request was cancelled") }
        let old = request._apxRequest()
        if let r = request as? any ImageProcessingRequest { old.regionOfInterest = r.regionOfInterest.cgRect }
        do { try handler.perform([old]) } catch { throw VisionError(error) }
        return try request._apxResult(old)
    }
    /// Not on the actor of whoever asks, who may be the main one.
    static func away<R: Sendable>(_ work: @escaping @Sendable () throws -> R) async throws -> R {
        let task = Task.detached(operation: work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}

public enum RequestDescriptor: Codable, Hashable, Sendable, CustomStringConvertible {
    case calculateImageAestheticsScoresRequest(CalculateImageAestheticsScoresRequest.Revision)
    case classifyImageRequest(ClassifyImageRequest.Revision)
    case detectAnimalBodyPoseRequest(DetectAnimalBodyPoseRequest.Revision)
    case detectBarcodesRequest(DetectBarcodesRequest.Revision)
    case detectContoursRequest(DetectContoursRequest.Revision)
    case detectDocumentSegmentationRequest(DetectDocumentSegmentationRequest.Revision)
    case detectFaceCaptureQualityRequest(DetectFaceCaptureQualityRequest.Revision)
    case detectFaceLandmarksRequest(DetectFaceLandmarksRequest.Revision)
    case detectFaceRectanglesRequest(DetectFaceRectanglesRequest.Revision)
    case detectHorizonRequest(DetectHorizonRequest.Revision)
    case detectHumanBodyPose3DRequest(DetectHumanBodyPose3DRequest.Revision)
    case detectHumanBodyPoseRequest(DetectHumanBodyPoseRequest.Revision)
    case detectHumanHandPoseRequest(DetectHumanHandPoseRequest.Revision)
    case detectHumanRectanglesRequest(DetectHumanRectanglesRequest.Revision)
    case detectRectanglesRequest(DetectRectanglesRequest.Revision)
    case detectTextRectanglesRequest(DetectTextRectanglesRequest.Revision)
    case detectTrajectoriesRequest(DetectTrajectoriesRequest.Revision)
    case generateAttentionBasedSaliencyImageRequest(GenerateAttentionBasedSaliencyImageRequest.Revision)
    case generateForegroundInstanceMaskRequest(GenerateForegroundInstanceMaskRequest.Revision)
    case generateImageFeaturePrintRequest(GenerateImageFeaturePrintRequest.Revision)
    case generateObjectnessBasedSaliencyImageRequest(GenerateObjectnessBasedSaliencyImageRequest.Revision)
    case generatePersonInstanceMaskRequest(GeneratePersonInstanceMaskRequest.Revision)
    case generatePersonSegmentationRequest(GeneratePersonSegmentationRequest.Revision)
    case recognizeAnimalsRequest(RecognizeAnimalsRequest.Revision)
    case recognizeTextRequest(RecognizeTextRequest.Revision)
    case trackHomographicImageRegistrationRequest(TrackHomographicImageRegistrationRequest.Revision)
    case trackObjectRequest(TrackObjectRequest.Revision)
    case trackOpticalFlowRequest(TrackOpticalFlowRequest.Revision)
    case trackRectangleRequest(TrackRectangleRequest.Revision)
    case trackTranslationalImageRegistrationRequest(TrackTranslationalImageRegistrationRequest.Revision)
    public var description: String {
        switch self {
        case .calculateImageAestheticsScoresRequest(let r): return "CalculateImageAestheticsScoresRequest, \(r)"
        case .classifyImageRequest(let r): return "ClassifyImageRequest, \(r)"
        case .detectAnimalBodyPoseRequest(let r): return "DetectAnimalBodyPoseRequest, \(r)"
        case .detectBarcodesRequest(let r): return "DetectBarcodesRequest, \(r)"
        case .detectContoursRequest(let r): return "DetectContoursRequest, \(r)"
        case .detectDocumentSegmentationRequest(let r): return "DetectDocumentSegmentationRequest, \(r)"
        case .detectFaceCaptureQualityRequest(let r): return "DetectFaceCaptureQualityRequest, \(r)"
        case .detectFaceLandmarksRequest(let r): return "DetectFaceLandmarksRequest, \(r)"
        case .detectFaceRectanglesRequest(let r): return "DetectFaceRectanglesRequest, \(r)"
        case .detectHorizonRequest(let r): return "DetectHorizonRequest, \(r)"
        case .detectHumanBodyPose3DRequest(let r): return "DetectHumanBodyPose3DRequest, \(r)"
        case .detectHumanBodyPoseRequest(let r): return "DetectHumanBodyPoseRequest, \(r)"
        case .detectHumanHandPoseRequest(let r): return "DetectHumanHandPoseRequest, \(r)"
        case .detectHumanRectanglesRequest(let r): return "DetectHumanRectanglesRequest, \(r)"
        case .detectRectanglesRequest(let r): return "DetectRectanglesRequest, \(r)"
        case .detectTextRectanglesRequest(let r): return "DetectTextRectanglesRequest, \(r)"
        case .detectTrajectoriesRequest(let r): return "DetectTrajectoriesRequest, \(r)"
        case .generateAttentionBasedSaliencyImageRequest(let r): return "GenerateAttentionBasedSaliencyImageRequest, \(r)"
        case .generateForegroundInstanceMaskRequest(let r): return "GenerateForegroundInstanceMaskRequest, \(r)"
        case .generateImageFeaturePrintRequest(let r): return "GenerateImageFeaturePrintRequest, \(r)"
        case .generateObjectnessBasedSaliencyImageRequest(let r): return "GenerateObjectnessBasedSaliencyImageRequest, \(r)"
        case .generatePersonInstanceMaskRequest(let r): return "GeneratePersonInstanceMaskRequest, \(r)"
        case .generatePersonSegmentationRequest(let r): return "GeneratePersonSegmentationRequest, \(r)"
        case .recognizeAnimalsRequest(let r): return "RecognizeAnimalsRequest, \(r)"
        case .recognizeTextRequest(let r): return "RecognizeTextRequest, \(r)"
        case .trackHomographicImageRegistrationRequest(let r): return "TrackHomographicImageRegistrationRequest, \(r)"
        case .trackObjectRequest(let r): return "TrackObjectRequest, \(r)"
        case .trackOpticalFlowRequest(let r): return "TrackOpticalFlowRequest, \(r)"
        case .trackRectangleRequest(let r): return "TrackRectangleRequest, \(r)"
        case .trackTranslationalImageRegistrationRequest(let r): return "TrackTranslationalImageRegistrationRequest, \(r)"
        }
    }
}

public enum VisionResult: Equatable, Sendable, CustomStringConvertible {
    case calculateImageAestheticsScores(CalculateImageAestheticsScoresRequest, ImageAestheticsScoresObservation)
    case classifyImage(ClassifyImageRequest, [ClassificationObservation])
    case detectAnimalBodyPose(DetectAnimalBodyPoseRequest, [AnimalBodyPoseObservation])
    case detectBarcodes(DetectBarcodesRequest, [BarcodeObservation])
    case detectContours(DetectContoursRequest, ContoursObservation)
    case detectDocumentSegmentation(DetectDocumentSegmentationRequest, DetectedDocumentObservation?)
    case detectFaceCaptureQuality(DetectFaceCaptureQualityRequest, [FaceObservation])
    case detectFaceLandmarks(DetectFaceLandmarksRequest, [FaceObservation])
    case detectFaceRectangles(DetectFaceRectanglesRequest, [FaceObservation])
    case detectHorizon(DetectHorizonRequest, HorizonObservation?)
    case detectHumanBodyPose3D(DetectHumanBodyPose3DRequest, [HumanBodyPose3DObservation])
    case detectHumanBodyPose(DetectHumanBodyPoseRequest, [HumanBodyPoseObservation])
    case detectHumanHandPose(DetectHumanHandPoseRequest, [HumanHandPoseObservation])
    case detectHumanRectangles(DetectHumanRectanglesRequest, [HumanObservation])
    case detectRectangles(DetectRectanglesRequest, [RectangleObservation])
    case detectTextRectangles(DetectTextRectanglesRequest, [TextObservation])
    case detectTrajectories(DetectTrajectoriesRequest, [TrajectoryObservation])
    case generateAttentionBasedSaliencyImage(GenerateAttentionBasedSaliencyImageRequest, SaliencyImageObservation)
    case generateForegroundInstanceMask(GenerateForegroundInstanceMaskRequest, InstanceMaskObservation?)
    case generateImageFeaturePrint(GenerateImageFeaturePrintRequest, FeaturePrintObservation)
    case generateObjectnessBasedSaliencyImage(GenerateObjectnessBasedSaliencyImageRequest, SaliencyImageObservation)
    case generatePersonInstanceMask(GeneratePersonInstanceMaskRequest, InstanceMaskObservation?)
    case generatePersonSegmentation(GeneratePersonSegmentationRequest, PixelBufferObservation)
    case recognizeAnimals(RecognizeAnimalsRequest, [RecognizedObjectObservation])
    case recognizeText(RecognizeTextRequest, [RecognizedTextObservation])
    case trackHomographicImageRegistration(TrackHomographicImageRegistrationRequest, ImageHomographicAlignmentObservation)
    case trackObject(TrackObjectRequest, DetectedObjectObservation?)
    case trackOpticalFlow(TrackOpticalFlowRequest, OpticalFlowObservation?)
    case trackRectangle(TrackRectangleRequest, RectangleObservation?)
    case trackTranslationalImageRegistration(TrackTranslationalImageRegistrationRequest, ImageTranslationAlignmentObservation)
    case error(any VisionRequest, any Error)
    // UNDOCUMENTED: when two errors are the same. Here those of one domain and code for requests of one kind.
    public static func == (lhs: VisionResult, rhs: VisionResult) -> Bool {
        switch (lhs, rhs) {
        case (.calculateImageAestheticsScores(let r, let o), .calculateImageAestheticsScores(let s, let p)): return r == s && o == p
        case (.classifyImage(let r, let o), .classifyImage(let s, let p)): return r == s && o == p
        case (.detectAnimalBodyPose(let r, let o), .detectAnimalBodyPose(let s, let p)): return r == s && o == p
        case (.detectBarcodes(let r, let o), .detectBarcodes(let s, let p)): return r == s && o == p
        case (.detectContours(let r, let o), .detectContours(let s, let p)): return r == s && o == p
        case (.detectDocumentSegmentation(let r, let o), .detectDocumentSegmentation(let s, let p)): return r == s && o == p
        case (.detectFaceCaptureQuality(let r, let o), .detectFaceCaptureQuality(let s, let p)): return r == s && o == p
        case (.detectFaceLandmarks(let r, let o), .detectFaceLandmarks(let s, let p)): return r == s && o == p
        case (.detectFaceRectangles(let r, let o), .detectFaceRectangles(let s, let p)): return r == s && o == p
        case (.detectHorizon(let r, let o), .detectHorizon(let s, let p)): return r == s && o == p
        case (.detectHumanBodyPose3D(let r, let o), .detectHumanBodyPose3D(let s, let p)): return r == s && o == p
        case (.detectHumanBodyPose(let r, let o), .detectHumanBodyPose(let s, let p)): return r == s && o == p
        case (.detectHumanHandPose(let r, let o), .detectHumanHandPose(let s, let p)): return r == s && o == p
        case (.detectHumanRectangles(let r, let o), .detectHumanRectangles(let s, let p)): return r == s && o == p
        case (.detectRectangles(let r, let o), .detectRectangles(let s, let p)): return r == s && o == p
        case (.detectTextRectangles(let r, let o), .detectTextRectangles(let s, let p)): return r == s && o == p
        case (.detectTrajectories(let r, let o), .detectTrajectories(let s, let p)): return r == s && o == p
        case (.generateAttentionBasedSaliencyImage(let r, let o), .generateAttentionBasedSaliencyImage(let s, let p)): return r == s && o == p
        case (.generateForegroundInstanceMask(let r, let o), .generateForegroundInstanceMask(let s, let p)): return r == s && o == p
        case (.generateImageFeaturePrint(let r, let o), .generateImageFeaturePrint(let s, let p)): return r == s && o == p
        case (.generateObjectnessBasedSaliencyImage(let r, let o), .generateObjectnessBasedSaliencyImage(let s, let p)): return r == s && o == p
        case (.generatePersonInstanceMask(let r, let o), .generatePersonInstanceMask(let s, let p)): return r == s && o == p
        case (.generatePersonSegmentation(let r, let o), .generatePersonSegmentation(let s, let p)): return r == s && o == p
        case (.recognizeAnimals(let r, let o), .recognizeAnimals(let s, let p)): return r == s && o == p
        case (.recognizeText(let r, let o), .recognizeText(let s, let p)): return r == s && o == p
        case (.trackHomographicImageRegistration(let r, let o), .trackHomographicImageRegistration(let s, let p)): return r == s && o == p
        case (.trackObject(let r, let o), .trackObject(let s, let p)): return r == s && o == p
        case (.trackOpticalFlow(let r, let o), .trackOpticalFlow(let s, let p)): return r == s && o == p
        case (.trackRectangle(let r, let o), .trackRectangle(let s, let p)): return r == s && o == p
        case (.trackTranslationalImageRegistration(let r, let o), .trackTranslationalImageRegistration(let s, let p)): return r == s && o == p
        case (.error(let r, let e), .error(let s, let f)):
            return r.descriptor == s.descriptor && (e as NSError).domain == (f as NSError).domain && (e as NSError).code == (f as NSError).code
        default: return false
        }
    }
    public var description: String {
        switch self {
        case .calculateImageAestheticsScores(let r, let o): return "\(r): \(o)"
        case .classifyImage(let r, let o): return "\(r): \(o)"
        case .detectAnimalBodyPose(let r, let o): return "\(r): \(o)"
        case .detectBarcodes(let r, let o): return "\(r): \(o)"
        case .detectContours(let r, let o): return "\(r): \(o)"
        case .detectDocumentSegmentation(let r, let o): return "\(r): \(o.map { "\($0)" } ?? "nil")"
        case .detectFaceCaptureQuality(let r, let o): return "\(r): \(o)"
        case .detectFaceLandmarks(let r, let o): return "\(r): \(o)"
        case .detectFaceRectangles(let r, let o): return "\(r): \(o)"
        case .detectHorizon(let r, let o): return "\(r): \(o.map { "\($0)" } ?? "nil")"
        case .detectHumanBodyPose3D(let r, let o): return "\(r): \(o)"
        case .detectHumanBodyPose(let r, let o): return "\(r): \(o)"
        case .detectHumanHandPose(let r, let o): return "\(r): \(o)"
        case .detectHumanRectangles(let r, let o): return "\(r): \(o)"
        case .detectRectangles(let r, let o): return "\(r): \(o)"
        case .detectTextRectangles(let r, let o): return "\(r): \(o)"
        case .detectTrajectories(let r, let o): return "\(r): \(o)"
        case .generateAttentionBasedSaliencyImage(let r, let o): return "\(r): \(o)"
        case .generateForegroundInstanceMask(let r, let o): return "\(r): \(o.map { "\($0)" } ?? "nil")"
        case .generateImageFeaturePrint(let r, let o): return "\(r): \(o)"
        case .generateObjectnessBasedSaliencyImage(let r, let o): return "\(r): \(o)"
        case .generatePersonInstanceMask(let r, let o): return "\(r): \(o.map { "\($0)" } ?? "nil")"
        case .generatePersonSegmentation(let r, let o): return "\(r): \(o)"
        case .recognizeAnimals(let r, let o): return "\(r): \(o)"
        case .recognizeText(let r, let o): return "\(r): \(o)"
        case .trackHomographicImageRegistration(let r, let o): return "\(r): \(o)"
        case .trackObject(let r, let o): return "\(r): \(o.map { "\($0)" } ?? "nil")"
        case .trackOpticalFlow(let r, let o): return "\(r): \(o.map { "\($0)" } ?? "nil")"
        case .trackRectangle(let r, let o): return "\(r): \(o.map { "\($0)" } ?? "nil")"
        case .trackTranslationalImageRegistration(let r, let o): return "\(r): \(o)"
        case .error(let r, let e): return "\(r): \(e)"
        }
    }
}

public struct DetectBarcodesRequest: ImageProcessingRequest {
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision4 }
    public static let supportedRevisions: [Revision] = [.revision4]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var symbologies: [BarcodeSymbology]
    public var coalescesCompositeSymbologies = false
    public init(_ revision: Revision? = nil) {
        self.revision = revision ?? .revision4
        symbologies = Self.readable
    }
    static let readable = (try? VNDetectBarcodesRequest().supportedSymbologies())?.compactMap { BarcodeSymbology.kinds[$0] } ?? []
    public var supportedSymbologies: [BarcodeSymbology] { Self.readable }
    public var descriptor: RequestDescriptor { .detectBarcodesRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest {
        let r = VNDetectBarcodesRequest()
        r.symbologies = symbologies.compactMap { BarcodeSymbology.names[$0] }
        return r
    }
    public func _apxResult(_ request: VNImageBasedRequest) -> [BarcodeObservation] {
        (request.results as? [VNBarcodeObservation] ?? []).map { BarcodeObservation($0, descriptor) }
    }
    public func _apxAnswer(_ result: [BarcodeObservation]) -> VisionResult { .detectBarcodes(self, result) }
}

public struct DetectRectanglesRequest: ImageProcessingRequest {
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision1 }
    public static let supportedRevisions: [Revision] = [.revision1]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var minimumAspectRatio: Float = 0.5
    public var maximumAspectRatio: Float = 1  // UNDOCUMENTED, as in the older request
    public var quadratureToleranceDegrees: Float = 30
    public var minimumSize: Float = 0.2
    public var minimumConfidence: Float = 0
    public var maximumObservations = 1
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision1 }
    public var descriptor: RequestDescriptor { .detectRectanglesRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest {
        let r = VNDetectRectanglesRequest()
        (r.minimumAspectRatio, r.maximumAspectRatio, r.quadratureTolerance) = (minimumAspectRatio, maximumAspectRatio, quadratureToleranceDegrees)
        (r.minimumSize, r.minimumConfidence, r.maximumObservations) = (minimumSize, minimumConfidence, max(0, maximumObservations))
        return r
    }
    public func _apxResult(_ request: VNImageBasedRequest) -> [RectangleObservation] {
        (request.results as? [VNRectangleObservation] ?? []).map { RectangleObservation($0, descriptor) }
    }
    public func _apxAnswer(_ result: [RectangleObservation]) -> VisionResult { .detectRectangles(self, result) }
}

// ---- What fails: the older request says so, and names itself as a gap ----
public struct RecognizeTextRequest: ImageProcessingRequest {
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision3 }
    public enum RecognitionLevel: CaseIterable, Codable, Hashable, Sendable { case accurate, fast }
    public static let supportedRevisions: [Revision] = [.revision3]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var recognitionLevel = RecognitionLevel.accurate
    public var recognitionLanguages = [Locale.Language(identifier: "en-US")]  // UNDOCUMENTED
    public var automaticallyDetectsLanguage = false
    public var usesLanguageCorrection = true
    public var customWords: [String] = []
    public var minimumTextHeightFraction: Float = 0
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision3 }
    public var supportedRecognitionLanguages: [Locale.Language] { [] }
    public var descriptor: RequestDescriptor { .recognizeTextRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNRecognizeTextRequest() }
    public func _apxResult(_ request: VNImageBasedRequest) -> [RecognizedTextObservation] { [] }
    public func _apxAnswer(_ result: [RecognizedTextObservation]) -> VisionResult { .recognizeText(self, result) }
}
public struct DetectFaceRectanglesRequest: ImageProcessingRequest {
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision3 }
    public static let supportedRevisions: [Revision] = [.revision3]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision3 }
    public var descriptor: RequestDescriptor { .detectFaceRectanglesRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectFaceRectanglesRequest() }
    public func _apxResult(_ request: VNImageBasedRequest) -> [FaceObservation] { [] }
    public func _apxAnswer(_ result: [FaceObservation]) -> VisionResult { .detectFaceRectangles(self, result) }
}
public struct DetectHumanRectanglesRequest: ImageProcessingRequest {
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision2 }
    public static let supportedRevisions: [Revision] = [.revision2]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public var upperBodyOnly = true
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision2 }
    public var descriptor: RequestDescriptor { .detectHumanRectanglesRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNDetectHumanRectanglesRequest() }
    public func _apxResult(_ request: VNImageBasedRequest) -> [HumanObservation] { [] }
    public func _apxAnswer(_ result: [HumanObservation]) -> VisionResult { .detectHumanRectangles(self, result) }
}
public struct ClassifyImageRequest: ImageProcessingRequest {
    public enum Revision: Codable, Comparable, Hashable, Sendable { case revision2 }
    public static let supportedRevisions: [Revision] = [.revision2]
    public let revision: Revision
    public var regionOfInterest = NormalizedRect.fullImage
    public init(_ revision: Revision? = nil) { self.revision = revision ?? .revision2 }
    public var supportedIdentifiers: [String] { [] }
    public var descriptor: RequestDescriptor { .classifyImageRequest(revision) }
    public func _apxRequest() -> VNImageBasedRequest { VNClassifyImageRequest() }
    public func _apxResult(_ request: VNImageBasedRequest) -> [ClassificationObservation] { [] }
    public func _apxAnswer(_ result: [ClassificationObservation]) -> VisionResult { .classifyImage(self, result) }
}
