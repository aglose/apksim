// What Apple's documentation says of Vision (https://developer.apple.com/documentation/vision), with what needs Core ML (which is
// not here, so that no model gets into a VNCoreMLModel) and poses in space, which nothing here finds.
#ifndef APX_VISION_H
#define APX_VISION_H
#import <CoreGraphics/CoreGraphics.h>
#import <CoreImage/CoreImage.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ImageIO/CGImageProperties.h>
#if __has_include(<simd/simd.h>)
#import <simd/simd.h>
#else  // the two of its types that are here
typedef __attribute__((__ext_vector_type__(4))) float simd_float4;
typedef struct { simd_float4 columns[4]; } simd_float4x4;
#endif
NS_ASSUME_NONNULL_BEGIN
@class MLModel, MLFeatureValue;
@protocol MLFeatureProvider;

typedef float VNConfidence, VNAspectRatio, VNDegrees;
typedef NSString *VNBarcodeSymbology NS_TYPED_ENUM;
typedef NSString *VNImageOption NS_TYPED_ENUM;
typedef NSString *VNComputeStage NS_TYPED_ENUM;
typedef NSString *VNAnimalIdentifier NS_TYPED_ENUM;
typedef NSString *VNRecognizedPointKey NS_TYPED_ENUM;
typedef NSString *VNRecognizedPointGroupKey NS_TYPED_ENUM;
typedef VNRecognizedPointKey VNAnimalBodyPoseObservationJointName NS_TYPED_ENUM NS_SWIFT_NAME(VNAnimalBodyPoseObservation.JointName);
typedef VNRecognizedPointGroupKey VNAnimalBodyPoseObservationJointsGroupName NS_TYPED_ENUM NS_SWIFT_NAME(VNAnimalBodyPoseObservation.JointsGroupName);
typedef VNRecognizedPointKey VNHumanBodyPoseObservationJointName NS_TYPED_ENUM NS_SWIFT_NAME(VNHumanBodyPoseObservation.JointName);
typedef VNRecognizedPointKey VNHumanBodyPose3DObservationJointName NS_TYPED_ENUM NS_SWIFT_NAME(VNHumanBodyPose3DObservation.JointName);
typedef VNRecognizedPointGroupKey VNHumanBodyPose3DObservationJointsGroupName NS_TYPED_ENUM NS_SWIFT_NAME(VNHumanBodyPose3DObservation.JointsGroupName);
typedef VNRecognizedPointGroupKey VNHumanBodyPoseObservationJointsGroupName NS_TYPED_ENUM NS_SWIFT_NAME(VNHumanBodyPoseObservation.JointsGroupName);
typedef VNRecognizedPointKey VNHumanHandPoseObservationJointName NS_TYPED_ENUM NS_SWIFT_NAME(VNHumanHandPoseObservation.JointName);
typedef VNRecognizedPointGroupKey VNHumanHandPoseObservationJointsGroupName NS_TYPED_ENUM NS_SWIFT_NAME(VNHumanHandPoseObservation.JointsGroupName);
@class VNRequest;
typedef void (^VNRequestCompletionHandler)(VNRequest *request, NSError *_Nullable error);

// UNDOCUMENTED: the numbers of all enumerations here, but for those of errors that apps have shown in messages (3, 9, 13, 14).
FOUNDATION_EXPORT NSErrorDomain const VNErrorDomain;
typedef NS_ENUM(NSInteger, VNErrorCode) {
  VNErrorTuriCoreErrorCode = -1,
  VNErrorOK = 0,
  VNErrorRequestCancelled,
  VNErrorInvalidFormat,
  VNErrorOperationFailed,
  VNErrorOutOfBoundsError,
  VNErrorInvalidOption,
  VNErrorIOError,
  VNErrorMissingOption,
  VNErrorNotImplemented,
  VNErrorInternalError,
  VNErrorOutOfMemory,
  VNErrorUnknownError,
  VNErrorInvalidOperation,
  VNErrorInvalidImage,
  VNErrorInvalidArgument,
  VNErrorInvalidModel,
  VNErrorUnsupportedRevision,
  VNErrorDataUnavailable,
  VNErrorTimeStampNotFound,
  VNErrorUnsupportedRequest,
  VNErrorTimeout,
  VNErrorUnsupportedComputeStage,
  VNErrorUnsupportedComputeDevice,
};
typedef NS_ENUM(NSInteger, VNBarcodeCompositeType) {
  VNBarcodeCompositeTypeNone = 0,
  VNBarcodeCompositeTypeLinked,
  VNBarcodeCompositeTypeGS1TypeA,
  VNBarcodeCompositeTypeGS1TypeB,
  VNBarcodeCompositeTypeGS1TypeC,
};
typedef NS_ENUM(NSInteger, VNChirality) { VNChiralityUnknown = 0, VNChiralityLeft = -1, VNChiralityRight = 1 };
typedef NS_ENUM(NSInteger, VNPointsClassification) {
  VNPointsClassificationDisconnected = 0,
  VNPointsClassificationOpenPath,
  VNPointsClassificationClosedPath,
};
typedef NS_ENUM(NSUInteger, VNElementType) { VNElementTypeUnknown = 0, VNElementTypeFloat = 1, VNElementTypeDouble = 2 };
typedef NS_ENUM(NSUInteger, VNImageCropAndScaleOption) {
  VNImageCropAndScaleOptionCenterCrop = 0,
  VNImageCropAndScaleOptionScaleFit = 1,
  VNImageCropAndScaleOptionScaleFill = 2,
  VNImageCropAndScaleOptionScaleFitRotate90CCW = 0x101,
  VNImageCropAndScaleOptionScaleFillRotate90CCW = 0x102,
};
typedef NS_ENUM(NSUInteger, VNRequestFaceLandmarksConstellation) {
  VNRequestFaceLandmarksConstellationNotDefined = 0,
  VNRequestFaceLandmarksConstellation65Points,
  VNRequestFaceLandmarksConstellation76Points,
};
typedef NS_ENUM(NSInteger, VNRequestTextRecognitionLevel) { VNRequestTextRecognitionLevelAccurate = 0, VNRequestTextRecognitionLevelFast };
typedef NS_ENUM(NSUInteger, VNRequestTrackingLevel) { VNRequestTrackingLevelAccurate = 0, VNRequestTrackingLevelFast };
typedef NS_ENUM(NSUInteger, VNGenerateOpticalFlowRequestComputationAccuracy) {
  VNGenerateOpticalFlowRequestComputationAccuracyLow = 0,
  VNGenerateOpticalFlowRequestComputationAccuracyMedium,
  VNGenerateOpticalFlowRequestComputationAccuracyHigh,
  VNGenerateOpticalFlowRequestComputationAccuracyVeryHigh,
} NS_SWIFT_NAME(VNGenerateOpticalFlowRequest.ComputationAccuracy);
typedef NS_ENUM(NSUInteger, VNTrackOpticalFlowRequestComputationAccuracy) {
  VNTrackOpticalFlowRequestComputationAccuracyLow = 0,
  VNTrackOpticalFlowRequestComputationAccuracyMedium,
  VNTrackOpticalFlowRequestComputationAccuracyHigh,
  VNTrackOpticalFlowRequestComputationAccuracyVeryHigh,
} NS_SWIFT_NAME(VNTrackOpticalFlowRequest.ComputationAccuracy);
typedef NS_ENUM(NSUInteger, VNGeneratePersonSegmentationRequestQualityLevel) {
  VNGeneratePersonSegmentationRequestQualityLevelAccurate = 0,
  VNGeneratePersonSegmentationRequestQualityLevelBalanced,
  VNGeneratePersonSegmentationRequestQualityLevelFast,
} NS_SWIFT_NAME(VNGeneratePersonSegmentationRequest.QualityLevel);

