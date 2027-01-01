#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// An operation that goes on after -start returns, until -finish.
@interface CHAsyncOperation : NSOperation
/// Override. Not called for an operation that was cancelled before.
- (void)main;
- (void)finish;
@end

/// Picture to JPEG file, no larger than `maxPixels` on its longer side.
@interface CHCompressOperation : NSOperation
@property(nonatomic, readonly) NSURL *fileURL;
@property(nonatomic, readonly, nullable) NSError *error;
- (instancetype)initWithImage:(UIImage *)image fileURL:(NSURL *)fileURL maxPixels:(CGFloat)maxPixels;
@end

/// Sends the file of the operation it depends on as multipart/form-data.
@interface CHUploadOperation : CHAsyncOperation
@property(nonatomic, copy, nullable) void (^progressHandler)(double fraction);  // main queue
@property(nonatomic, copy, readonly, nullable) NSString *attachment;
@property(nonatomic, readonly, nullable) NSError *error;
- (instancetype)initWithRequest:(NSURLRequest *)request
                         fields:(NSDictionary<NSString *, NSString *> *)fields
                        fileURL:(NSURL *)fileURL;
@end

NS_ASSUME_NONNULL_END
