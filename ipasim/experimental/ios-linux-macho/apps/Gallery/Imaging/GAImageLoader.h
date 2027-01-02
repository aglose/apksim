#import <UIKit/UIKit.h>

@class GAPhoto;

NS_ASSUME_NONNULL_BEGIN

typedef void (^GAImageHandler)(GAPhoto *photo, UIImage *image);

/// Makes images in the background and keeps the recent ones. Main thread only; handlers are called there too.
@interface GAImageLoader : NSObject

@property (nonatomic, readonly) CGFloat thumbnailSide;
@property (nonatomic, readonly) NSUInteger thumbnailsMade;

- (instancetype)initWithThumbnailSide:(CGFloat)side scale:(CGFloat)scale;

- (nullable UIImage *)cachedThumbnailOfPhoto:(GAPhoto *)photo;
/// No handler: made for the cache only. Several requests for one photo share the work.
- (void)loadThumbnailOfPhoto:(GAPhoto *)photo handler:(nullable GAImageHandler)handler;
- (void)cancelThumbnailOfPhoto:(GAPhoto *)photo;
- (void)loadImageOfPhoto:(GAPhoto *)photo handler:(GAImageHandler)handler;

@end

NS_ASSUME_NONNULL_END
