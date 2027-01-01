#ifndef APX_UIACCELEROMETER_H
#define APX_UIACCELEROMETER_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
NS_ASSUME_NONNULL_BEGIN
@class UIAccelerometer;
typedef double UIAccelerationValue;
@interface UIAcceleration : NSObject
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, readonly) UIAccelerationValue x;
@property (nonatomic, readonly) UIAccelerationValue y;
@property (nonatomic, readonly) UIAccelerationValue z;
@end
NS_SWIFT_UI_ACTOR
@protocol UIAccelerometerDelegate <NSObject>
@optional
- (void)accelerometer:(UIAccelerometer *)accelerometer didAccelerate:(UIAcceleration *)acceleration;
@end
@interface UIAccelerometer : NSObject
+ (UIAccelerometer *)sharedAccelerometer;
@property (nonatomic) NSTimeInterval updateInterval;
@property (nonatomic, weak, nullable) id<UIAccelerometerDelegate> delegate;
@end
NS_ASSUME_NONNULL_END
#endif
