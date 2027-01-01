// How the pictures of several tracks become one: layers with a place, an opacity and a cut that change with time, an app's own compositor, Core Image
// filters, and Core Animation around it.
#ifndef APX_AVVIDEOCOMPOSITION_H
#define APX_AVVIDEOCOMPOSITION_H
#import <AVFoundation/AVComposition.h>
@class CIImage, CIContext, AVTimedMetadataGroup;
NS_ASSUME_NONNULL_BEGIN
@class AVVideoCompositionInstruction, AVVideoCompositionLayerInstruction, AVVideoCompositionCoreAnimationTool, AVAsynchronousCIImageFilteringRequest,
    AVMutableVideoComposition;
typedef NSString *AVVideoCompositionPerFrameHDRDisplayMetadataPolicy NS_TYPED_ENUM NS_SWIFT_NAME(AVVideoComposition.PerFrameHDRDisplayMetadataPolicy);
FOUNDATION_EXPORT AVVideoCompositionPerFrameHDRDisplayMetadataPolicy const AVVideoCompositionPerFrameHDRDisplayMetadataPolicyPropagate,
    AVVideoCompositionPerFrameHDRDisplayMetadataPolicyGenerate;
NS_SWIFT_NAME(AVVideoCompositionInstructionProtocol)
@protocol AVVideoCompositionInstruction <NSObject>
@property (nonatomic, readonly) CMTimeRange timeRange;
@property (nonatomic, readonly) BOOL enablePostProcessing;
@property (nonatomic, readonly) BOOL containsTweening;
@property (nonatomic, readonly, nullable) NSArray<NSValue *> *requiredSourceTrackIDs;
@property (nonatomic, readonly) CMPersistentTrackID passthroughTrackID;
@optional
@property (nonatomic, readonly) NSArray<NSNumber *> *requiredSourceSampleDataTrackIDs;
@end
@protocol AVVideoCompositionValidationHandling;
@interface AVVideoComposition : NSObject <NSCopying, NSMutableCopying>
+ (AVVideoComposition *)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset;
+ (void)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset
                            completionHandler:(void (^)(AVVideoComposition *_Nullable videoComposition, NSError *_Nullable error))completionHandler;
+ (AVVideoComposition *)videoCompositionWithAsset:(AVAsset *)asset applyingCIFiltersWithHandler:(void (^)(AVAsynchronousCIImageFilteringRequest *request))applier;
+ (void)videoCompositionWithAsset:(AVAsset *)asset
     applyingCIFiltersWithHandler:(void (^)(AVAsynchronousCIImageFilteringRequest *request))applier
                completionHandler:(void (^)(AVVideoComposition *_Nullable videoComposition, NSError *_Nullable error))completionHandler;
@property (nonatomic, readonly, nullable) Class<AVVideoCompositing> customVideoCompositorClass;
@property (nonatomic, readonly) CMTime frameDuration;
@property (nonatomic, readonly) CMPersistentTrackID sourceTrackIDForFrameTiming;
@property (nonatomic, readonly) CGSize renderSize;
@property (nonatomic, readonly) float renderScale;
@property (nonatomic, copy, readonly) NSArray<id<AVVideoCompositionInstruction>> *instructions;
@property (nonatomic, retain, readonly, nullable) AVVideoCompositionCoreAnimationTool *animationTool;
@property (nonatomic, readonly) NSArray<NSNumber *> *sourceSampleDataTrackIDs;
@property (nonatomic, readonly, nullable) NSString *colorPrimaries;
@property (nonatomic, readonly, nullable) NSString *colorYCbCrMatrix;
@property (nonatomic, readonly, nullable) NSString *colorTransferFunction;
@property (nonatomic, readonly) AVVideoCompositionPerFrameHDRDisplayMetadataPolicy perFrameHDRDisplayMetadataPolicy;
- (BOOL)isValidForAsset:(nullable AVAsset *)asset timeRange:(CMTimeRange)timeRange validationDelegate:(nullable id<AVVideoCompositionValidationHandling>)validationDelegate;
- (BOOL)isValidForTracks:(NSArray<AVAssetTrack *> *)tracks assetDuration:(CMTime)duration timeRange:(CMTimeRange)timeRange
      validationDelegate:(nullable id<AVVideoCompositionValidationHandling>)validationDelegate;
