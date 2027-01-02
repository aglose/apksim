#import <UIKit/UIKit.h>

@class GAPhoto;

NS_ASSUME_NONNULL_BEGIN

/// Draws the photos: this gallery's pictures are computed, not loaded. Safe on any thread.
@interface GAPhotoRenderer : NSObject
+ (UIImage *)imageOfPhoto:(GAPhoto *)photo;
/// Fills a square of `side` points with the middle of the image.
+ (UIImage *)thumbnailOfImage:(UIImage *)image side:(CGFloat)side scale:(CGFloat)scale;
@end

NS_ASSUME_NONNULL_END
