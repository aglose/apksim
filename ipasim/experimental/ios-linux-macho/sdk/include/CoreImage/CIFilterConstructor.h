#ifndef APX_CIFILTERCONSTRUCTOR_H
#define APX_CIFILTERCONSTRUCTOR_H
#import <CoreImage/CIFilter.h>
NS_ASSUME_NONNULL_BEGIN
@protocol CIFilterConstructor
- (nullable CIFilter *)filterWithName:(NSString *)name;
@end
NS_ASSUME_NONNULL_END
#endif