- (void)determineValidityForAsset:(nullable AVAsset *)asset timeRange:(CMTimeRange)timeRange
               validationDelegate:(nullable id<AVVideoCompositionValidationHandling>)validationDelegate
                completionHandler:(void (^)(BOOL isValid, NSError *_Nullable error))completionHandler;
@end
@interface AVMutableVideoComposition : AVVideoComposition
+ (AVMutableVideoComposition *)videoComposition;
+ (AVMutableVideoComposition *)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset;
+ (void)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset
                            completionHandler:(void (^)(AVMutableVideoComposition *_Nullable videoComposition, NSError *_Nullable error))completionHandler;
+ (AVMutableVideoComposition *)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset prototypeInstruction:(AVVideoCompositionInstruction *)prototypeInstruction;
+ (void)videoCompositionWithPropertiesOfAsset:(AVAsset *)asset
                         prototypeInstruction:(AVVideoCompositionInstruction *)prototypeInstruction
                            completionHandler:(void (^)(AVMutableVideoComposition *_Nullable videoComposition, NSError *_Nullable error))completionHandler;
+ (AVMutableVideoComposition *)videoCompositionWithAsset:(AVAsset *)asset applyingCIFiltersWithHandler:(void (^)(AVAsynchronousCIImageFilteringRequest *request))applier;
+ (void)videoCompositionWithAsset:(AVAsset *)asset
     applyingCIFiltersWithHandler:(void (^)(AVAsynchronousCIImageFilteringRequest *request))applier
                completionHandler:(void (^)(AVMutableVideoComposition *_Nullable videoComposition, NSError *_Nullable error))completionHandler;
@property (nonatomic, retain, nullable) Class<AVVideoCompositing> customVideoCompositorClass;
@property (nonatomic) CMTime frameDuration;
@property (nonatomic) CMPersistentTrackID sourceTrackIDForFrameTiming;
@property (nonatomic) CGSize renderSize;
@property (nonatomic) float renderScale;
@property (nonatomic, copy) NSArray<id<AVVideoCompositionInstruction>> *instructions;
@property (nonatomic, retain, nullable) AVVideoCompositionCoreAnimationTool *animationTool;
@property (nonatomic, copy) NSArray<NSNumber *> *sourceSampleDataTrackIDs;
@property (nonatomic, copy, nullable) NSString *colorPrimaries;
@property (nonatomic, copy, nullable) NSString *colorYCbCrMatrix;
@property (nonatomic, copy, nullable) NSString *colorTransferFunction;
@property (nonatomic, copy) AVVideoCompositionPerFrameHDRDisplayMetadataPolicy perFrameHDRDisplayMetadataPolicy;
@end
@interface AVVideoCompositionInstruction : NSObject <NSCopying, NSMutableCopying, AVVideoCompositionInstruction>
@property (nonatomic, readonly) CMTimeRange timeRange;
@property (nonatomic, readonly, nullable) CGColorRef backgroundColor;
@property (nonatomic, copy, readonly) NSArray<AVVideoCompositionLayerInstruction *> *layerInstructions;
@property (nonatomic, readonly) BOOL enablePostProcessing;
@property (nonatomic, readonly) NSArray<NSValue *> *requiredSourceTrackIDs;
@property (nonatomic, readonly) CMPersistentTrackID passthroughTrackID;
@property (nonatomic, readonly) NSArray<NSNumber *> *requiredSourceSampleDataTrackIDs;
@end
@interface AVMutableVideoCompositionInstruction : AVVideoCompositionInstruction
+ (instancetype)videoCompositionInstruction;
@property (nonatomic, assign) CMTimeRange timeRange;
@property (nonatomic, nullable) CGColorRef backgroundColor;
@property (nonatomic, copy) NSArray<AVVideoCompositionLayerInstruction *> *layerInstructions;
@property (nonatomic, assign) BOOL enablePostProcessing;
@property (nonatomic, copy) NSArray<NSNumber *> *requiredSourceSampleDataTrackIDs;
@end
@interface AVVideoCompositionLayerInstruction : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic, readonly, assign) CMPersistentTrackID trackID;
- (BOOL)getTransformRampForTime:(CMTime)time startTransform:(nullable CGAffineTransform *)startTransform endTransform:(nullable CGAffineTransform *)endTransform
                      timeRange:(nullable CMTimeRange *)timeRange;
