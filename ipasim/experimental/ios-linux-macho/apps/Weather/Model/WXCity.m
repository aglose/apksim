#import "WXCity.h"

NSString * const WXCitiesDidChangeNotification = @"WXCitiesDidChangeNotification";
static NSString * const WXCitiesDefaultsKey = @"Cities";

@implementation WXCity

@synthesize identifier = _identifier, name = _name, country = _country, timeZoneName = _timeZoneName;

+ (WXCity *)currentLocation
{
    WXCity *city = [[[WXCity alloc] init] autorelease];
    city.name = NSLocalizedString(@"Current Location", nil);
    return city;
}

- (id)initWithDictionary:(NSDictionary *)dictionary
{
    self = [super init];
    if (self != nil) {
        _identifier = [[dictionary objectForKey:@"id"] copy];
        _name = [[dictionary objectForKey:@"name"] copy];
        _country = [[dictionary objectForKey:@"country"] copy];
        _timeZoneName = [[dictionary objectForKey:@"tz"] copy];
        if ([_identifier length] == 0 || [_name length] == 0) {
            [self release];
            return nil;
        }
    }
    return self;
}

- (void)dealloc
{
    [_identifier release];
    [_name release];
    [_country release];
    [_timeZoneName release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
    WXCity *copy = [[[self class] allocWithZone:zone] init];
    copy.identifier = _identifier;
    copy.name = _name;
    copy.country = _country;
    copy.timeZoneName = _timeZoneName;
    return copy;
}

- (NSDictionary *)dictionary
{
    // Ends at the first nil: the time zone is last, because a city may come without one.
    return [NSDictionary dictionaryWithObjectsAndKeys:
        _identifier, @"id",
        _name, @"name",
        _country ? _country : @"", @"country",
        _timeZoneName, @"tz",
        nil];
}

- (NSTimeZone *)timeZone
{
    NSTimeZone *zone = _timeZoneName ? [NSTimeZone timeZoneWithName:_timeZoneName] : nil;
    return zone ? zone : [NSTimeZone localTimeZone];
}

- (BOOL)isCurrentLocation
{
    return _identifier == nil;
}

- (BOOL)isEqual:(id)object
{
    if (object == self)
        return YES;
    if (![object isKindOfClass:[WXCity class]])
        return NO;
    NSString *other = [(WXCity *)object identifier];
    return _identifier == other || [_identifier isEqualToString:other];
}

- (NSUInteger)hash
{
    return [_identifier hash];
}

@end

@implementation WXCityStore

+ (WXCityStore *)sharedStore
{
    static WXCityStore *store = nil;
    @synchronized (self) {
        if (store == nil)
            store = [[WXCityStore alloc] init];
    }
    return store;
}

- (id)init
{
    if ((self = [super init])) {
        _cities = [[NSMutableArray alloc] init];
        NSEnumerator *enumerator = [[[NSUserDefaults standardUserDefaults] arrayForKey:WXCitiesDefaultsKey] objectEnumerator];
        NSDictionary *entry;
        while ((entry = [enumerator nextObject]) != nil) {
            WXCity *city = [[WXCity alloc] initWithDictionary:entry];
            if (city != nil)
                [_cities addObject:city];
            [city release];
        }
    }
    return self;
}

- (void)dealloc
{
    [_cities release];
    [super dealloc];
}

- (void)didChange
{
    [[NSUserDefaults standardUserDefaults] setObject:[_cities valueForKey:@"dictionary"] forKey:WXCitiesDefaultsKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:WXCitiesDidChangeNotification object:self];
}

- (NSUInteger)count                      { return [_cities count]; }
- (WXCity *)cityAtIndex:(NSUInteger)index { return [_cities objectAtIndex:index]; }
- (BOOL)containsCity:(WXCity *)city      { return [_cities containsObject:city]; }

- (void)addCity:(WXCity *)city
{
    if ([self containsCity:city])
        return;
    [_cities addObject:city];
    [self didChange];
}

- (void)removeCityAtIndex:(NSUInteger)index
{
    [_cities removeObjectAtIndex:index];
    [self didChange];
}

- (void)moveCityAtIndex:(NSUInteger)from toIndex:(NSUInteger)to
{
    WXCity *city = [[_cities objectAtIndex:from] retain];
    [_cities removeObjectAtIndex:from];
    [_cities insertObject:city atIndex:to];
    [city release];
    [self didChange];
}

@end
