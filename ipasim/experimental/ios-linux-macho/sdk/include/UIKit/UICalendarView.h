#ifndef APX_UICALENDARVIEW_H
#define APX_UICALENDARVIEW_H
#import <UIKit/UIView.h>
#import <UIKit/UIFontDescriptor.h>
#import <UIKit/UIImage.h>
NS_ASSUME_NONNULL_BEGIN
@class UICalendarView, UICalendarSelectionSingleDate, UICalendarSelectionMultiDate, UICalendarSelectionWeekOfYear;
typedef NS_ENUM(NSInteger, UICalendarViewDecorationSize) {
  UICalendarViewDecorationSizeSmall, UICalendarViewDecorationSizeMedium, UICalendarViewDecorationSizeLarge,
} NS_SWIFT_NAME(UICalendarView.DecorationSize);

NS_SWIFT_NAME(UICalendarView.Decoration) NS_SWIFT_UI_ACTOR
@interface UICalendarViewDecoration : NSObject
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithImage:(nullable UIImage *)image color:(nullable UIColor *)color
                         size:(UICalendarViewDecorationSize)size NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithCustomViewProvider:(UIView * (^)(void))customViewProvider NS_DESIGNATED_INITIALIZER;
+ (instancetype)decorationWithColor:(nullable UIColor *)color size:(UICalendarViewDecorationSize)size NS_REFINED_FOR_SWIFT;
+ (instancetype)decorationWithImage:(nullable UIImage *)image NS_REFINED_FOR_SWIFT;
+ (instancetype)decorationWithImage:(nullable UIImage *)image color:(nullable UIColor *)color
                               size:(UICalendarViewDecorationSize)size NS_REFINED_FOR_SWIFT;
+ (instancetype)decorationWithCustomViewProvider:(UIView * (^)(void))customViewProvider NS_SWIFT_NAME(customView(_:));
@end

NS_SWIFT_UI_ACTOR
@interface UICalendarSelection : NSObject
- (void)updateSelectableDates;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_SWIFT_UI_ACTOR
@protocol UICalendarSelectionSingleDateDelegate <NSObject>
- (void)dateSelection:(UICalendarSelectionSingleDate *)selection
        didSelectDate:(nullable NSDateComponents *)dateComponents;
@optional
- (BOOL)dateSelection:(UICalendarSelectionSingleDate *)selection
        canSelectDate:(nullable NSDateComponents *)dateComponents;
@end
NS_SWIFT_UI_ACTOR
@interface UICalendarSelectionSingleDate : UICalendarSelection
@property (nonatomic, weak, readonly, nullable) id<UICalendarSelectionSingleDateDelegate> delegate;
@property (nonatomic, copy, nullable) NSDateComponents *selectedDate;
- (void)setSelectedDate:(nullable NSDateComponents *)selectedDate animated:(BOOL)animated NS_SWIFT_NAME(setSelected(_:animated:));
- (instancetype)initWithDelegate:(nullable id<UICalendarSelectionSingleDateDelegate>)delegate NS_DESIGNATED_INITIALIZER;
@end

NS_SWIFT_UI_ACTOR
@protocol UICalendarSelectionMultiDateDelegate <NSObject>
- (void)multiDateSelection:(UICalendarSelectionMultiDate *)selection didSelectDate:(NSDateComponents *)dateComponents;
- (void)multiDateSelection:(UICalendarSelectionMultiDate *)selection didDeselectDate:(NSDateComponents *)dateComponents;
@optional
- (BOOL)multiDateSelection:(UICalendarSelectionMultiDate *)selection canSelectDate:(NSDateComponents *)dateComponents;
- (BOOL)multiDateSelection:(UICalendarSelectionMultiDate *)selection canDeselectDate:(NSDateComponents *)dateComponents;
@end
NS_SWIFT_UI_ACTOR
@interface UICalendarSelectionMultiDate : UICalendarSelection
@property (nonatomic, weak, readonly, nullable) id<UICalendarSelectionMultiDateDelegate> delegate;
@property (nonatomic, copy) NSArray<NSDateComponents *> *selectedDates;
- (void)setSelectedDates:(NSArray<NSDateComponents *> *)selectedDates animated:(BOOL)animated;
- (instancetype)initWithDelegate:(nullable id<UICalendarSelectionMultiDateDelegate>)delegate NS_DESIGNATED_INITIALIZER;
@end

NS_SWIFT_UI_ACTOR
@protocol UICalendarSelectionWeekOfYearDelegate <NSObject>
- (void)weekOfYearSelection:(UICalendarSelectionWeekOfYear *)selection
        didSelectWeekOfYear:(nullable NSDateComponents *)weekOfYearComponents
    NS_SWIFT_NAME(week(ofYearSelection:didSelectWeekOfYear:));
@optional
- (BOOL)weekOfYearSelection:(UICalendarSelectionWeekOfYear *)selection
        canSelectWeekOfYear:(nullable NSDateComponents *)weekOfYearComponents
    NS_SWIFT_NAME(week(ofYearSelection:canSelectWeekOfYear:));
@end
NS_SWIFT_UI_ACTOR
@interface UICalendarSelectionWeekOfYear : UICalendarSelection
@property (nonatomic, weak, readonly, nullable) id<UICalendarSelectionWeekOfYearDelegate> delegate;
@property (nonatomic, copy, nullable) NSDateComponents *selectedWeekOfYear;
- (void)setSelectedWeekOfYear:(nullable NSDateComponents *)selectedWeekOfYear animated:(BOOL)animated
    NS_SWIFT_NAME(setSelected(_:animated:));
- (instancetype)initWithDelegate:(nullable id<UICalendarSelectionWeekOfYearDelegate>)delegate NS_DESIGNATED_INITIALIZER;
@end

NS_SWIFT_UI_ACTOR
@protocol UICalendarViewDelegate <NSObject>
@optional
- (nullable UICalendarViewDecoration *)calendarView:(UICalendarView *)calendarView
                         decorationForDateComponents:(NSDateComponents *)dateComponents;
- (void)calendarView:(UICalendarView *)calendarView
    didChangeVisibleDateComponentsFrom:(NSDateComponents *)previousDateComponents;
@end
NS_SWIFT_UI_ACTOR
@interface UICalendarView : UIView
@property (nonatomic, weak, nullable) id<UICalendarViewDelegate> delegate;
@property (nonatomic, strong, nullable) UICalendarSelection *selectionBehavior;
@property (nonatomic, strong) NSLocale *locale;
@property (nonatomic, copy) NSCalendar *calendar;
@property (nonatomic, strong, nullable) NSTimeZone *timeZone;
@property (nonatomic, copy) UIFontDescriptorSystemDesign fontDesign;
@property (nonatomic, copy) NSDateInterval *availableDateRange;
@property (nonatomic, copy) NSDateComponents *visibleDateComponents;
@property (nonatomic, assign) BOOL wantsDateDecorations;
- (void)setVisibleDateComponents:(NSDateComponents *)dateComponents animated:(BOOL)animated;
- (void)reloadDecorationsForDateComponents:(NSArray<NSDateComponents *> *)dates animated:(BOOL)animated;
@end
NS_ASSUME_NONNULL_END
#endif
