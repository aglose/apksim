// What the Objective-C classes give as numbers and ranges of NSString.
@_exported import Vision  // Clang module
import Foundation

extension VNFaceObservation {
    @nonobjc public var faceCaptureQuality: Float? { __faceCaptureQuality?.floatValue }
}
extension VNFaceLandmarkRegion2D {
    @nonobjc public var precisionEstimatesPerPoint: [Float]? { __precisionEstimatesPerPoint?.map(\.floatValue) }
}
extension VNRecognizedText {
    @nonobjc public func boundingBox(for range: Range<String.Index>) throws -> VNRectangleObservation? {
        try __boundingBox(for: NSRange(range, in: string))
    }
}
