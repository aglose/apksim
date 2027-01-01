#ifndef APX_UIHINGEINTERACTION_H
#define APX_UIHINGEINTERACTION_H
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
// The hinge of a device that folds. There is none, and the interaction says so once, until the control server's command
// "hinge" gives the device one.
typedef NS_ENUM(NSInteger, UIHingeStatus) {  // UNDOCUMENTED: the numbers
  UIHingeStatusUnknown, UIHingeStatusClosed, UIHingeStatusPartiallyOpen, UIHingeStatusFullyOpen
} NS_SWIFT_NAME(UIHinge.Status);
NS_SWIFT_UI_ACTOR
@interface UIHinge : NSObject <NSCopying>
@property(nonatomic, readonly) CGFloat angle;  // in radians
@property(nonatomic, readonly) UIHingeStatus status;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIHingeInteraction.Update)
@interface UIHingeInteractionUpdate : NSObject
@property(nonatomic, copy, readonly, nullable) UIHinge *hinge;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UIHingeInteraction : NSObject <UIInteraction>
- (instancetype)initWithUpdateHandler:(void (^)(UIHingeInteraction *interaction, UIHingeInteractionUpdate *update))updateHandler
    NS_DESIGNATED_INITIALIZER;
@property(nonatomic, getter=isEnabled) BOOL enabled;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_ASSUME_NONNULL_END
#endif
