#ifndef APX_UIPAGECONTROL_H
#define APX_UIPAGECONTROL_H
#import <UIKit/UIControl.h>
#import <UIKit/UIColor.h>
#import <UIKit/UIImage.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIPageControlBackgroundStyle) {
  UIPageControlBackgroundStyleAutomatic, UIPageControlBackgroundStyleProminent, UIPageControlBackgroundStyleMinimal,
} NS_SWIFT_NAME(UIPageControl.BackgroundStyle);
typedef NS_ENUM(NSInteger, UIPageControlInteractionState) {
  UIPageControlInteractionStateNone, UIPageControlInteractionStateDiscrete, UIPageControlInteractionStateContinuous,
} NS_SWIFT_NAME(UIPageControl.InteractionState);
typedef NS_ENUM(NSInteger, UIPageControlDirection) {
  UIPageControlDirectionNatural, UIPageControlDirectionLeftToRight, UIPageControlDirectionRightToLeft,
  UIPageControlDirectionTopToBottom, UIPageControlDirectionBottomToTop,
} NS_SWIFT_NAME(UIPageControl.Direction);
@class UIPageControlProgress, UIPageControlTimerProgress;
NS_SWIFT_UI_ACTOR
@protocol UIPageControlProgressDelegate <NSObject>
@optional
- (float)pageControlProgress:(UIPageControlProgress *)progress initialProgressForPage:(NSInteger)page;
- (void)pageControlProgressVisibilityDidChange:(UIPageControlProgress *)progress;
@end
// How far the current page has come: its indicator is a bar that fills.
NS_SWIFT_UI_ACTOR
@interface UIPageControlProgress : NSObject
@property (nonatomic, assign) float currentProgress;
@property (nonatomic, assign, readonly, getter=isProgressVisible) BOOL progressVisible;
@property (nonatomic, weak, nullable) id<UIPageControlProgressDelegate> delegate;
@end
NS_SWIFT_UI_ACTOR
@protocol UIPageControlTimerProgressDelegate <UIPageControlProgressDelegate>
@optional
- (void)pageControlTimerProgressDidChange:(UIPageControlTimerProgress *)progress;
- (BOOL)pageControlTimerProgress:(UIPageControlTimerProgress *)progress shouldAdvanceToPage:(NSInteger)page;
@end
NS_SWIFT_UI_ACTOR
@interface UIPageControlTimerProgress : UIPageControlProgress
- (instancetype)initWithPreferredDuration:(NSTimeInterval)preferredDuration NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, assign) BOOL resetsToInitialPageAfterEnd;
@property (nonatomic, assign, readonly, getter=isRunning) BOOL running;
@property (nonatomic, assign) NSTimeInterval preferredDuration;
@property (nonatomic, weak, nullable) id<UIPageControlTimerProgressDelegate> delegate;
- (void)resumeTimer;
- (void)pauseTimer;
- (void)setDuration:(NSTimeInterval)duration forPage:(NSInteger)page;
- (NSTimeInterval)durationForPage:(NSInteger)page;
@end
NS_SWIFT_UI_ACTOR
@interface UIPageControl : UIControl
@property (nonatomic, assign) UIPageControlDirection direction;
@property (nonatomic, strong, nullable) UIPageControlProgress *progress;
@property (nonatomic, strong, nullable) UIImage *preferredCurrentPageIndicatorImage;
- (nullable UIImage *)currentPageIndicatorImageForPage:(NSInteger)page;
- (void)setCurrentPageIndicatorImage:(nullable UIImage *)image forPage:(NSInteger)page;
@property (nonatomic) NSInteger numberOfPages;
@property (nonatomic) NSInteger currentPage;
@property (nonatomic) BOOL hidesForSinglePage;
@property(nonatomic, strong, nullable) UIColor *pageIndicatorTintColor;
@property(nonatomic, strong, nullable) UIColor *currentPageIndicatorTintColor;
@property (nonatomic) UIPageControlBackgroundStyle backgroundStyle;
@property (nonatomic) BOOL allowsContinuousInteraction;
@property(nonatomic, strong, nullable) UIImage *preferredIndicatorImage;
@property (nonatomic) BOOL defersCurrentPageDisplay;
@property (nonatomic, readonly) UIPageControlInteractionState interactionState;
- (nullable UIImage *)indicatorImageForPage:(NSInteger)page;
- (void)setIndicatorImage:(nullable UIImage *)image forPage:(NSInteger)page;
- (void)updateCurrentPageDisplay;
- (CGSize)sizeForNumberOfPages:(NSInteger)pageCount;
@end
NS_ASSUME_NONNULL_END
#endif