FOUNDATION_EXPORT double VNVisionVersionNumber;
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyAztec NS_SWIFT_NAME(aztec);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCodabar NS_SWIFT_NAME(codabar);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode128 NS_SWIFT_NAME(code128);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode39 NS_SWIFT_NAME(code39);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode39Checksum NS_SWIFT_NAME(code39Checksum);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode39FullASCII NS_SWIFT_NAME(code39FullASCII);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode39FullASCIIChecksum NS_SWIFT_NAME(code39FullASCIIChecksum);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode93 NS_SWIFT_NAME(code93);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyCode93i NS_SWIFT_NAME(code93i);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyDataMatrix NS_SWIFT_NAME(dataMatrix);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyEAN13 NS_SWIFT_NAME(ean13);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyEAN8 NS_SWIFT_NAME(ean8);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyGS1DataBar NS_SWIFT_NAME(gs1DataBar);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyGS1DataBarExpanded NS_SWIFT_NAME(gs1DataBarExpanded);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyGS1DataBarLimited NS_SWIFT_NAME(gs1DataBarLimited);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyI2of5 NS_SWIFT_NAME(i2of5);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyI2of5Checksum NS_SWIFT_NAME(i2of5Checksum);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyITF14 NS_SWIFT_NAME(itf14);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyMSIPlessey NS_SWIFT_NAME(msiPlessey);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyMicroPDF417 NS_SWIFT_NAME(microPDF417);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyMicroQR NS_SWIFT_NAME(microQR);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyPDF417 NS_SWIFT_NAME(pdf417);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyQR NS_SWIFT_NAME(qr);
FOUNDATION_EXPORT VNBarcodeSymbology const VNBarcodeSymbologyUPCE NS_SWIFT_NAME(upce);
FOUNDATION_EXPORT VNImageOption const VNImageOptionCIContext, VNImageOptionCameraIntrinsics, VNImageOptionProperties;
FOUNDATION_EXPORT VNComputeStage const VNComputeStageMain, VNComputeStagePostProcessing;
FOUNDATION_EXPORT VNAnimalIdentifier const VNAnimalIdentifierCat, VNAnimalIdentifierDog;
FOUNDATION_EXPORT VNRecognizedPointKey const VNBodyLandmarkKeyLeftAnkle, VNBodyLandmarkKeyLeftEar, VNBodyLandmarkKeyLeftElbow,
    VNBodyLandmarkKeyLeftEye, VNBodyLandmarkKeyLeftHip, VNBodyLandmarkKeyLeftKnee, VNBodyLandmarkKeyLeftShoulder,
    VNBodyLandmarkKeyLeftWrist, VNBodyLandmarkKeyNeck, VNBodyLandmarkKeyNose, VNBodyLandmarkKeyRightAnkle, VNBodyLandmarkKeyRightEar,
    VNBodyLandmarkKeyRightElbow, VNBodyLandmarkKeyRightEye, VNBodyLandmarkKeyRightHip, VNBodyLandmarkKeyRightKnee,
    VNBodyLandmarkKeyRightShoulder, VNBodyLandmarkKeyRightWrist, VNBodyLandmarkKeyRoot;
FOUNDATION_EXPORT VNRecognizedPointGroupKey const VNBodyLandmarkRegionKeyFace, VNBodyLandmarkRegionKeyLeftArm,
    VNBodyLandmarkRegionKeyLeftLeg, VNBodyLandmarkRegionKeyRightArm, VNBodyLandmarkRegionKeyRightLeg, VNBodyLandmarkRegionKeyTorso,
    VNRecognizedPointGroupKeyAll;
FOUNDATION_EXPORT VNAnimalBodyPoseObservationJointName const VNAnimalBodyPoseObservationJointNameLeftBackElbow,
    VNAnimalBodyPoseObservationJointNameLeftBackKnee, VNAnimalBodyPoseObservationJointNameLeftBackPaw,
    VNAnimalBodyPoseObservationJointNameLeftEarBottom, VNAnimalBodyPoseObservationJointNameLeftEarMiddle,
    VNAnimalBodyPoseObservationJointNameLeftEarTop, VNAnimalBodyPoseObservationJointNameLeftEye,
    VNAnimalBodyPoseObservationJointNameLeftFrontElbow, VNAnimalBodyPoseObservationJointNameLeftFrontKnee,
    VNAnimalBodyPoseObservationJointNameLeftFrontPaw, VNAnimalBodyPoseObservationJointNameNeck, VNAnimalBodyPoseObservationJointNameNose,
    VNAnimalBodyPoseObservationJointNameRightBackElbow, VNAnimalBodyPoseObservationJointNameRightBackKnee,
    VNAnimalBodyPoseObservationJointNameRightBackPaw, VNAnimalBodyPoseObservationJointNameRightEarBottom,
    VNAnimalBodyPoseObservationJointNameRightEarMiddle, VNAnimalBodyPoseObservationJointNameRightEarTop,
    VNAnimalBodyPoseObservationJointNameRightEye, VNAnimalBodyPoseObservationJointNameRightFrontElbow,
    VNAnimalBodyPoseObservationJointNameRightFrontKnee, VNAnimalBodyPoseObservationJointNameRightFrontPaw,
    VNAnimalBodyPoseObservationJointNameTailBottom, VNAnimalBodyPoseObservationJointNameTailMiddle,
    VNAnimalBodyPoseObservationJointNameTailTop;
FOUNDATION_EXPORT VNAnimalBodyPoseObservationJointsGroupName const VNAnimalBodyPoseObservationJointsGroupNameAll,
    VNAnimalBodyPoseObservationJointsGroupNameForelegs, VNAnimalBodyPoseObservationJointsGroupNameHead,
    VNAnimalBodyPoseObservationJointsGroupNameHindlegs, VNAnimalBodyPoseObservationJointsGroupNameTail,
    VNAnimalBodyPoseObservationJointsGroupNameTrunk;
FOUNDATION_EXPORT VNHumanBodyPoseObservationJointName const VNHumanBodyPoseObservationJointNameLeftAnkle,
    VNHumanBodyPoseObservationJointNameLeftEar, VNHumanBodyPoseObservationJointNameLeftElbow, VNHumanBodyPoseObservationJointNameLeftEye,
    VNHumanBodyPoseObservationJointNameLeftHip, VNHumanBodyPoseObservationJointNameLeftKnee,
    VNHumanBodyPoseObservationJointNameLeftShoulder, VNHumanBodyPoseObservationJointNameLeftWrist, VNHumanBodyPoseObservationJointNameNeck,
    VNHumanBodyPoseObservationJointNameNose, VNHumanBodyPoseObservationJointNameRightAnkle, VNHumanBodyPoseObservationJointNameRightEar,
    VNHumanBodyPoseObservationJointNameRightElbow, VNHumanBodyPoseObservationJointNameRightEye,
    VNHumanBodyPoseObservationJointNameRightHip, VNHumanBodyPoseObservationJointNameRightKnee,
    VNHumanBodyPoseObservationJointNameRightShoulder, VNHumanBodyPoseObservationJointNameRightWrist,
    VNHumanBodyPoseObservationJointNameRoot;
FOUNDATION_EXPORT VNHumanBodyPose3DObservationJointName const VNHumanBodyPose3DObservationJointNameTopHead, VNHumanBodyPose3DObservationJointNameCenterHead,
    VNHumanBodyPose3DObservationJointNameCenterShoulder, VNHumanBodyPose3DObservationJointNameLeftShoulder, VNHumanBodyPose3DObservationJointNameRightShoulder,
    VNHumanBodyPose3DObservationJointNameLeftElbow, VNHumanBodyPose3DObservationJointNameRightElbow, VNHumanBodyPose3DObservationJointNameLeftWrist,
    VNHumanBodyPose3DObservationJointNameRightWrist, VNHumanBodyPose3DObservationJointNameLeftHip, VNHumanBodyPose3DObservationJointNameRightHip,
    VNHumanBodyPose3DObservationJointNameLeftKnee, VNHumanBodyPose3DObservationJointNameRightKnee, VNHumanBodyPose3DObservationJointNameLeftAnkle,
    VNHumanBodyPose3DObservationJointNameRightAnkle, VNHumanBodyPose3DObservationJointNameRoot, VNHumanBodyPose3DObservationJointNameSpine;
FOUNDATION_EXPORT VNHumanBodyPose3DObservationJointsGroupName const VNHumanBodyPose3DObservationJointsGroupNameAll,
    VNHumanBodyPose3DObservationJointsGroupNameHead, VNHumanBodyPose3DObservationJointsGroupNameLeftArm, VNHumanBodyPose3DObservationJointsGroupNameLeftLeg,
    VNHumanBodyPose3DObservationJointsGroupNameRightArm, VNHumanBodyPose3DObservationJointsGroupNameRightLeg, VNHumanBodyPose3DObservationJointsGroupNameTorso;
FOUNDATION_EXPORT VNHumanBodyPoseObservationJointsGroupName const VNHumanBodyPoseObservationJointsGroupNameAll,
    VNHumanBodyPoseObservationJointsGroupNameFace, VNHumanBodyPoseObservationJointsGroupNameLeftArm,
    VNHumanBodyPoseObservationJointsGroupNameLeftLeg, VNHumanBodyPoseObservationJointsGroupNameRightArm,
    VNHumanBodyPoseObservationJointsGroupNameRightLeg, VNHumanBodyPoseObservationJointsGroupNameTorso;
