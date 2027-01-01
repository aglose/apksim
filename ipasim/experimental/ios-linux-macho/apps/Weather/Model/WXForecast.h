#import <Foundation/Foundation.h>
#import "WXCity.h"

// Temperatures are in degrees Celsius, speeds in metres per second; NAN where the feed has none.

@interface WXHour : NSObject
{
    NSDate *_date;
    double _temperature;
    NSString *_condition;
}
@property (nonatomic, retain) NSDate *date;
@property (nonatomic, assign) double temperature;
@property (nonatomic, copy) NSString *condition;
@end

@interface WXDay : NSObject
{
    NSString *_day;
    double _low, _high;
    NSString *_condition;
}
@property (nonatomic, copy) NSString *day; // 2026-06-12, a calendar day of the city
@property (nonatomic, assign) double low, high;
@property (nonatomic, copy) NSString *condition;
@end

@interface WXForecast : NSObject
{
    WXCity *_city;
    NSDate *_updated;
    NSString *_summary;
    WXHour *_current;
    double _humidity, _windSpeed;
    NSMutableArray *_hours, *_days;
}
@property (nonatomic, retain) WXCity *city;
@property (nonatomic, retain) NSDate *updated;
@property (nonatomic, copy) NSString *summary;
@property (nonatomic, retain) WXHour *current;
@property (nonatomic, assign) double humidity, windSpeed; // 0...1, m/s
@property (nonatomic, readonly) NSMutableArray *hours, *days;
@end
