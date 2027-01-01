#ifndef APX_UISCREENSHOTSERVICE_H
#define APX_UISCREENSHOTSERVICE_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
#import <CoreGraphics/CoreGraphics.h>
NS_ASSUME_NONNULL_BEGIN
@class UIWindowScene, UIScreenshotService;
// Asked for a PDF of everything when the user takes a screenshot; here the user is the command `screenshot`.
NS_SWIFT_UI_ACTOR
@protocol UIScreenshotServiceDelegate <NSObject>
@optional
- (void)screenshotService:(UIScreenshotService *)screenshotService
    generatePDFRepresentationWithCompletion:(void (^)(NSData *_Nullable PDFData, NSInteger indexOfCurrentPage, CGRect rectInCurrentPage))completionHandler;
@end
NS_SWIFT_UI_ACTOR
@interface UIScreenshotService : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, weak, nullable) id<UIScreenshotServiceDelegate> delegate;
@property (nonatomic, weak, readonly, nullable) UIWindowScene *windowScene;
@end
NS_ASSUME_NONNULL_END
#endif