FOUNDATION_EXPORT VNHumanHandPoseObservationJointName const VNHumanHandPoseObservationJointNameIndexDIP,
    VNHumanHandPoseObservationJointNameIndexMCP, VNHumanHandPoseObservationJointNameIndexPIP, VNHumanHandPoseObservationJointNameIndexTip,
    VNHumanHandPoseObservationJointNameLittleDIP, VNHumanHandPoseObservationJointNameLittleMCP,
    VNHumanHandPoseObservationJointNameLittlePIP, VNHumanHandPoseObservationJointNameLittleTip,
    VNHumanHandPoseObservationJointNameMiddleDIP, VNHumanHandPoseObservationJointNameMiddleMCP,
    VNHumanHandPoseObservationJointNameMiddlePIP, VNHumanHandPoseObservationJointNameMiddleTip, VNHumanHandPoseObservationJointNameRingDIP,
    VNHumanHandPoseObservationJointNameRingMCP, VNHumanHandPoseObservationJointNameRingPIP, VNHumanHandPoseObservationJointNameRingTip,
    VNHumanHandPoseObservationJointNameThumbCMC, VNHumanHandPoseObservationJointNameThumbIP, VNHumanHandPoseObservationJointNameThumbMP,
    VNHumanHandPoseObservationJointNameThumbTip, VNHumanHandPoseObservationJointNameWrist;
FOUNDATION_EXPORT VNHumanHandPoseObservationJointsGroupName const VNHumanHandPoseObservationJointsGroupNameAll,
    VNHumanHandPoseObservationJointsGroupNameIndexFinger, VNHumanHandPoseObservationJointsGroupNameLittleFinger,
    VNHumanHandPoseObservationJointsGroupNameMiddleFinger, VNHumanHandPoseObservationJointsGroupNameRingFinger,
    VNHumanHandPoseObservationJointsGroupNameThumb;

// The versions of each request.
static const NSUInteger VNCalculateImageAestheticsScoresRequestRevision1 = 1, VNClassifyImageRequestRevision1 = 1,
    VNClassifyImageRequestRevision2 = 2, VNDetectAnimalBodyPoseRequestRevision1 = 1, VNDetectBarcodesRequestRevision1 = 1,
    VNDetectBarcodesRequestRevision2 = 2, VNDetectBarcodesRequestRevision3 = 3, VNDetectBarcodesRequestRevision4 = 4,
    VNDetectContourRequestRevision1 = 1, VNDetectDocumentSegmentationRequestRevision1 = 1, VNDetectFaceCaptureQualityRequestRevision1 = 1,
    VNDetectFaceCaptureQualityRequestRevision2 = 2, VNDetectFaceCaptureQualityRequestRevision3 = 3,
    VNDetectFaceLandmarksRequestRevision1 = 1, VNDetectFaceLandmarksRequestRevision2 = 2, VNDetectFaceLandmarksRequestRevision3 = 3,
    VNDetectFaceRectanglesRequestRevision1 = 1, VNDetectFaceRectanglesRequestRevision2 = 2, VNDetectFaceRectanglesRequestRevision3 = 3,
    VNDetectHorizonRequestRevision1 = 1, VNDetectHumanBodyPoseRequestRevision1 = 1, VNDetectHumanHandPoseRequestRevision1 = 1,
    VNDetectHumanRectanglesRequestRevision1 = 1, VNDetectHumanRectanglesRequestRevision2 = 2, VNDetectRectanglesRequestRevision1 = 1,
    VNDetectTextRectanglesRequestRevision1 = 1, VNDetectTrajectoriesRequestRevision1 = 1,
    VNGenerateAttentionBasedSaliencyImageRequestRevision1 = 1, VNGenerateAttentionBasedSaliencyImageRequestRevision2 = 2,
    VNGenerateForegroundInstanceMaskRequestRevision1 = 1, VNGenerateImageFeaturePrintRequestRevision1 = 1,
    VNGenerateImageFeaturePrintRequestRevision2 = 2, VNGenerateObjectnessBasedSaliencyImageRequestRevision1 = 1,
    VNGenerateObjectnessBasedSaliencyImageRequestRevision2 = 2, VNGenerateOpticalFlowRequestRevision1 = 1,
    VNGenerateOpticalFlowRequestRevision2 = 2, VNGeneratePersonInstanceMaskRequestRevision1 = 1,
    VNGeneratePersonSegmentationRequestRevision1 = 1, VNHomographicImageRegistrationRequestRevision1 = 1,
    VNRecognizeAnimalsRequestRevision1 = 1, VNRecognizeAnimalsRequestRevision2 = 2, VNRecognizeTextRequestRevision1 = 1,
    VNRecognizeTextRequestRevision2 = 2, VNRecognizeTextRequestRevision3 = 3, VNTrackHomographicImageRegistrationRequestRevision1 = 1,
    VNTrackObjectRequestRevision1 = 1, VNTrackObjectRequestRevision2 = 2, VNTrackOpticalFlowRequestRevision1 = 1,
    VNTrackRectangleRequestRevision1 = 1, VNTrackTranslationalImageRegistrationRequestRevision1 = 1,
    VNTranslationalImageRegistrationRequestRevision1 = 1;

// Between coordinates from 0 to 1 with the origin at the lower left, and pixels.
FOUNDATION_EXPORT const CGRect VNNormalizedIdentityRect;
FOUNDATION_EXPORT bool VNNormalizedRectIsIdentityRect(CGRect normalizedRect);
FOUNDATION_EXPORT CGPoint VNImagePointForNormalizedPoint(CGPoint normalizedPoint, size_t imageWidth, size_t imageHeight);
FOUNDATION_EXPORT CGPoint VNImagePointForNormalizedPointUsingRegionOfInterest(CGPoint normalizedPoint, size_t imageWidth, size_t imageHeight, CGRect roi);
FOUNDATION_EXPORT CGPoint VNNormalizedPointForImagePoint(CGPoint imagePoint, size_t imageWidth, size_t imageHeight);
FOUNDATION_EXPORT CGPoint VNNormalizedPointForImagePointUsingRegionOfInterest(CGPoint imagePoint, size_t imageWidth, size_t imageHeight, CGRect roi);
FOUNDATION_EXPORT CGRect VNImageRectForNormalizedRect(CGRect normalizedRect, size_t imageWidth, size_t imageHeight);
FOUNDATION_EXPORT CGRect VNImageRectForNormalizedRectUsingRegionOfInterest(CGRect normalizedRect, size_t imageWidth, size_t imageHeight, CGRect roi);
FOUNDATION_EXPORT CGRect VNNormalizedRectForImageRect(CGRect imageRect, size_t imageWidth, size_t imageHeight);
FOUNDATION_EXPORT CGRect VNNormalizedRectForImageRectUsingRegionOfInterest(CGRect imageRect, size_t imageWidth, size_t imageHeight, CGRect roi);
FOUNDATION_EXPORT NSUInteger VNElementTypeSize(VNElementType elementType);

@protocol VNRequestRevisionProviding
@property (nonatomic, assign, readonly) NSUInteger requestRevision;
@end
@class VNCoreMLModel, VNHumanBodyPose3DObservation, VNObservation, VNRecognizedPointsObservation, VNAnimalBodyPoseObservation, VNDetectedObjectObservation, VNRectangleObservation, VNBarcodeObservation, VNRequest, VNImageBasedRequest, VNCalculateImageAestheticsScoresRequest, VNCircle, VNClassificationObservation, VNClassifyImageRequest, VNContour, VNContoursObservation, VNDetectAnimalBodyPoseRequest, VNDetectBarcodesRequest, VNDetectContoursRequest, VNDetectDocumentSegmentationRequest, VNDetectFaceCaptureQualityRequest, VNDetectFaceLandmarksRequest, VNDetectFaceRectanglesRequest, VNDetectHorizonRequest, VNDetectHumanBodyPoseRequest, VNDetectHumanHandPoseRequest, VNDetectHumanRectanglesRequest, VNDetectRectanglesRequest, VNDetectTextRectanglesRequest, VNStatefulRequest, VNDetectTrajectoriesRequest, VNPoint, VNDetectedPoint, VNFaceLandmarkRegion, VNFaceLandmarkRegion2D, VNFaceLandmarks, VNFaceLandmarks2D, VNFaceObservation, VNFeaturePrintObservation, VNGenerateAttentionBasedSaliencyImageRequest, VNGenerateForegroundInstanceMaskRequest, VNGenerateImageFeaturePrintRequest, VNGenerateObjectnessBasedSaliencyImageRequest, VNTargetedImageRequest, VNGenerateOpticalFlowRequest, VNGeneratePersonInstanceMaskRequest, VNGeneratePersonSegmentationRequest, VNGeometryUtils, VNImageRegistrationRequest, VNHomographicImageRegistrationRequest, VNHorizonObservation, VNHumanBodyPoseObservation, VNHumanHandPoseObservation, VNHumanObservation, VNImageAestheticsScoresObservation, VNImageAlignmentObservation, VNImageHomographicAlignmentObservation, VNImageRequestHandler, VNImageTranslationAlignmentObservation, VNInstanceMaskObservation, VNPixelBufferObservation, VNRecognizeAnimalsRequest, VNRecognizeTextRequest, VNRecognizedObjectObservation, VNRecognizedPoint, VNRecognizedText, VNRecognizedTextObservation, VNSaliencyImageObservation, VNSequenceRequestHandler, VNTextObservation, VNTrackHomographicImageRegistrationRequest, VNTrackingRequest, VNTrackObjectRequest, VNTrackOpticalFlowRequest, VNTrackRectangleRequest, VNTrackTranslationalImageRegistrationRequest, VNTrajectoryObservation, VNTranslationalImageRegistrationRequest, VNVector;


