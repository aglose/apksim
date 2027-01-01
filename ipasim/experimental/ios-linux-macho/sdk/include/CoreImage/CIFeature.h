#ifndef APX_CIFEATURE_H
#define APX_CIFEATURE_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
@class CIQRCodeDescriptor;
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const CIFeatureTypeFace, *const CIFeatureTypeRectangle, *const CIFeatureTypeQRCode, *const CIFeatureTypeText;

// Where something is in an image, in the image's coordinates.
@interface CIFeature : NSObject
@property (readonly, strong) NSString *type;
@property (readonly, assign) CGRect bounds;
@end

@interface CIFaceFeature : CIFeature
@property (readonly, assign) CGRect bounds;
@property (readonly, assign) BOOL hasLeftEyePosition, hasRightEyePosition, hasMouthPosition, hasTrackingID, hasTrackingFrameCount, hasFaceAngle;
@property (readonly, assign) CGPoint leftEyePosition, rightEyePosition, mouthPosition;
@property (readonly, assign) int trackingID, trackingFrameCount;
@property (readonly, assign) float faceAngle;
@property (readonly, assign) BOOL hasSmile, leftEyeClosed, rightEyeClosed;
@end

@interface CIRectangleFeature : CIFeature
@property (readonly) CGRect bounds;
@property (readonly) CGPoint topLeft, topRight, bottomLeft, bottomRight;
@end

@interface CIQRCodeFeature : CIFeature <NSSecureCoding, NSCopying>
@property (readonly) CGRect bounds;
@property (readonly) CGPoint topLeft, topRight, bottomLeft, bottomRight;
@property (nullable, readonly) NSString *messageString;
@property (nullable, readonly) CIQRCodeDescriptor *symbolDescriptor;
@end

@interface CITextFeature : CIFeature
@property (readonly) CGRect bounds;
@property (readonly) CGPoint topLeft, topRight, bottomLeft, bottomRight;
@property (nullable, readonly) NSArray *subFeatures;
@end
NS_ASSUME_NONNULL_END
#endif
