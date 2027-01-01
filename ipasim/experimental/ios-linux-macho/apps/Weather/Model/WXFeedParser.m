#import "WXFeedParser.h"

static NSDate *WXDateFromString(NSString *string)
{
    if (string == nil)
        return nil;
    NSMutableDictionary *thread = [[NSThread currentThread] threadDictionary]; // formatters are not shared between threads
    NSDateFormatter *formatter = [thread objectForKey:@"WXDateFormatter"];
    if (formatter == nil) {
        formatter = [[[NSDateFormatter alloc] init] autorelease];
        [formatter setLocale:[[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"] autorelease]];
        [formatter setDateFormat:@"yyyy-MM-dd'T'HH:mm:ssZZZZZ"];
        [thread setObject:formatter forKey:@"WXDateFormatter"];
    }
    return [formatter dateFromString:string];
}

static double WXNumberInAttributes(NSDictionary *attributes, NSString *name)
{
    NSString *string = [attributes objectForKey:name];
    double value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:string ? string : @""];
    [scanner setLocale:nil];
    return [scanner scanDouble:&value] && [scanner isAtEnd] ? value : NAN;
}

@implementation WXFeedParser

@synthesize forecast = _forecast, cities = _cities;

- (void)dealloc
{
    [_text release];
    [_city release];
    [_cities release];
    [_forecast release];
    [super dealloc];
}

- (BOOL)parseData:(NSData *)data error:(NSError **)error
{
    NSXMLParser *parser = [[NSXMLParser alloc] initWithData:data];
    [parser setDelegate:self];
    BOOL ok = [parser parse] && (_forecast != nil || _cities != nil);
    if (!ok && error != NULL) {
        NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:NSLocalizedString(@"The weather service sent something this app cannot read.", nil)
                                                                       forKey:NSLocalizedDescriptionKey];
        if ([parser parserError] != nil)
            [info setObject:[parser parserError] forKey:NSUnderlyingErrorKey];
        *error = [NSError errorWithDomain:@"WXFeedErrorDomain" code:1 userInfo:info];
    }
    [parser setDelegate:nil];
    [parser release];
    return ok;
}

- (WXHour *)hourWithAttributes:(NSDictionary *)attributes
{
    WXHour *hour = [[[WXHour alloc] init] autorelease];
    hour.date = WXDateFromString([attributes objectForKey:@"time"]);
    hour.temperature = WXNumberInAttributes(attributes, @"temp");
    hour.condition = [attributes objectForKey:@"condition"];
    return hour;
}

- (void)collectText
{
    [_text release];
    _text = [[NSMutableString alloc] init];
}

- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qName attributes:(NSDictionary *)attributes
{
    if ([name isEqualToString:@"forecast"] && _forecast == nil) {
        _forecast = [[WXForecast alloc] init];
    } else if ([name isEqualToString:@"cities"] && _cities == nil) {
        _cities = [[NSMutableArray alloc] init];
    } else if ([name isEqualToString:@"city"]) {
        [_city release];
        _city = [[NSMutableDictionary alloc] initWithDictionary:attributes];
    } else if ([name isEqualToString:@"current"]) {
        _forecast.current = [self hourWithAttributes:attributes];
        _forecast.humidity = WXNumberInAttributes(attributes, @"humidity") / 100;
        _forecast.windSpeed = WXNumberInAttributes(attributes, @"wind");
    } else if ([name isEqualToString:@"hour"]) {
        [_forecast.hours addObject:[self hourWithAttributes:attributes]];
    } else if ([name isEqualToString:@"day"]) {
        WXDay *day = [[WXDay alloc] init];
        day.day = [attributes objectForKey:@"date"];
        day.low = WXNumberInAttributes(attributes, @"low");
        day.high = WXNumberInAttributes(attributes, @"high");
        day.condition = [attributes objectForKey:@"condition"];
        [_forecast.days addObject:day];
        [day release];
    } else if ([[NSArray arrayWithObjects:@"name", @"country", @"updated", @"summary", nil] containsObject:name]) {
        [self collectText];
    }
}

- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string
{
    [_text appendString:string]; // comes in pieces, around entities for one
}

- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)block
{
    NSString *string = [[NSString alloc] initWithData:block encoding:NSUTF8StringEncoding];
    if (string != nil)
        [_text appendString:string];
    [string release];
}

- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)uri qualifiedName:(NSString *)qName
{
    NSString *text = [_text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([name isEqualToString:@"city"]) {
        WXCity *city = [[WXCity alloc] initWithDictionary:_city];
        if (city != nil && _cities != nil)
            [_cities addObject:city];
        _forecast.city = city;
        [city release];
        [_city release];
        _city = nil;
    } else if (text != nil && _city != nil) {
        [_city setObject:text forKey:name];
    } else if ([name isEqualToString:@"updated"]) {
        _forecast.updated = WXDateFromString(text);
    } else if ([name isEqualToString:@"summary"]) {
        _forecast.summary = text;
    }
    [_text release];
    _text = nil;
}

@end
