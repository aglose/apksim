#ifndef APX_HEALTHKITUI_H
#define APX_HEALTHKITUI_H
#import <UIKit/UIKit.h>
#import <HealthKit/HealthKit.h>
NS_ASSUME_NONNULL_BEGIN
NS_SWIFT_UI_ACTOR
@interface HKActivityRingView : UIView  // black, with a ring each for moving, exercise and standing
@property (nonatomic, strong, nullable) HKActivitySummary *activitySummary;
- (void)setActivitySummary:(nullable HKActivitySummary *)activitySummary animated:(BOOL)animated;
@end
NS_ASSUME_NONNULL_END
#endif
