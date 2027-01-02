#ifndef APX_UICOLORWELL_H
#define APX_UICOLORWELL_H
#import <UIKit/UIControl.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
/// Shows a color; a tap presents the picker, and each choice sends UIControlEventValueChanged.
NS_SWIFT_UI_ACTOR
@interface UIColorWell : UIControl
@property(nonatomic, copy, nullable) NSString *title;
@property (nonatomic) BOOL supportsAlpha;
@property(nonatomic, strong, nullable) UIColor *selectedColor;
@end

@class UIColorPickerViewController;
NS_SWIFT_UI_ACTOR
@protocol UIColorPickerViewControllerDelegate <NSObject>
@optional
- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)viewController;
- (void)colorPickerViewController:(UIColorPickerViewController *)viewController didSelectColor:(UIColor *)color continuously:(BOOL)continuously;
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController;
@end
NS_SWIFT_UI_ACTOR
@interface UIColorPickerViewController : UIViewController
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSString *)nibName bundle:(nullable NSBundle *)nibBundle NS_UNAVAILABLE;
@property (nonatomic, weak, nullable) id<UIColorPickerViewControllerDelegate> delegate;
@property (nonatomic, strong) UIColor *selectedColor;
@property (nonatomic) BOOL supportsAlpha;
@end
NS_ASSUME_NONNULL_END
#endif
