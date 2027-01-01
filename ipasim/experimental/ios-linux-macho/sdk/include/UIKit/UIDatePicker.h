#ifndef APX_UIDATEPICKER_H
#define APX_UIDATEPICKER_H
#import <UIKit/UIControl.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UIDatePickerMode) {
  UIDatePickerModeTime, UIDatePickerModeDate, UIDatePickerModeDateAndTime, UIDatePickerModeCountDownTimer,
  UIDatePickerModeYearAndMonth = 4269,
} NS_SWIFT_NAME(UIDatePicker.Mode);
typedef NS_ENUM(NSInteger, UIDatePickerStyle) {
  UIDatePickerStyleAutomatic, UIDatePickerStyleWheels, UIDatePickerStyleCompact, UIDatePickerStyleInline,
};
NS_SWIFT_UI_ACTOR
@interface UIDatePicker : UIControl <NSCoding>
@property (nonatomic) UIDatePickerMode datePickerMode;
@property(nonatomic, strong, nullable) NSLocale *locale;
@property(nonatomic, copy, null_resettable) NSCalendar *calendar;
@property(nonatomic, strong, nullable) NSTimeZone *timeZone;
@property (nonatomic, strong) NSDate *date;
@property(nonatomic, strong, nullable) NSDate *minimumDate;
@property(nonatomic, strong, nullable) NSDate *maximumDate;
@property (nonatomic) NSTimeInterval countDownDuration;
@property (nonatomic) NSInteger minuteInterval;
- (void)setDate:(NSDate *)date animated:(BOOL)animated;
@property (nonatomic, readonly) UIDatePickerStyle datePickerStyle;
@property (nonatomic) UIDatePickerStyle preferredDatePickerStyle;
@property (nonatomic) BOOL roundsToMinuteInterval;
@end
NS_ASSUME_NONNULL_END
#endif
