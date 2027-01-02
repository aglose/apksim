#ifndef CAMEDIATIMINGFUNCTION_H
#define CAMEDIATIMINGFUNCTION_H
#import <Foundation/Foundation.h>
#include <QuartzCore/CABase.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *CAMediaTimingFunctionName NS_TYPED_ENUM;
@interface CAMediaTimingFunction : NSObject <NSSecureCoding>
+ (instancetype)functionWithName:(CAMediaTimingFunctionName)name;
+ (instancetype)functionWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y;
- (instancetype)initWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y;
- (void)getControlPointAtIndex:(size_t)idx values:(float[_Nonnull 2])ptr;
@end
CA_EXTERN CAMediaTimingFunctionName const kCAMediaTimingFunctionLinear, kCAMediaTimingFunctionEaseIn,
    kCAMediaTimingFunctionEaseOut, kCAMediaTimingFunctionEaseInEaseOut, kCAMediaTimingFunctionDefault;
NS_ASSUME_NONNULL_END
#endif