@interface VNObservation : NSObject <NSCopying, NSSecureCoding, VNRequestRevisionProviding>
@property (nonatomic, assign, readonly) NSUInteger requestRevision;
@property (nonatomic, assign, readonly) VNConfidence confidence;
@property (nonatomic, assign, readonly) CMTimeRange timeRange;
@property (nonatomic, strong, readonly) NSUUID *uuid;
@end

@interface VNRecognizedPointsObservation : VNObservation
@property (copy, readonly) NSArray<VNRecognizedPointGroupKey> *availableGroupKeys;
@property (copy, readonly) NSArray<VNRecognizedPointKey> *availableKeys;
- (nullable VNRecognizedPoint *)recognizedPointForKey:(VNRecognizedPointKey)pointKey error:(NSError **)error NS_SWIFT_NAME(recognizedPoint(forKey:));
- (nullable NSDictionary<VNRecognizedPointKey, VNRecognizedPoint *> *)recognizedPointsForGroupKey:(VNRecognizedPointGroupKey)groupKey error:(NSError **)error NS_SWIFT_NAME(recognizedPoints(forGroupKey:));
@end

@interface VNAnimalBodyPoseObservation : VNRecognizedPointsObservation
@property (copy, readonly) NSArray<VNAnimalBodyPoseObservationJointsGroupName> *availableJointGroupNames;
@property (copy, readonly) NSArray<VNAnimalBodyPoseObservationJointName> *availableJointNames;
- (nullable VNRecognizedPoint *)recognizedPointForJointName:(VNAnimalBodyPoseObservationJointName)jointName error:(NSError **)error NS_SWIFT_NAME(recognizedPoint(_:));
- (nullable NSDictionary<VNAnimalBodyPoseObservationJointName, VNRecognizedPoint *> *)recognizedPointsForJointsGroupName:(VNAnimalBodyPoseObservationJointsGroupName)jointsGroupName error:(NSError **)error NS_SWIFT_NAME(recognizedPoints(_:));
@end

@interface VNDetectedObjectObservation : VNObservation
@property (nonatomic, assign, readonly) CGRect boundingBox;
@property (nonatomic, readonly, nullable) VNPixelBufferObservation *globalSegmentationMask;
+ (instancetype)observationWithBoundingBox:(CGRect)boundingBox NS_SWIFT_NAME(init(boundingBox:));
+ (instancetype)observationWithRequestRevision:(NSUInteger)requestRevision boundingBox:(CGRect)boundingBox NS_SWIFT_NAME(init(requestRevision:boundingBox:));
@end

@interface VNRectangleObservation : VNDetectedObjectObservation
@property (nonatomic, assign, readonly) CGPoint bottomLeft;
@property (nonatomic, assign, readonly) CGPoint bottomRight;
@property (nonatomic, assign, readonly) CGPoint topLeft;
@property (nonatomic, assign, readonly) CGPoint topRight;
+ (instancetype)rectangleObservationWithRequestRevision:(NSUInteger)requestRevision topLeft:(CGPoint)topLeft bottomLeft:(CGPoint)bottomLeft bottomRight:(CGPoint)bottomRight topRight:(CGPoint)topRight NS_SWIFT_NAME(init(requestRevision:topLeft:bottomLeft:bottomRight:topRight:));
+ (instancetype)rectangleObservationWithRequestRevision:(NSUInteger)requestRevision topLeft:(CGPoint)topLeft topRight:(CGPoint)topRight bottomRight:(CGPoint)bottomRight bottomLeft:(CGPoint)bottomLeft NS_SWIFT_NAME(init(requestRevision:topLeft:topRight:bottomRight:bottomLeft:));
@end

@interface VNBarcodeObservation : VNRectangleObservation
@property (nonatomic, strong, readonly, nullable) CIBarcodeDescriptor *barcodeDescriptor;
@property (nonatomic, readonly) BOOL isColorInverted;
@property (nonatomic, readonly) BOOL isGS1DataCarrier;
@property (nonatomic, copy, readonly, nullable) NSData *payloadData;
@property (nonatomic, copy, readonly, nullable) NSString *payloadStringValue;
@property (nonatomic, readonly) VNBarcodeCompositeType supplementalCompositeType;
@property (nonatomic, copy, readonly, nullable) NSData *supplementalPayloadData;
@property (nonatomic, copy, readonly, nullable) NSString *supplementalPayloadString;
@property (nonatomic, copy, readonly) VNBarcodeSymbology symbology;
@end

@interface VNRequest : NSObject <NSCopying>
@property (nonatomic, copy, readonly, nullable) VNRequestCompletionHandler completionHandler;
@property (class, nonatomic, assign, readonly) NSUInteger currentRevision;
@property (class, nonatomic, assign, readonly) NSUInteger defaultRevision;
@property (nonatomic, assign) BOOL preferBackgroundProcessing;
@property (nonatomic, copy, readonly, nullable) NSArray<__kindof VNObservation *> *results;
@property (nonatomic, assign) NSUInteger revision;
@property (class, nonatomic, copy, readonly) NSIndexSet *supportedRevisions;
@property (nonatomic) BOOL usesCPUOnly;
- (void)cancel;
- (instancetype)init;
- (instancetype)initWithCompletionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_DESIGNATED_INITIALIZER;
@end

@interface VNImageBasedRequest : VNRequest
@property (nonatomic, assign) CGRect regionOfInterest;
@end

@interface VNCalculateImageAestheticsScoresRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNImageAestheticsScoresObservation *> *results;
@end

@interface VNCircle : NSObject <NSCopying, NSSecureCoding>
@property (strong, readonly) VNPoint *center;
@property (readonly) double diameter;
@property (readonly) double radius;
@property (class, strong, readonly) VNCircle *zeroCircle NS_SWIFT_NAME(zero);
- (BOOL)containsPoint:(VNPoint *)point NS_SWIFT_NAME(contains(_:));
- (BOOL)containsPoint:(VNPoint *)point inCircumferentialRingOfWidth:(double)ringWidth NS_SWIFT_NAME(contains(_:inCircumferentialRingOfWidth:));
- (instancetype)initWithCenter:(VNPoint *)center diameter:(double)diameter NS_SWIFT_NAME(init(center:diameter:));
- (instancetype)initWithCenter:(VNPoint *)center radius:(double)radius NS_SWIFT_NAME(init(center:radius:));
@end

@interface VNClassificationObservation : VNObservation
@property (nonatomic, assign, readonly) BOOL hasPrecisionRecallCurve;
@property (nonatomic, copy, readonly) NSString *identifier;
- (BOOL)hasMinimumPrecision:(float)minimumPrecision forRecall:(float)recall NS_SWIFT_NAME(hasMinimumPrecision(_:forRecall:));
- (BOOL)hasMinimumRecall:(float)minimumRecall forPrecision:(float)precision NS_SWIFT_NAME(hasMinimumRecall(_:forPrecision:));
@end

@interface VNClassifyImageRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNClassificationObservation *> *results;
+ (nullable NSArray<VNClassificationObservation *> *)knownClassificationsForRevision:(NSUInteger)requestRevision error:(NSError **)error NS_SWIFT_NAME(knownClassifications(forRevision:));
- (nullable NSArray<NSString *> *)supportedIdentifiersAndReturnError:(NSError **)error NS_SWIFT_NAME(supportedIdentifiers());
@end

@interface VNContour : NSObject
@property (readonly) float aspectRatio;
@property (readonly) NSInteger childContourCount;
@property (readonly) NSArray<VNContour *> *childContours;
@property (readonly) NSIndexPath *indexPath;
@property (readonly) CGPathRef normalizedPath;
@property (readonly) NSInteger pointCount;
- (nullable VNContour *)childContourAtIndex:(NSUInteger)childContourIndex error:(NSError **)error NS_SWIFT_NAME(childContour(at:));
- (nullable VNContour *)polygonApproximationWithEpsilon:(float)epsilon error:(NSError **)error NS_SWIFT_NAME(polygonApproximation(epsilon:));
@end

