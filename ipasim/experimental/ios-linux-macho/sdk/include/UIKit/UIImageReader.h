#ifndef UIIMAGEREADER_H
#define UIIMAGEREADER_H
#import <UIKit/UIImage.h>
NS_ASSUME_NONNULL_BEGIN
NS_REFINED_FOR_SWIFT
@interface UIImageReaderConfiguration : NSObject <NSCopying>
@property(nonatomic) BOOL prefersHighDynamicRange;
@property(nonatomic) CGSize preferredThumbnailSize;  // in pixels; empty: as large as it is
@property(nonatomic) BOOL preparesImagesForDisplay;
@property(nonatomic) CGFloat pixelsPerInch;          // 0: a scale of 1
@end
NS_REFINED_FOR_SWIFT
@interface UIImageReader : NSObject
@property(class, strong, readonly) UIImageReader *defaultReader;
+ (instancetype)readerWithConfiguration:(UIImageReaderConfiguration *)configuration;
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, copy, readonly) UIImageReaderConfiguration *configuration;
- (nullable UIImage *)imageWithContentsOfFileURL:(NSURL *)url;
- (nullable UIImage *)imageWithData:(NSData *)data;
- (void)imageWithContentsOfFileURL:(NSURL *)url completion:(void (^)(UIImage *_Nullable image))completion;
- (void)imageWithData:(NSData *)data completion:(void (^)(UIImage *_Nullable image))completion;
@end
NS_ASSUME_NONNULL_END
#endif
