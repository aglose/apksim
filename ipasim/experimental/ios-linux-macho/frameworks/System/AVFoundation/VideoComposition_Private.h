// Between a video composition and what draws it: Composer.m.
#ifndef APX_VIDEOCOMPOSITION_PRIVATE_H
#define APX_VIDEOCOMPOSITION_PRIVATE_H
#import "Film.h"
typedef struct _cairo_surface cairo_surface_t;
@interface AVVideoComposition ()
- (void (^)(AVAsynchronousCIImageFilteringRequest *))_apxFilter;
- (AVVideoComposition *)_apxWithCompositor:(id<AVVideoCompositing>)one;
- (id<AVVideoCompositing>)_apxCompositor;  // a new one, or that one; nil: it draws itself
@end
@interface AVVideoCompositionLayerInstruction ()
- (CGAffineTransform)_apxTransformAt:(double)seconds;
- (double)_apxOpacityAt:(double)seconds;
- (CGRect)_apxCropAt:(double)seconds;  // CGRectInfinite: all of it
@end
@interface AVVideoCompositionCoreAnimationTool ()
- (CMPersistentTrackID)_apxTrackID;  // whose pictures are a layer, or 0
- (ApxFilmPicture *)_apxPictureAt:(double)seconds;
- (ApxFilmPicture *)_apxAround:(ApxFilmPicture *)film at:(double)seconds size:(CGSize)size;  // nil: there is nothing around it
@end
@interface AVVideoCompositionRenderContext ()
- (instancetype)_initApxWith:(AVVideoComposition *)composition size:(CGSize)size attributes:(NSDictionary *)attributes __attribute__((objc_method_family(init)));
@end
@interface AVAsynchronousVideoCompositionRequest ()
- (instancetype)_initApxWith:(AVVideoCompositionRenderContext *)context time:(CMTime)time tracks:(NSArray *)numbers frames:(NSDictionary *)frames
                         how:(id<AVVideoCompositionInstruction>)how __attribute__((objc_method_family(init)));
- (BOOL)_apxWait:(double)seconds;  // NO: it took longer
- (CVPixelBufferRef)_apxResult;
- (NSError *)_apxError;
@end
@interface AVAsynchronousCIImageFilteringRequest ()
- (instancetype)_initApxWith:(CVPixelBufferRef)picture size:(CGSize)size time:(CMTime)time __attribute__((objc_method_family(init)));
- (BOOL)_apxWait:(double)seconds;
- (CVPixelBufferRef)_apxResult;
- (NSError *)_apxError;
@end
CVPixelBufferRef ApxSurfaceCopyBuffer(cairo_surface_t *s, CVPixelBufferRef same, NSDictionary *attributes);  // same: the picture as it came, or NULL
#endif
