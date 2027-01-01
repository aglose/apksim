#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>

@class WXLocator;

@protocol WXLocatorDelegate <NSObject>
- (void)locator:(WXLocator *)locator didFindLocation:(CLLocation *)location;
- (void)locator:(WXLocator *)locator didFailWithError:(NSError *)error;
- (void)locatorDidChangeAuthorization:(WXLocator *)locator;
@end

@interface WXLocator : NSObject <CLLocationManagerDelegate>
{
    CLLocationManager *_manager;
    id <WXLocatorDelegate> _delegate;
    CLAuthorizationStatus _lastStatus;
}
@property (nonatomic, assign) id <WXLocatorDelegate> delegate;
@property (nonatomic, readonly) BOOL canAsk;     // the user has not been asked yet
@property (nonatomic, readonly) BOOL authorized;
- (void)ask;
- (void)locate;
@end
