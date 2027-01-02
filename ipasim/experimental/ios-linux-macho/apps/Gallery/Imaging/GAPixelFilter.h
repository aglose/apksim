#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GAFilter) { GAFilterNone, GAFilterMono, GAFilterInvert, GAFilterSepia, GAFilterBlur };

/// Filters on the bytes of an image, and the numbers for the Info screen. Safe on any thread.
@interface GAPixelFilter : NSObject
+ (NSString *)nameOfFilter:(GAFilter)filter;
+ (UIImage *)imageByApplyingFilter:(GAFilter)filter toImage:(UIImage *)image;
/// Largest and mean difference of a colour value, 0 to 255; both NAN for images of different sizes.
+ (void)compareImage:(UIImage *)a withImage:(UIImage *)b largest:(double *)largest mean:(double *)mean;
@end

NS_ASSUME_NONNULL_END
