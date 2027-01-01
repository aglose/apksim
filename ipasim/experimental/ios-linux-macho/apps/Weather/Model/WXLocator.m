#import "WXLocator.h"

@implementation WXLocator

@synthesize delegate = _delegate;

- (id)init
{
    if ((self = [super init])) {
        _manager = [[CLLocationManager alloc] init];
        _lastStatus = [_manager authorizationStatus];
        [_manager setDesiredAccuracy:kCLLocationAccuracyKilometer];
        [_manager setDelegate:self];
    }
    return self;
}

- (void)dealloc
{
    [_manager setDelegate:nil];
    [_manager release];
    [super dealloc];
}

- (BOOL)canAsk
{
    return [_manager authorizationStatus] == kCLAuthorizationStatusNotDetermined;
}

- (BOOL)authorized
{
    CLAuthorizationStatus status = [_manager authorizationStatus];
    return status == kCLAuthorizationStatusAuthorizedWhenInUse || status == kCLAuthorizationStatusAuthorizedAlways;
}

- (void)ask
{
    [_manager requestWhenInUseAuthorization];
}

- (void)locate
{
    [_manager requestLocation];
}

- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager
{
    // Also called once for a new manager, with nothing changed.
    if ([manager authorizationStatus] == _lastStatus)
        return;
    _lastStatus = [manager authorizationStatus];
    [_delegate locatorDidChangeAuthorization:self];
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray *)locations
{
    [_delegate locator:self didFindLocation:[locations lastObject]];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error
{
    if ([[error domain] isEqualToString:kCLErrorDomain] && [error code] == kCLErrorLocationUnknown)
        return; // it goes on trying
    [_delegate locator:self didFailWithError:error];
}

@end