- (BOOL)getOpacityRampForTime:(CMTime)time startOpacity:(nullable float *)startOpacity endOpacity:(nullable float *)endOpacity timeRange:(nullable CMTimeRange *)timeRange;
- (BOOL)getCropRectangleRampForTime:(CMTime)time startCropRectangle:(nullable CGRect *)startCropRectangle endCropRectangle:(nullable CGRect *)endCropRectangle
                          timeRange:(nullable CMTimeRange *)timeRange;
@end
@interface AVMutableVideoCompositionLayerInstruction : AVVideoCompositionLayerInstruction
+ (instancetype)videoCompositionLayerInstructionWithAssetTrack:(AVAssetTrack *)track;
+ (instancetype)videoCompositionLayerInstruction;
@property (nonatomic, assign) CMPersistentTrackID trackID;
- (void)setTransformRampFromStartTransform:(CGAffineTransform)startTransform toEndTransform:(CGAffineTransform)endTransform timeRange:(CMTimeRange)timeRange;
- (void)setTransform:(CGAffineTransform)transform atTime:(CMTime)time;
- (void)setOpacityRampFromStartOpacity:(float)startOpacity toEndOpacity:(float)endOpacity timeRange:(CMTimeRange)timeRange;
- (void)setOpacity:(float)opacity atTime:(CMTime)time;
- (void)setCropRectangleRampFromStartCropRectangle:(CGRect)startCropRectangle toEndCropRectangle:(CGRect)endCropRectangle timeRange:(CMTimeRange)timeRange;
- (void)setCropRectangle:(CGRect)cropRectangle atTime:(CMTime)time;
@end
@interface AVVideoCompositionCoreAnimationTool : NSObject
+ (instancetype)videoCompositionCoreAnimationToolWithAdditionalLayer:(CALayer *)layer asTrackID:(CMPersistentTrackID)trackID;
+ (instancetype)videoCompositionCoreAnimationToolWithPostProcessingAsVideoLayer:(CALayer *)videoLayer inLayer:(CALayer *)animationLayer
    NS_SWIFT_NAME(init(postProcessingAsVideoLayer:in:));
+ (instancetype)videoCompositionCoreAnimationToolWithPostProcessingAsVideoLayers:(NSArray<CALayer *> *)videoLayers inLayer:(CALayer *)animationLayer
    NS_SWIFT_NAME(init(postProcessingAsVideoLayers:in:));
@end
@protocol AVVideoCompositionValidationHandling <NSObject>
@optional
- (BOOL)videoComposition:(AVVideoComposition *)videoComposition shouldContinueValidatingAfterFindingInvalidValueForKey:(NSString *)key;
- (BOOL)videoComposition:(AVVideoComposition *)videoComposition shouldContinueValidatingAfterFindingEmptyTimeRange:(CMTimeRange)timeRange;
- (BOOL)videoComposition:(AVVideoComposition *)videoComposition
    shouldContinueValidatingAfterFindingInvalidTimeRangeInInstruction:(id<AVVideoCompositionInstruction>)videoCompositionInstruction;
- (BOOL)videoComposition:(AVVideoComposition *)videoComposition
    shouldContinueValidatingAfterFindingInvalidTrackIDInInstruction:(id<AVVideoCompositionInstruction>)videoCompositionInstruction
                                                   layerInstruction:(AVVideoCompositionLayerInstruction *)layerInstruction
                                                              asset:(AVAsset *)asset;
@end

