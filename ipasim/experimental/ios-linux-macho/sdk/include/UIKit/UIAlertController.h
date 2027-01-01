#ifndef APX_UIALERTCONTROLLER_H
#define APX_UIALERTCONTROLLER_H
#import <UIKit/UIViewController.h>
#import <UIKit/UITextField.h>
#import <UIKit/UIPresentationController.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIAlertActionStyle) { UIAlertActionStyleDefault, UIAlertActionStyleCancel, UIAlertActionStyleDestructive } NS_SWIFT_NAME(UIAlertAction.Style);
typedef NS_ENUM(NSInteger, UIAlertControllerStyle) { UIAlertControllerStyleActionSheet, UIAlertControllerStyleAlert }
    NS_SWIFT_NAME(UIAlertController.Style);
typedef NS_ENUM(NSInteger, UIAlertControllerSeverity) { UIAlertControllerSeverityDefault, UIAlertControllerSeverityCritical };
NS_SWIFT_UI_ACTOR
@interface UIAlertAction : NSObject <NSCopying>
+ (instancetype)actionWithTitle:(nullable NSString *)title style:(UIAlertActionStyle)style handler:(void (^_Nullable)(UIAlertAction *action))handler;
@property(nonatomic, readonly, nullable) NSString *title;
@property (nonatomic, readonly) UIAlertActionStyle style;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@end
NS_SWIFT_UI_ACTOR
@interface UIAlertController : UIViewController
+ (instancetype)alertControllerWithTitle:(nullable NSString *)title message:(nullable NSString *)message
                          preferredStyle:(UIAlertControllerStyle)preferredStyle;
- (void)addAction:(UIAlertAction *)action;
@property (nonatomic, readonly) NSArray<UIAlertAction *> *actions;
@property(nonatomic, strong, nullable) UIAlertAction *preferredAction;
- (void)addTextFieldWithConfigurationHandler:(void (^_Nullable)(UITextField *textField))configurationHandler;
@property(nonatomic, readonly, nullable) NSArray<UITextField *> *textFields;
@property(nonatomic, copy, nullable) NSString *title;
@property(nonatomic, copy, nullable) NSString *message;
@property (nonatomic, readonly) UIAlertControllerStyle preferredStyle;
@property (nonatomic) UIAlertControllerSeverity severity;
@end
NS_ASSUME_NONNULL_END
#endif
