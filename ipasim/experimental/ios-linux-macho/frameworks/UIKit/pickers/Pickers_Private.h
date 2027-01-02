#import "Controls_Private.h"
@interface UIPickerView (ApxWheels)
- (BOOL)_apxTurns;    // a wheel is being moved by a finger or has not come to rest
- (void)_apxRefresh;  // asks again for the rows that show; the wheels stay where they are
// Turns a wheel to just before the first row with this title, when there is one, for a tap to choose it (Nodes.m).
- (BOOL)_apxRevealRow:(NSString *)title;
@end

// What the views of a date picker need of it.
@interface UIDatePicker (ApxParts)
@property(nonatomic, readonly) UIColor *textColor;  // of the wheels, when the app has set one
- (NSCalendar *)_apxCalendar;  // with the locale and time zone in effect
- (NSLocale *)_apxLocale;
- (NSString *)_apxText:(NSDate *)date template:(NSString *)template;
- (NSString *)_apxPattern:(NSString *)template;  // the date format of a template
- (BOOL)_apxAllows:(NSDate *)date unit:(NSCalendarUnit)unit;  // within the minimum and maximum, compared to that unit
- (BOOL)_apxCountsDown;
- (void)_apxPicked:(NSDate *)date;  // by the user
- (void)_apxPickedDuration:(NSTimeInterval)seconds;
@end

// The wheels for a mode, which may differ from the picker's own (a compact picker's time).
@interface UIDatePicker (ApxInternal)
- (UIColor *)textColor;
@end
@interface ApxDateWheels : UIView
- (instancetype)initWithPicker:(UIDatePicker *)picker mode:(UIDatePickerMode)mode;
- (void)show:(BOOL)animated;  // the picker's date
@end
// A month of days to tap.
@interface ApxMonthGrid : UIView
- (instancetype)initWithPicker:(UIDatePicker *)picker;
- (void)show:(BOOL)animated;
+ (CGFloat)height;
@end
