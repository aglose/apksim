#import "WXForecast.h"

@implementation WXHour
@synthesize date = _date, temperature = _temperature, condition = _condition;
- (void)dealloc
{
    [_date release];
    [_condition release];
    [super dealloc];
}
@end

@implementation WXDay
@synthesize day = _day, low = _low, high = _high, condition = _condition;
- (void)dealloc
{
    [_day release];
    [_condition release];
    [super dealloc];
}
@end

@implementation WXForecast
@synthesize city = _city, updated = _updated, summary = _summary, current = _current;
@synthesize humidity = _humidity, windSpeed = _windSpeed, hours = _hours, days = _days;

- (id)init
{
    if ((self = [super init])) {
        _hours = [[NSMutableArray alloc] init];
        _days = [[NSMutableArray alloc] init];
        _humidity = _windSpeed = NAN;
    }
    return self;
}

- (void)dealloc
{
    [_city release];
    [_updated release];
    [_summary release];
    [_current release];
    [_hours release];
    [_days release];
    [super dealloc];
}
@end
