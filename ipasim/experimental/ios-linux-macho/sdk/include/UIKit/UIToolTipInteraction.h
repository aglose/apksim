#ifndef APX_UITOOLTIPINTERACTION_H
#define APX_UITOOLTIPINTERACTION_H
#import <UIKit/UIView.h>
NS_ASSUME_NONNULL_BEGIN
// Tool tips are shown over a window of a Mac. They are kept, and not shown.
@class UIToolTipInteraction;
NS_SWIFT_UI_ACTOR
@interface UIToolTipConfiguration : NSObject <NSCopying>
+ (instancetype)configurationWithToolTip:(NSString *)toolTip NS_SWIFT_NAME(init(toolTip:));
+ (instancetype)configurationWithToolTip:(NSString *)toolTip inRect:(CGRect)sourceRect NS_SWIFT_NAME(init(toolTip:in:));
@property(nonatomic, copy, readonly) NSString *toolTip;
@property(nonatomic, readonly) CGRect sourceRect;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@protocol UIToolTipInteractionDelegate <NSObject>
@optional
- (nullable UIToolTipConfiguration *)toolTipInteraction:(UIToolTipInteraction *)interaction configurationAtPoint:(CGPoint)point;
@end
NS_SWIFT_UI_ACTOR
@interface UIToolTipInteraction : NSObject <UIInteraction>
- (instancetype)init;
- (instancetype)initWithDefaultToolTip:(NSString *)defaultToolTip;
@property(nonatomic, weak, nullable) id<UIToolTipInteractionDelegate> delegate;
@property(nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic, copy, nullable) NSString *defaultToolTip;
@end
NS_ASSUME_NONNULL_END
#endif
