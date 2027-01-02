#ifndef APX_UIFONTPICKERVIEWCONTROLLER_H
#define APX_UIFONTPICKERVIEWCONTROLLER_H
#import <UIKit/UIFont.h>
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class UIFontPickerViewController;
NS_SWIFT_UI_ACTOR
@protocol UIFontPickerViewControllerDelegate <NSObject>
@optional
- (void)fontPickerViewControllerDidCancel:(UIFontPickerViewController *)viewController;
- (void)fontPickerViewControllerDidPickFont:(UIFontPickerViewController *)viewController;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIFontPickerViewController.Configuration)
@interface UIFontPickerViewControllerConfiguration : NSObject <NSCopying>
@property(nonatomic) BOOL includeFaces;
@property(nonatomic) BOOL displayUsingSystemFont;
@property(nonatomic) UIFontDescriptorSymbolicTraits filteredTraits;
@property(nonatomic, copy, nullable) NSPredicate *filteredLanguagesPredicate;  // of the array of languages that a font has letters for
+ (nullable NSPredicate *)filterPredicateForFilteredLanguages:(NSArray<NSString *> *)filteredLanguages;
@end
NS_SWIFT_UI_ACTOR
@interface UIFontPickerViewController : UIViewController
- (instancetype)init;
- (instancetype)initWithConfiguration:(UIFontPickerViewControllerConfiguration *)configuration NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSString *)nibName bundle:(nullable NSBundle *)nibBundle NS_UNAVAILABLE;
@property(nonatomic, copy, readonly) UIFontPickerViewControllerConfiguration *configuration;
@property(nonatomic, weak, nullable) id<UIFontPickerViewControllerDelegate> delegate;
@property(nonatomic, strong, nullable) UIFontDescriptor *selectedFontDescriptor;
@end
NS_ASSUME_NONNULL_END
#endif