// ---- An app's own compositor ----
typedef struct { CGFloat left, top, right, bottom; } AVEdgeWidths;
typedef struct { NSInteger horizontalSpacing, verticalSpacing; } AVPixelAspectRatio;
@class AVAsynchronousVideoCompositionRequest;
@interface AVVideoCompositionRenderContext : NSObject
@property (nonatomic, readonly) CGSize size;
@property (nonatomic, readonly) CGAffineTransform renderTransform;
@property (nonatomic, readonly) float renderScale;
@property (nonatomic, readonly) AVPixelAspectRatio pixelAspectRatio;
@property (nonatomic, readonly) AVEdgeWidths edgeWidths;
@property (nonatomic, readonly) BOOL highQualityRendering;
@property (nonatomic, readonly) AVVideoComposition *videoComposition;
- (nullable CVPixelBufferRef)newPixelBuffer CF_RETURNS_RETAINED;
@end
@interface AVVideoCompositionRenderHint : NSObject
@property (nonatomic, readonly) CMTime startCompositionTime;
@property (nonatomic, readonly) CMTime endCompositionTime;
@end
@protocol AVVideoCompositing <NSObject>
@property (nonatomic, nullable, readonly) NSDictionary<NSString *, id> *sourcePixelBufferAttributes;
@property (nonatomic, readonly) NSDictionary<NSString *, id> *requiredPixelBufferAttributesForRenderContext;
- (void)renderContextChanged:(AVVideoCompositionRenderContext *)newRenderContext;
- (void)startVideoCompositionRequest:(AVAsynchronousVideoCompositionRequest *)asyncVideoCompositionRequest NS_SWIFT_NAME(startRequest(_:));
@optional
- (void)cancelAllPendingVideoCompositionRequests;
@property (nonatomic, readonly) BOOL supportsWideColorSourceFrames;
@property (nonatomic, readonly) BOOL supportsHDRSourceFrames;
@property (nonatomic, readonly) BOOL canConformColorOfSourceFrames;
- (void)anticipateRenderingUsingHint:(AVVideoCompositionRenderHint *)renderHint;
- (void)prerollForRenderingUsingHint:(AVVideoCompositionRenderHint *)renderHint;
@end
@interface AVAsynchronousVideoCompositionRequest : NSObject <NSCopying>
@property (nonatomic, readonly) AVVideoCompositionRenderContext *renderContext;
@property (nonatomic, readonly) CMTime compositionTime;
@property (nonatomic, readonly) NSArray<NSNumber *> *sourceTrackIDs;
@property (nonatomic, readonly) id<AVVideoCompositionInstruction> videoCompositionInstruction;
- (nullable CVPixelBufferRef)sourceFrameByTrackID:(CMPersistentTrackID)trackID CF_RETURNS_NOT_RETAINED;
- (nullable CMSampleBufferRef)sourceSampleBufferByTrackID:(CMPersistentTrackID)trackID CF_RETURNS_NOT_RETAINED;
- (nullable AVTimedMetadataGroup *)sourceTimedMetadataByTrackID:(CMPersistentTrackID)trackID;
- (void)finishWithComposedVideoFrame:(CVPixelBufferRef)composedVideoFrame;
- (void)finishWithError:(NSError *)error;
- (void)finishCancelledRequest;
@end
@interface AVAsynchronousCIImageFilteringRequest : NSObject <NSCopying>
@property (nonatomic, readonly) CGSize renderSize;
@property (nonatomic, readonly) CMTime compositionTime;
@property (nonatomic, readonly) CIImage *sourceImage;
- (void)finishWithImage:(CIImage *)filteredImage context:(nullable CIContext *)context;
- (void)finishWithError:(NSError *)error;
@end
@interface AVAssetReaderVideoCompositionOutput : AVAssetReaderOutput
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)assetReaderVideoCompositionOutputWithVideoTracks:(NSArray<AVAssetTrack *> *)videoTracks videoSettings:(nullable NSDictionary<NSString *, id> *)videoSettings;
- (instancetype)initWithVideoTracks:(NSArray<AVAssetTrack *> *)videoTracks videoSettings:(nullable NSDictionary<NSString *, id> *)videoSettings;
@property (nonatomic, readonly) NSArray<AVAssetTrack *> *videoTracks;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, id> *videoSettings;
@property (nonatomic, copy, nullable) AVVideoComposition *videoComposition;
@property (nonatomic, readonly, nullable) id<AVVideoCompositing> customVideoCompositor;
@end
NS_ASSUME_NONNULL_END
#endif
