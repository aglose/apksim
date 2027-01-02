#ifndef APX_UIDOCUMENTMENUVIEWCONTROLLER_H
#define APX_UIDOCUMENTMENUVIEWCONTROLLER_H
#import <UIKit/UIDocumentPickerViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class UIDocumentMenuViewController;
typedef NS_ENUM(NSUInteger, UIDocumentMenuOrder) { UIDocumentMenuOrderFirst, UIDocumentMenuOrderLast };
NS_SWIFT_UI_ACTOR
@protocol UIDocumentMenuDelegate <NSObject>
- (void)documentMenu:(UIDocumentMenuViewController *)documentMenu didPickDocumentPicker:(UIDocumentPickerViewController *)documentPicker;
@optional
- (void)documentMenuWasCancelled:(UIDocumentMenuViewController *)documentMenu;
@end
// The one place that it lists is the one of UIDocumentPickerViewController; the delegate presents the picker it is given.
NS_SWIFT_UI_ACTOR
@interface UIDocumentMenuViewController : UIViewController
- (instancetype)initWithDocumentTypes:(NSArray<NSString *> *)allowedUTIs inMode:(UIDocumentPickerMode)mode NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithURL:(NSURL *)url inMode:(UIDocumentPickerMode)mode NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithNibName:(nullable NSString *)nibName bundle:(nullable NSBundle *)bundle NS_UNAVAILABLE;
- (void)addOptionWithTitle:(NSString *)title image:(nullable UIImage *)image order:(UIDocumentMenuOrder)order handler:(void (^)(void))handler;
@property (nonatomic, weak, nullable) id<UIDocumentMenuDelegate> delegate;
@end
NS_ASSUME_NONNULL_END
#endif
