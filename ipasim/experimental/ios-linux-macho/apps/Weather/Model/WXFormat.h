#import <UIKit/UIKit.h>

extern NSString * const WXUnitsDidChangeNotification;

// Text and pictures for what the feed says, in the user's units and the city's time.
@interface WXFormat : NSObject
+ (BOOL)usesFahrenheit;
+ (void)setUsesFahrenheit:(BOOL)flag;

+ (NSString *)temperature:(double)celsius;          // 71°
+ (NSString *)temperatureWithUnit:(double)celsius;  // 71°F
+ (NSString *)speed:(double)metersPerSecond;        // 9 mph
+ (NSString *)percent:(double)fraction;             // 63%

+ (NSString *)time:(NSDate *)date inZone:(NSTimeZone *)zone;  // 1:00 PM
+ (NSString *)hour:(NSDate *)date inZone:(NSTimeZone *)zone;  // 1 PM
+ (NSString *)weekday:(NSString *)day;                        // Friday, for 2026-06-12

+ (NSString *)nameOfCondition:(NSString *)condition;
+ (UIImage *)imageOfCondition:(NSString *)condition;
@end
