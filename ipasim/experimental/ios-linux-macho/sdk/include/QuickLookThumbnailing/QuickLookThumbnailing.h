// From the public documentation (frameworks/System/QuickLookThumbnailing).
#ifndef QUICKLOOKTHUMBNAILING_H
#define QUICKLOOKTHUMBNAILING_H
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIImage.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
NS_ASSUME_NONNULL_BEGIN
@class QLThumbnailGenerator, QLThumbnailGenerationRequest, QLThumbnailRepresentation, QLThumbnailProvider,
    QLFileThumbnailRequest, QLThumbnailReply;

FOUNDATION_EXPORT NSErrorDomain const QLThumbnailErrorDomain;
typedef NS_OPTIONS(NSUInteger, QLThumbnailGenerationRequestRepresentationTypes) {
  QLThumbnailGenerationRequestRepresentationTypeIcon = 1 << 0,
  QLThumbnailGenerationRequestRepresentationTypeLowQualityThumbnail = 1 << 1,
  QLThumbnailGenerationRequestRepresentationTypeThumbnail = 1 << 2,
  QLThumbnailGenerationRequestRepresentationTypeAll = NSUIntegerMax,
} NS_SWIFT_NAME(QLThumbnailGenerator.Request.RepresentationTypes);
typedef NS_ENUM(NSInteger, QLThumbnailRepresentationType) {
  QLThumbnailRepresentationTypeIcon, QLThumbnailRepresentationTypeLowQualityThumbnail, QLThumbnailRepresentationTypeThumbnail,
} NS_SWIFT_NAME(QLThumbnailRepresentation.RepresentationType);
typedef NS_ERROR_ENUM(QLThumbnailErrorDomain, QLThumbnailError) {
  QLThumbnailErrorGenerationFailed, QLThumbnailErrorSavingToURLFailed, QLThumbnailErrorNoCachedThumbnail,
  QLThumbnailErrorNoCloudThumbnail, QLThumbnailErrorRequestInvalid, QLThumbnailErrorRequestCancelled,
} NS_SWIFT_NAME(QLThumbnailError);

@interface QLThumbnailGenerator : NSObject
@property (class, readonly) QLThumbnailGenerator *sharedGenerator;
- (void)generateBestRepresentationForRequest:(QLThumbnailGenerationRequest *)request
    completionHandler:(void (^)(QLThumbnailRepresentation *_Nullable thumbnail, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(generateBestRepresentation(for:completion:));
- (void)generateRepresentationsForRequest:(QLThumbnailGenerationRequest *)request
    updateHandler:(nullable void (^)(QLThumbnailRepresentation *_Nullable thumbnail, QLThumbnailRepresentationType type,
    NSError *_Nullable error))updateHandler
    NS_SWIFT_NAME(generateRepresentations(for:update:));
- (void)saveBestRepresentationForRequest:(QLThumbnailGenerationRequest *)request toFileAtURL:(NSURL *)fileURL
    withContentType:(NSString *)contentType completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(saveBestRepresentation(for:to:contentType:completion:));
- (void)cancelRequest:(QLThumbnailGenerationRequest *)request;
- (void)saveBestRepresentationForRequest:(QLThumbnailGenerationRequest *)request toFileAtURL:(NSURL *)fileURL
    asContentType:(UTType *)contentType completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(saveBestRepresentation(for:to:as:completion:));
@end

NS_SWIFT_NAME(QLThumbnailGenerator.Request)
@interface QLThumbnailGenerationRequest : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithFileAtURL:(NSURL *)url size:(CGSize)size scale:(CGFloat)scale
    representationTypes:(QLThumbnailGenerationRequestRepresentationTypes)representationTypes
    NS_SWIFT_NAME(init(fileAt:size:scale:representationTypes:));
@property (nonatomic, readonly) CGSize size;
@property (nonatomic, readonly) CGFloat scale;
@property (nonatomic, copy, null_resettable) UTType *contentType;
@property (nonatomic, readonly) QLThumbnailGenerationRequestRepresentationTypes representationTypes;
@property (nonatomic, assign) CGFloat minimumDimension;
@property (nonatomic, assign) BOOL iconMode;
@end

@interface QLThumbnailRepresentation : NSObject
@property (nonatomic, readonly) CGImageRef CGImage;
@property (nonatomic, strong, readonly) UIImage *UIImage;
@property (nonatomic, readonly) QLThumbnailRepresentationType type;
@property (nonatomic, readonly) CGRect contentRect;
@end

@interface QLThumbnailProvider : NSObject
- (void)provideThumbnailForFileRequest:(QLFileThumbnailRequest *)request
    completionHandler:(void (^)(QLThumbnailReply *_Nullable reply, NSError *_Nullable error))handler
    NS_SWIFT_NAME(provideThumbnail(for:_:));
@end

@interface QLFileThumbnailRequest : NSObject
@property (nonatomic, readonly) CGSize maximumSize;
@property (nonatomic, readonly) CGSize minimumSize;
@property (nonatomic, readonly) CGFloat scale;
@property (nonatomic, copy, readonly) NSURL *fileURL;
@end

@interface QLThumbnailReply : NSObject
+ (instancetype)replyWithContextSize:(CGSize)contextSize currentContextDrawingBlock:(BOOL (^)(void))drawingBlock;
+ (instancetype)replyWithContextSize:(CGSize)contextSize drawingBlock:(BOOL (^)(CGContextRef context))drawingBlock;
+ (instancetype)replyWithImageFileURL:(NSURL *)fileURL;
@property (nonatomic, copy) NSString *extensionBadge;
@end

NS_ASSUME_NONNULL_END
#endif
