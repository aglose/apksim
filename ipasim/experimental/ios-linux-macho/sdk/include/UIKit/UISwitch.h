#ifndef APX_UISWITCH_H
#define APX_UISWITCH_H
#import <UIKit/UIControl.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIImage.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UISwitchStyle) { UISwitchStyleAutomatic = 0, UISwitchStyleCheckbox, UISwitchStyleSliding }
    NS_SWIFT_NAME(UISwitch.Style);
NS_SWIFT_UI_ACTOR
@interface UISwitch : UIControl <NSCoding>
@property(nonatomic, strong, nullable) UIColor *onTintColor;
@property(nonatomic, strong, nullable) UIColor *thumbTintColor;
@property(nonatomic, strong, nullable) UIImage *onImage;
@property(nonatomic, strong, nullable) UIImage *offImage;
@property(nonatomic, copy, nullable) NSString *title;
@property (nonatomic, readonly) UISwitchStyle style;
@property (nonatomic) UISwitchStyle preferredStyle;
@property (nonatomic, getter=isOn) BOOL on;
- (void)setOn:(BOOL)on animated:(BOOL)animated;
@end
NS_ASSUME_NONNULL_END
#endif
