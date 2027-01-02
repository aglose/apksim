#ifndef APX_UILARGECONTENTVIEWER_H
#define APX_UILARGECONTENTVIEWER_H
#import <UIKit/UIView.h>
#import <UIKit/UIImage.h>
#import <UIKit/UIInteraction.h>
#import <UIKit/UIAccessibility.h>
NS_ASSUME_NONNULL_BEGIN
@class UILargeContentViewerInteraction, UIViewController;
NS_SWIFT_UI_ACTOR
@protocol UILargeContentViewerItem <NSObject>
@property (nonatomic, assign, readonly) BOOL showsLargeContentViewer;
@property (nonatomic, copy, readonly, nullable) NSString *largeContentTitle;
@property (nonatomic, strong, readonly, nullable) UIImage *largeContentImage;
@property (nonatomic, assign, readonly) BOOL scalesLargeContentImage;
@property (nonatomic, assign, readonly) UIEdgeInsets largeContentImageInsets;
@end
NS_SWIFT_UI_ACTOR
@protocol UILargeContentViewerInteractionDelegate <NSObject>
@optional
- (void)largeContentViewerInteraction:(UILargeContentViewerInteraction *)interaction
                         didEndOnItem:(nullable id<UILargeContentViewerItem>)item atPoint:(CGPoint)point;
- (nullable id<UILargeContentViewerItem>)largeContentViewerInteraction:(UILargeContentViewerInteraction *)interaction
                                                           itemAtPoint:(CGPoint)point;
- (UIViewController *)viewControllerForLargeContentViewerInteraction:(UILargeContentViewerInteraction *)interaction;
@end
// With one of the largest text sizes, a finger that stays on an item shows it large in the middle of the screen.
NS_SWIFT_UI_ACTOR
@interface UILargeContentViewerInteraction : NSObject <UIInteraction>
- (instancetype)initWithDelegate:(nullable id<UILargeContentViewerInteractionDelegate>)delegate NS_DESIGNATED_INITIALIZER;
@property (nonatomic, weak, readonly, nullable) id<UILargeContentViewerInteractionDelegate> delegate;
@property (nonatomic, strong, readonly) UIGestureRecognizer *gestureRecognizerForExclusionRelationship;
@property (class, nonatomic, readonly, getter=isEnabled) BOOL enabled;
@end
UIKIT_EXTERN NSNotificationName const UILargeContentViewerInteractionEnabledStatusDidChangeNotification
    NS_SWIFT_NAME(UILargeContentViewerInteraction.enabledStatusDidChangeNotification);
@interface UIView (UILargeContentViewer) <UILargeContentViewerItem>
@property (nonatomic, assign, readwrite) BOOL showsLargeContentViewer;
@property (nonatomic, copy, readwrite, nullable) NSString *largeContentTitle;
@property (nonatomic, strong, readwrite, nullable) UIImage *largeContentImage;
@property (nonatomic, assign, readwrite) BOOL scalesLargeContentImage;
@property (nonatomic, assign, readwrite) UIEdgeInsets largeContentImageInsets;
@end
NS_ASSUME_NONNULL_END
#endif