@interface VNContoursObservation : VNObservation
@property (readonly) NSInteger contourCount;
@property (readonly) CGPathRef normalizedPath;
@property (readonly) NSInteger topLevelContourCount;
@property (readonly) NSArray<VNContour *> *topLevelContours;
- (nullable VNContour *)contourAtIndexPath:(NSIndexPath *)indexPath error:(NSError **)error NS_SWIFT_NAME(contour(at:));
- (nullable VNContour *)contourAtIndex:(NSInteger)contourIndex error:(NSError **)error NS_SWIFT_NAME(contour(at:));
@end

@interface VNDetectAnimalBodyPoseRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNAnimalBodyPoseObservation *> *results;
@end

@interface VNDetectBarcodesRequest : VNImageBasedRequest
@property (nonatomic) BOOL coalesceCompositeSymbologies;
@property (copy, readonly, nullable) NSArray<VNBarcodeObservation *> *results;
@property (class, nonatomic, copy, readonly) NSArray<VNBarcodeSymbology> *supportedSymbologies;
@property (nonatomic, copy) NSArray<VNBarcodeSymbology> *symbologies;
- (nullable NSArray<VNBarcodeSymbology> *)supportedSymbologiesAndReturnError:(NSError **)error NS_SWIFT_NAME(supportedSymbologies());
@end

@interface VNDetectContoursRequest : VNImageBasedRequest
@property (nonatomic) float contrastAdjustment;
@property (nonatomic, strong, nullable) NSNumber *contrastPivot;
@property (nonatomic) BOOL detectDarkOnLight;
@property (nonatomic) BOOL detectsDarkOnLight;
@property (nonatomic) NSUInteger maximumImageDimension;
@property (copy, readonly, nullable) NSArray<VNContoursObservation *> *results;
@end

@interface VNDetectDocumentSegmentationRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNRectangleObservation *> *results;
@end

@interface VNDetectFaceCaptureQualityRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNFaceObservation *> *results;
@end

@interface VNDetectFaceLandmarksRequest : VNImageBasedRequest
@property (assign) VNRequestFaceLandmarksConstellation constellation;
@property (copy, readonly, nullable) NSArray<VNFaceObservation *> *results;
+ (BOOL)revision:(NSUInteger)requestRevision supportsConstellation:(VNRequestFaceLandmarksConstellation)constellation NS_SWIFT_NAME(revision(_:supportsConstellation:));
@end

@interface VNDetectFaceRectanglesRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNFaceObservation *> *results;
@end

@interface VNDetectHorizonRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNHorizonObservation *> *results;
@end

@interface VNDetectHumanBodyPoseRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNHumanBodyPoseObservation *> *results;
+ (nullable NSArray<VNHumanBodyPoseObservationJointName> *)supportedJointNamesForRevision:(NSUInteger)revision error:(NSError **)error NS_SWIFT_NAME(supportedJointNames(forRevision:));
+ (nullable NSArray<VNHumanBodyPoseObservationJointsGroupName> *)supportedJointsGroupNamesForRevision:(NSUInteger)revision error:(NSError **)error NS_SWIFT_NAME(supportedJointsGroupNames(forRevision:));
@end

@interface VNDetectHumanHandPoseRequest : VNImageBasedRequest
@property (assign) NSUInteger maximumHandCount;
@property (copy, readonly, nullable) NSArray<VNHumanHandPoseObservation *> *results;
+ (nullable NSArray<VNHumanHandPoseObservationJointName> *)supportedJointNamesForRevision:(NSUInteger)revision error:(NSError **)error NS_SWIFT_NAME(supportedJointNames(forRevision:));
+ (nullable NSArray<VNHumanHandPoseObservationJointsGroupName> *)supportedJointsGroupNamesForRevision:(NSUInteger)revision error:(NSError **)error NS_SWIFT_NAME(supportedJointsGroupNames(forRevision:));
@end

@interface VNDetectHumanRectanglesRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNHumanObservation *> *results;
@property (nonatomic) BOOL upperBodyOnly;
@end

@interface VNDetectRectanglesRequest : VNImageBasedRequest
@property (nonatomic, assign) VNAspectRatio maximumAspectRatio;
@property (nonatomic, assign) NSUInteger maximumObservations;
@property (nonatomic, assign) VNAspectRatio minimumAspectRatio;
@property (nonatomic, assign) VNConfidence minimumConfidence;
@property (nonatomic, assign) float minimumSize;
@property (nonatomic, assign) VNDegrees quadratureTolerance;
@property (copy, readonly, nullable) NSArray<VNRectangleObservation *> *results;
@end

@interface VNDetectTextRectanglesRequest : VNImageBasedRequest
@property (nonatomic, assign) BOOL reportCharacterBoxes;
@property (copy, readonly, nullable) NSArray<VNTextObservation *> *results;
@end

@interface VNStatefulRequest : VNImageBasedRequest
@property (readonly) CMTime frameAnalysisSpacing;
@property (readonly) NSInteger minimumLatencyFrameCount;
- (instancetype)initWithFrameAnalysisSpacing:(CMTime)frameAnalysisSpacing completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(frameAnalysisSpacing:completionHandler:));
@end

@interface VNDetectHumanBodyPose3DRequest : VNStatefulRequest
- (instancetype)init;
- (instancetype)initWithCompletionHandler:(nullable VNRequestCompletionHandler)completionHandler;
@property (copy, readonly, nullable) NSArray<VNHumanBodyPose3DObservation *> *results;
+ (nullable NSArray<VNHumanBodyPose3DObservationJointName> *)supportedJointNamesForRevision:(NSUInteger)revision error:(NSError **)error NS_SWIFT_NAME(supportedJointNames(forRevision:));
+ (nullable NSArray<VNHumanBodyPose3DObservationJointsGroupName> *)supportedJointsGroupNamesForRevision:(NSUInteger)revision error:(NSError **)error NS_SWIFT_NAME(supportedJointsGroupNames(forRevision:));
@end

@interface VNDetectTrajectoriesRequest : VNStatefulRequest
@property (nonatomic, assign) float maximumObjectSize;
@property (nonatomic, assign) float minimumObjectSize;
@property (nonatomic, assign) float objectMaximumNormalizedRadius;
@property (nonatomic, assign) float objectMinimumNormalizedRadius;
@property (copy, readonly, nullable) NSArray<VNTrajectoryObservation *> *results;
@property (nonatomic, assign) CMTime targetFrameTime;
@property (readonly) NSInteger trajectoryLength;
- (instancetype)initWithFrameAnalysisSpacing:(CMTime)frameAnalysisSpacing trajectoryLength:(NSInteger)trajectoryLength completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(frameAnalysisSpacing:trajectoryLength:completionHandler:));
@end

@interface VNPoint : NSObject <NSCopying, NSSecureCoding>
@property (readonly) CGPoint location;
@property (readonly) double x;
@property (readonly) double y;
@property (class, strong, readonly) VNPoint *zeroPoint NS_SWIFT_NAME(zero);
+ (VNPoint *)pointByApplyingVector:(VNVector *)vector toPoint:(VNPoint *)point NS_SWIFT_NAME(apply(_:to:));
- (double)distanceToPoint:(VNPoint *)point NS_SWIFT_NAME(distance(_:));
+ (double)distanceBetweenPoint:(VNPoint *)point1 point:(VNPoint *)point2 NS_SWIFT_NAME(distance(_:_:));
- (instancetype)initWithLocation:(CGPoint)location NS_SWIFT_NAME(init(location:));
- (instancetype)initWithX:(double)x y:(double)y NS_SWIFT_NAME(init(x:y:));
@end

@interface VNDetectedPoint : VNPoint
@property (readonly) VNConfidence confidence;
@end

@interface VNFaceLandmarkRegion : NSObject
@property (readonly) NSUInteger pointCount;
@end

@interface VNFaceLandmarkRegion2D : VNFaceLandmarkRegion
@property (readonly, assign) const CGPoint *normalizedPoints NS_REFINED_FOR_SWIFT NS_RETURNS_INNER_POINTER;
- (const CGPoint *)pointsInImageOfSize:(CGSize)imageSize NS_RETURNS_INNER_POINTER NS_SWIFT_NAME(__pointsInImage(imageSize:));
@property (readonly, nullable) NSArray<NSNumber *> *precisionEstimatesPerPoint NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) VNPointsClassification pointsClassification;
@end

@interface VNFaceLandmarks : NSObject
@property (readonly) VNConfidence confidence;
@end

