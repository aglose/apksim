#ifndef CAMEDIATIMING_H
#define CAMEDIATIMING_H
#import <Foundation/Foundation.h>
#include <QuartzCore/CABase.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *CAMediaTimingFillMode NS_TYPED_ENUM;
@protocol CAMediaTiming
@property CFTimeInterval beginTime;
@property CFTimeInterval duration;
@property float speed;
@property CFTimeInterval timeOffset;
@property float repeatCount;
@property CFTimeInterval repeatDuration;
@property BOOL autoreverses;
@property(copy) CAMediaTimingFillMode fillMode;
@end
CA_EXTERN CAMediaTimingFillMode const kCAFillModeForwards NS_SWIFT_NAME(forwards);
CA_EXTERN CAMediaTimingFillMode const kCAFillModeBackwards NS_SWIFT_NAME(backwards);
CA_EXTERN CAMediaTimingFillMode const kCAFillModeBoth NS_SWIFT_NAME(both);
CA_EXTERN CAMediaTimingFillMode const kCAFillModeRemoved NS_SWIFT_NAME(removed);
NS_ASSUME_NONNULL_END
#endif
