#import <Foundation/Foundation.h>

@interface WXCity : NSObject <NSCopying>
{
    NSString *_identifier;
    NSString *_name;
    NSString *_country;
    NSString *_timeZoneName;
}
@property (nonatomic, copy) NSString *identifier; // nil for the place where the device is
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *country;
@property (nonatomic, copy) NSString *timeZoneName;
@property (nonatomic, readonly) NSTimeZone *timeZone;
@property (nonatomic, readonly) BOOL isCurrentLocation;

+ (WXCity *)currentLocation;
- (id)initWithDictionary:(NSDictionary *)dictionary;
- (NSDictionary *)dictionary;
@end

// The cities the user has chosen, in their order. The current location is not one of them.
extern NSString * const WXCitiesDidChangeNotification;

@interface WXCityStore : NSObject
{
    NSMutableArray *_cities;
}
+ (WXCityStore *)sharedStore;
- (NSUInteger)count;
- (WXCity *)cityAtIndex:(NSUInteger)index;
- (BOOL)containsCity:(WXCity *)city;
- (void)addCity:(WXCity *)city;
- (void)removeCityAtIndex:(NSUInteger)index;
- (void)moveCityAtIndex:(NSUInteger)from toIndex:(NSUInteger)to;
@end