@interface VNFaceLandmarks2D : VNFaceLandmarks
@property (readonly, nullable) VNFaceLandmarkRegion2D *allPoints;
@property (readonly, nullable) VNFaceLandmarkRegion2D *faceContour;
@property (readonly, nullable) VNFaceLandmarkRegion2D *innerLips;
@property (readonly, nullable) VNFaceLandmarkRegion2D *leftEye;
@property (readonly, nullable) VNFaceLandmarkRegion2D *leftEyebrow;
@property (readonly, nullable) VNFaceLandmarkRegion2D *leftPupil;
@property (readonly, nullable) VNFaceLandmarkRegion2D *medianLine;
@property (readonly, nullable) VNFaceLandmarkRegion2D *nose;
@property (readonly, nullable) VNFaceLandmarkRegion2D *noseCrest;
@property (readonly, nullable) VNFaceLandmarkRegion2D *outerLips;
@property (readonly, nullable) VNFaceLandmarkRegion2D *rightEye;
@property (readonly, nullable) VNFaceLandmarkRegion2D *rightEyebrow;
@property (readonly, nullable) VNFaceLandmarkRegion2D *rightPupil;
@end

@interface VNFaceObservation : VNDetectedObjectObservation
@property (nonatomic, strong, readonly, nullable) VNFaceLandmarks2D *landmarks;
@property (nonatomic, strong, readonly, nullable) NSNumber *faceCaptureQuality NS_REFINED_FOR_SWIFT;
@property (nonatomic, strong, readonly, nullable) NSNumber *pitch;
@property (nonatomic, strong, readonly, nullable) NSNumber *roll;
@property (nonatomic, strong, readonly, nullable) NSNumber *yaw;
+ (instancetype)faceObservationWithRequestRevision:(NSUInteger)requestRevision boundingBox:(CGRect)boundingBox roll:(nullable NSNumber *)roll yaw:(nullable NSNumber *)yaw NS_SWIFT_NAME(init(requestRevision:boundingBox:roll:yaw:));
+ (instancetype)faceObservationWithRequestRevision:(NSUInteger)requestRevision boundingBox:(CGRect)boundingBox roll:(nullable NSNumber *)roll yaw:(nullable NSNumber *)yaw pitch:(nullable NSNumber *)pitch NS_SWIFT_NAME(init(requestRevision:boundingBox:roll:yaw:pitch:));
@end

@interface VNFeaturePrintObservation : VNObservation
@property (atomic, strong, readonly) NSData *data;
@property (atomic, assign, readonly) NSUInteger elementCount;
@property (atomic, assign, readonly) VNElementType elementType;
- (BOOL)computeDistance:(float *)outDistance toFeaturePrintObservation:(VNFeaturePrintObservation *)featurePrint error:(NSError **)error NS_SWIFT_NAME(computeDistance(_:to:));
@end

@interface VNGenerateAttentionBasedSaliencyImageRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNSaliencyImageObservation *> *results;
@end

@interface VNGenerateForegroundInstanceMaskRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNInstanceMaskObservation *> *results;
@end

@interface VNGenerateImageFeaturePrintRequest : VNImageBasedRequest
@property (nonatomic, assign) VNImageCropAndScaleOption imageCropAndScaleOption;
@property (copy, readonly, nullable) NSArray<VNFeaturePrintObservation *> *results;
@end

@interface VNGenerateObjectnessBasedSaliencyImageRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNSaliencyImageObservation *> *results;
@end

@interface VNTargetedImageRequest : VNImageBasedRequest
- (instancetype)initWithTargetedCGImage:(CGImageRef)cgImage options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedCGImage:options:completionHandler:));
- (instancetype)initWithTargetedCGImage:(CGImageRef)cgImage orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedCGImage:orientation:options:completionHandler:));
- (instancetype)initWithTargetedCIImage:(CIImage *)ciImage options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedCIImage:options:completionHandler:));
- (instancetype)initWithTargetedCIImage:(CIImage *)ciImage orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedCIImage:orientation:options:completionHandler:));
- (instancetype)initWithTargetedCMSampleBuffer:(CMSampleBufferRef)sampleBuffer options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedCMSampleBuffer:options:completionHandler:));
- (instancetype)initWithTargetedCMSampleBuffer:(CMSampleBufferRef)sampleBuffer orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedCMSampleBuffer:orientation:options:completionHandler:));
- (instancetype)initWithTargetedCVPixelBuffer:(CVPixelBufferRef)pixelBuffer options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedCVPixelBuffer:options:completionHandler:));
- (instancetype)initWithTargetedCVPixelBuffer:(CVPixelBufferRef)pixelBuffer orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedCVPixelBuffer:orientation:options:completionHandler:));
- (instancetype)initWithTargetedImageData:(NSData *)imageData options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedImageData:options:completionHandler:));
- (instancetype)initWithTargetedImageData:(NSData *)imageData orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedImageData:orientation:options:completionHandler:));
- (instancetype)initWithTargetedImageURL:(NSURL *)imageURL options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedImageURL:options:completionHandler:));
- (instancetype)initWithTargetedImageURL:(NSURL *)imageURL orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(targetedImageURL:orientation:options:completionHandler:));
@end

@interface VNGenerateOpticalFlowRequest : VNTargetedImageRequest
@property (nonatomic, assign) VNGenerateOpticalFlowRequestComputationAccuracy computationAccuracy;
@property (nonatomic, assign) BOOL keepNetworkOutput;
@property (nonatomic, assign) OSType outputPixelFormat;
@property (copy, readonly, nullable) NSArray<VNPixelBufferObservation *> *results;
@end

@interface VNGeneratePersonInstanceMaskRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNInstanceMaskObservation *> *results;
@end

@interface VNGeneratePersonSegmentationRequest : VNStatefulRequest
@property (nonatomic) OSType outputPixelFormat;
@property (nonatomic, assign) VNGeneratePersonSegmentationRequestQualityLevel qualityLevel;
@property (copy, readonly, nullable) NSArray<VNPixelBufferObservation *> *results;
- (nullable NSArray<NSNumber *> *)supportedOutputPixelFormatsAndReturnError:(NSError **)error NS_SWIFT_NAME(supportedOutputPixelFormats());
@end

@interface VNGeometryUtils : NSObject
+ (nullable VNCircle *)boundingCircleForContour:(VNContour *)contour error:(NSError **)error NS_SWIFT_NAME(boundingCircle(for:));
+ (nullable VNCircle *)boundingCircleForPoints:(NSArray<VNPoint *> *)points error:(NSError **)error NS_SWIFT_NAME(boundingCircle(for:));
+ (BOOL)calculateArea:(double *)area forContour:(VNContour *)contour orientedArea:(BOOL)orientedArea error:(NSError **)error NS_SWIFT_NAME(calculateArea(_:for:orientedArea:));
+ (BOOL)calculatePerimeter:(double *)perimeter forContour:(VNContour *)contour error:(NSError **)error NS_SWIFT_NAME(calculatePerimeter(_:for:));
@end

@interface VNImageRegistrationRequest : VNTargetedImageRequest
@end

@interface VNHomographicImageRegistrationRequest : VNImageRegistrationRequest
@property (copy, readonly, nullable) NSArray<VNImageHomographicAlignmentObservation *> *results;
@end

@interface VNHorizonObservation : VNObservation
@property (nonatomic, assign, readonly) CGFloat angle;
@property (nonatomic, assign, readonly) CGAffineTransform transform;
- (CGAffineTransform)transformForImageWidth:(size_t)width height:(size_t)height NS_SWIFT_NAME(transform(forImageWidth:height:));
@end

@interface VNHumanBodyPoseObservation : VNRecognizedPointsObservation
@property (copy, readonly) NSArray<VNHumanBodyPoseObservationJointName> *availableJointNames;
@property (copy, readonly) NSArray<VNHumanBodyPoseObservationJointsGroupName> *availableJointsGroupNames;
- (nullable VNRecognizedPoint *)recognizedPointForJointName:(VNHumanBodyPoseObservationJointName)jointName error:(NSError **)error NS_SWIFT_NAME(recognizedPoint(_:));
- (nullable NSDictionary<VNHumanBodyPoseObservationJointName, VNRecognizedPoint *> *)recognizedPointsForJointsGroupName:(VNHumanBodyPoseObservationJointsGroupName)jointsGroupName error:(NSError **)error NS_SWIFT_NAME(recognizedPoints(_:));
@end

@interface VNHumanHandPoseObservation : VNRecognizedPointsObservation
@property (copy, readonly) NSArray<VNHumanHandPoseObservationJointName> *availableJointNames;
@property (copy, readonly) NSArray<VNHumanHandPoseObservationJointsGroupName> *availableJointsGroupNames;
@property (readonly) VNChirality chirality;
- (nullable VNRecognizedPoint *)recognizedPointForJointName:(VNHumanHandPoseObservationJointName)jointName error:(NSError **)error NS_SWIFT_NAME(recognizedPoint(_:));
- (nullable NSDictionary<VNHumanHandPoseObservationJointName, VNRecognizedPoint *> *)recognizedPointsForJointsGroupName:(VNHumanHandPoseObservationJointsGroupName)jointsGroupName error:(NSError **)error NS_SWIFT_NAME(recognizedPoints(_:));
@end

@interface VNHumanObservation : VNDetectedObjectObservation
@property (nonatomic, readonly) BOOL upperBodyOnly;
@end

