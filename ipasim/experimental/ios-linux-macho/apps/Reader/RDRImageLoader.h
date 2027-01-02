#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^RDRImageCompletion)(UIImage *_Nullable image);

/// Thumbnails: scaled down off the main thread, kept in memory, one download for all who ask for the same picture.
/// Use it from the main thread.
@interface RDRImageLoader : NSObject
@property (class, nonatomic, readonly) RDRImageLoader *sharedLoader;

- (nullable UIImage *)cachedImageForURL:(NSURL *)url;
/// The block runs on the main queue unless the returned token was cancelled before.
- (id<NSObject>)loadImageAtURL:(NSURL *)url pointSize:(CGSize)size completion:(RDRImageCompletion)completion;
- (void)cancelLoad:(nullable id<NSObject>)token;
@end

NS_ASSUME_NONNULL_END