@interface VNImageAestheticsScoresObservation : VNObservation
@property (nonatomic, assign, readonly) BOOL isUtility;
@property (nonatomic, assign, readonly) float overallScore;
@end

@interface VNImageAlignmentObservation : VNObservation
@end

@interface VNImageHomographicAlignmentObservation : VNImageAlignmentObservation
@end

@interface VNImageRequestHandler : NSObject
- (instancetype)initWithCGImage:(CGImageRef)image options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(cgImage:options:));
- (instancetype)initWithCGImage:(CGImageRef)image orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(cgImage:orientation:options:));
- (instancetype)initWithCIImage:(CIImage *)image options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(ciImage:options:));
- (instancetype)initWithCIImage:(CIImage *)image orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(ciImage:orientation:options:));
- (instancetype)initWithCMSampleBuffer:(CMSampleBufferRef)sampleBuffer options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(cmSampleBuffer:options:));
- (instancetype)initWithCMSampleBuffer:(CMSampleBufferRef)sampleBuffer orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(cmSampleBuffer:orientation:options:));
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)pixelBuffer options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(cvPixelBuffer:options:));
- (instancetype)initWithCVPixelBuffer:(CVPixelBufferRef)pixelBuffer orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(cvPixelBuffer:orientation:options:));
- (instancetype)initWithData:(NSData *)imageData options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(data:options:));
- (instancetype)initWithData:(NSData *)imageData orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(data:orientation:options:));
- (instancetype)initWithURL:(NSURL *)imageURL options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(url:options:));
- (instancetype)initWithURL:(NSURL *)imageURL orientation:(CGImagePropertyOrientation)orientation options:(NSDictionary<VNImageOption, id> *)options NS_SWIFT_NAME(init(url:orientation:options:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests error:(NSError **)error NS_SWIFT_NAME(perform(_:));
@end

@interface VNImageTranslationAlignmentObservation : VNImageAlignmentObservation
@property (nonatomic, assign, readonly) CGAffineTransform alignmentTransform;
@end

@interface VNInstanceMaskObservation : VNObservation
@property (copy, readonly) NSIndexSet *allInstances;
@property (nonatomic, readonly) CVPixelBufferRef instanceMask;
- (nullable CVPixelBufferRef)generateMaskForInstances:(NSIndexSet *)instances error:(NSError **)error NS_SWIFT_NAME(generateMask(forInstances:));
- (nullable CVPixelBufferRef)generateMaskedImageOfInstances:(NSIndexSet *)instances fromRequestHandler:(VNImageRequestHandler *)requestHandler croppedToInstancesExtent:(BOOL)cropResult error:(NSError **)error NS_SWIFT_NAME(generateMaskedImage(ofInstances:from:croppedToInstancesExtent:));
- (nullable CVPixelBufferRef)generateScaledMaskForImageForInstances:(NSIndexSet *)instances fromRequestHandler:(VNImageRequestHandler *)requestHandler error:(NSError **)error NS_SWIFT_NAME(generateScaledMaskForImage(forInstances:from:));
@end

@interface VNPixelBufferObservation : VNObservation
@property (nonatomic, copy, readonly, nullable) NSString *featureName;
@property (nonatomic, readonly) CVPixelBufferRef pixelBuffer;
@end

@interface VNRecognizeAnimalsRequest : VNImageBasedRequest
@property (copy, readonly, nullable) NSArray<VNRecognizedObjectObservation *> *results;
+ (nullable NSArray<VNAnimalIdentifier> *)knownAnimalIdentifiersForRevision:(NSUInteger)requestRevision error:(NSError **)error NS_SWIFT_NAME(knownAnimalIdentifiers(forRevision:));
- (nullable NSArray<VNAnimalIdentifier> *)supportedIdentifiersAndReturnError:(NSError **)error NS_SWIFT_NAME(supportedIdentifiers());
@end

@interface VNRecognizeTextRequest : VNImageBasedRequest
@property (nonatomic, assign) BOOL automaticallyDetectsLanguage;
@property (nonatomic, copy) NSArray<NSString *> *customWords;
@property (nonatomic, assign) float minimumTextHeight;
@property (nonatomic, copy) NSArray<NSString *> *recognitionLanguages;
@property (nonatomic, assign) VNRequestTextRecognitionLevel recognitionLevel;
@property (copy, readonly, nullable) NSArray<VNRecognizedTextObservation *> *results;
@property (nonatomic, assign) BOOL usesLanguageCorrection;
- (nullable NSArray<NSString *> *)supportedRecognitionLanguagesAndReturnError:(NSError **)error NS_SWIFT_NAME(supportedRecognitionLanguages());
+ (nullable NSArray<NSString *> *)supportedRecognitionLanguagesForTextRecognitionLevel:(VNRequestTextRecognitionLevel)recognitionLevel revision:(NSUInteger)requestRevision error:(NSError **)error NS_SWIFT_NAME(supportedRecognitionLanguages(for:revision:));
@end

@interface VNRecognizedObjectObservation : VNDetectedObjectObservation
@property (nonatomic, copy, readonly) NSArray<VNClassificationObservation *> *labels;
@end

@interface VNRecognizedPoint : VNDetectedPoint
@property (copy, readonly) VNRecognizedPointKey identifier;
@end

@interface VNRecognizedText : NSObject <NSCopying, NSSecureCoding, VNRequestRevisionProviding>
@property (nonatomic, assign, readonly) NSUInteger requestRevision;
- (nullable VNRectangleObservation *)boundingBoxForRange:(NSRange)range error:(NSError **)error NS_REFINED_FOR_SWIFT;
@property (nonatomic, assign, readonly) VNConfidence confidence;
@property (nonatomic, copy, readonly) NSString *string;
@end

@interface VNRecognizedTextObservation : VNRectangleObservation
- (NSArray<VNRecognizedText *> *)topCandidates:(NSUInteger)maxCandidateCount NS_SWIFT_NAME(topCandidates(_:));
@end

@interface VNSaliencyImageObservation : VNPixelBufferObservation
@property (nonatomic, readonly, nullable) NSArray<VNRectangleObservation *> *salientObjects;
@end

@interface VNSequenceRequestHandler : NSObject
- (instancetype)init;
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onCVPixelBuffer:(CVPixelBufferRef)pixelBuffer error:(NSError **)error NS_SWIFT_NAME(perform(_:on:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onCGImage:(CGImageRef)image error:(NSError **)error NS_SWIFT_NAME(perform(_:on:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onCMSampleBuffer:(CMSampleBufferRef)sampleBuffer error:(NSError **)error NS_SWIFT_NAME(perform(_:on:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onCIImage:(CIImage *)image error:(NSError **)error NS_SWIFT_NAME(perform(_:on:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onCIImage:(CIImage *)image orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error NS_SWIFT_NAME(perform(_:on:orientation:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onCVPixelBuffer:(CVPixelBufferRef)pixelBuffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error NS_SWIFT_NAME(perform(_:on:orientation:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onCGImage:(CGImageRef)image orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error NS_SWIFT_NAME(perform(_:on:orientation:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onCMSampleBuffer:(CMSampleBufferRef)sampleBuffer orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error NS_SWIFT_NAME(perform(_:on:orientation:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onImageData:(NSData *)imageData error:(NSError **)error NS_SWIFT_NAME(perform(_:onImageData:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onImageData:(NSData *)imageData orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error NS_SWIFT_NAME(perform(_:onImageData:orientation:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onImageURL:(NSURL *)imageURL error:(NSError **)error NS_SWIFT_NAME(perform(_:onImageURL:));
- (BOOL)performRequests:(NSArray<VNRequest *> *)requests onImageURL:(NSURL *)imageURL orientation:(CGImagePropertyOrientation)orientation error:(NSError **)error NS_SWIFT_NAME(perform(_:onImageURL:orientation:));
@end

@interface VNTextObservation : VNRectangleObservation
@property (nonatomic, copy, readonly, nullable) NSArray<VNRectangleObservation *> *characterBoxes;
@end

@interface VNTrackHomographicImageRegistrationRequest : VNStatefulRequest
@property (copy, readonly, nullable) NSArray<VNImageHomographicAlignmentObservation *> *results;
@end

@interface VNTrackingRequest : VNImageBasedRequest
@property (nonatomic, strong) VNDetectedObjectObservation *inputObservation;
@property (nonatomic, assign, getter=isLastFrame) BOOL lastFrame NS_SWIFT_NAME(isLastFrame);
@property (nonatomic, assign) VNRequestTrackingLevel trackingLevel;
- (NSUInteger)supportedNumberOfTrackersAndReturnError:(NSError **)error;
@end

@interface VNTrackObjectRequest : VNTrackingRequest
- (instancetype)initWithDetectedObjectObservation:(VNDetectedObjectObservation *)observation NS_SWIFT_NAME(init(detectedObjectObservation:));
- (instancetype)initWithDetectedObjectObservation:(VNDetectedObjectObservation *)observation completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(detectedObjectObservation:completionHandler:));
@end

@interface VNTrackOpticalFlowRequest : VNStatefulRequest
@property (nonatomic, assign) VNTrackOpticalFlowRequestComputationAccuracy computationAccuracy;
@property (nonatomic, assign) BOOL keepNetworkOutput;
@property (nonatomic, assign) OSType outputPixelFormat;
@property (copy, readonly, nullable) NSArray<VNPixelBufferObservation *> *results;
@end

@interface VNTrackRectangleRequest : VNTrackingRequest
- (instancetype)initWithRectangleObservation:(VNRectangleObservation *)observation NS_SWIFT_NAME(init(rectangleObservation:));
- (instancetype)initWithRectangleObservation:(VNRectangleObservation *)observation completionHandler:(nullable VNRequestCompletionHandler)completionHandler NS_SWIFT_NAME(init(rectangleObservation:completionHandler:));
@end

@interface VNTrackTranslationalImageRegistrationRequest : VNStatefulRequest
@property (copy, readonly, nullable) NSArray<VNImageTranslationAlignmentObservation *> *results;
@end

// ---- A film, some of its frames given to requests ----
@interface VNVideoProcessorCadence : NSObject <NSCopying>
@end
@interface VNVideoProcessorFrameRateCadence : VNVideoProcessorCadence
- (instancetype)initWithFrameRate:(NSInteger)frameRate;
@property (readonly) NSInteger frameRate;
@end
@interface VNVideoProcessorTimeIntervalCadence : VNVideoProcessorCadence
- (instancetype)initWithTimeInterval:(CFTimeInterval)timeInterval;
@property (readonly) CFTimeInterval timeInterval;
@end
@interface VNVideoProcessorRequestProcessingOptions : NSObject <NSCopying>
@property (copy, nullable) VNVideoProcessorCadence *cadence;  // nil: every frame
@end
@interface VNVideoProcessor : NSObject
- (instancetype)initWithURL:(NSURL *)videoURL;
- (BOOL)addRequest:(VNRequest *)request processingOptions:(VNVideoProcessorRequestProcessingOptions *)options error:(NSError **)error;
- (BOOL)removeRequest:(VNRequest *)request error:(NSError **)error;
- (BOOL)analyzeTimeRange:(CMTimeRange)timeRange error:(NSError **)error NS_SWIFT_NAME(analyze(_:));
- (void)cancel;
@end

@interface VNTrajectoryObservation : VNObservation
@property (nonatomic, copy, readonly) NSArray<VNPoint *> *detectedPoints;
@property (nonatomic, assign, readonly) CGFloat movingAverageRadius;
@property (nonatomic, copy, readonly) NSArray<VNPoint *> *projectedPoints;
@end

@interface VNTranslationalImageRegistrationRequest : VNImageRegistrationRequest
@property (copy, readonly, nullable) NSArray<VNImageTranslationAlignmentObservation *> *results;
@end

@interface VNVector : NSObject <NSCopying, NSSecureCoding>
@property (readonly) double length;
@property (readonly) double r;
@property (readonly) double squaredLength;
@property (readonly) double theta;
@property (readonly) double x;
@property (readonly) double y;
@property (class, strong, readonly) VNVector *zeroVector NS_SWIFT_NAME(zero);
+ (double)dotProductOfVector:(VNVector *)v1 vector:(VNVector *)v2 NS_SWIFT_NAME(dotProduct(of:vector:));
+ (VNVector *)vectorByAddingVector:(VNVector *)v1 toVector:(VNVector *)v2 NS_SWIFT_NAME(init(byAdding:to:));
+ (VNVector *)vectorByMultiplyingVector:(VNVector *)vector byScalar:(double)scalar NS_SWIFT_NAME(init(byMultiplying:byScalar:));
+ (VNVector *)vectorBySubtractingVector:(VNVector *)v1 fromVector:(VNVector *)v2 NS_SWIFT_NAME(init(bySubtracting:from:));
- (instancetype)initWithR:(double)r theta:(double)theta NS_SWIFT_NAME(init(r:theta:));
- (instancetype)initWithVectorHead:(VNPoint *)head tail:(VNPoint *)tail NS_SWIFT_NAME(init(vectorHead:tail:));
- (instancetype)initWithXComponent:(double)x yComponent:(double)y NS_SWIFT_NAME(init(xComponent:yComponent:));
+ (VNVector *)unitVectorForVector:(VNVector *)vector NS_SWIFT_NAME(unitVector(for:));
@end
// ---- Points in space, in metres ----
@interface VNPoint3D : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithPosition:(simd_float4x4)position;
@property (readonly) simd_float4x4 position;
@end
@interface VNRecognizedPoint3D : VNPoint3D
@property (copy, readonly) VNRecognizedPointKey identifier;
@end
@interface VNHumanBodyRecognizedPoint3D : VNRecognizedPoint3D
@property (readonly) simd_float4x4 localPosition;
@property (readonly) VNHumanBodyPose3DObservationJointName parentJoint;
@end
@interface VNRecognizedPoints3DObservation : VNObservation
@property (copy, readonly) NSArray<VNRecognizedPointKey> *availableKeys;
@property (copy, readonly) NSArray<VNRecognizedPointGroupKey> *availableGroupKeys;
- (nullable VNRecognizedPoint3D *)recognizedPointForKey:(VNRecognizedPointKey)pointKey error:(NSError **)error NS_SWIFT_NAME(recognizedPoint(forKey:));
- (nullable NSDictionary<VNRecognizedPointKey, VNRecognizedPoint3D *> *)recognizedPointsForGroupKey:(VNRecognizedPointGroupKey)groupKey error:(NSError **)error NS_SWIFT_NAME(recognizedPoints(forGroupKey:));
@end
typedef NS_ENUM(NSInteger, VNHumanBodyPose3DObservationHeightEstimation) {
  VNHumanBodyPose3DObservationHeightEstimationReference, VNHumanBodyPose3DObservationHeightEstimationMeasured,
} NS_SWIFT_NAME(VNHumanBodyPose3DObservation.HeightEstimation);
@interface VNHumanBodyPose3DObservation : VNRecognizedPoints3DObservation
@property (copy, readonly) NSArray<VNHumanBodyPose3DObservationJointName> *availableJointNames;
@property (copy, readonly) NSArray<VNHumanBodyPose3DObservationJointsGroupName> *availableJointsGroupNames;
@property (readonly) VNHumanBodyPose3DObservationHeightEstimation heightEstimation;
@property (nonatomic, readonly) float bodyHeight;
@property (nonatomic, readonly) simd_float4x4 cameraOriginMatrix;
- (nullable VNHumanBodyRecognizedPoint3D *)recognizedPointForJointName:(VNHumanBodyPose3DObservationJointName)jointName error:(NSError **)error NS_SWIFT_NAME(recognizedPoint(_:));
- (nullable NSDictionary<VNHumanBodyPose3DObservationJointName, VNHumanBodyRecognizedPoint3D *> *)recognizedPointsForJointsGroupName:(VNHumanBodyPose3DObservationJointsGroupName)jointsGroupName error:(NSError **)error NS_SWIFT_NAME(recognizedPoints(_:));
- (nullable VNPoint *)pointInImageForJointName:(VNHumanBodyPose3DObservationJointName)jointName error:(NSError **)error NS_SWIFT_NAME(pointInImage(_:));
- (nullable VNHumanBodyPose3DObservationJointName)parentJointNameForJointName:(VNHumanBodyPose3DObservationJointName)jointName NS_SWIFT_NAME(parentJointName(_:));
@end

// ---- Core ML ----
@interface VNCoreMLModel : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (nullable instancetype)modelForMLModel:(MLModel *)model error:(NSError **)error NS_SWIFT_NAME(init(for:));
@property (nonatomic, copy) NSString *inputImageFeatureName;
@property (nonatomic, strong, nullable) id<MLFeatureProvider> featureProvider;
@end
@interface VNCoreMLRequest : VNImageBasedRequest
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithModel:(VNCoreMLModel *)model;
- (instancetype)initWithModel:(VNCoreMLModel *)model completionHandler:(nullable VNRequestCompletionHandler)completionHandler;
@property (nonatomic, readonly) VNCoreMLModel *model;
@property (nonatomic) VNImageCropAndScaleOption imageCropAndScaleOption;
@end
@interface VNCoreMLFeatureValueObservation : VNObservation
@property (nonatomic, copy, readonly) MLFeatureValue *featureValue;
@property (nonatomic, copy, readonly) NSString *featureName;
@end
NS_ASSUME_NONNULL_END
#endif
