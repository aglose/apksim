#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>
#import "WXFeedParser.h"

@class WXFeedLoader;

@protocol WXFeedLoaderDelegate <NSObject>
- (void)feedLoader:(WXFeedLoader *)loader didFinishWithParser:(WXFeedParser *)parser;
- (void)feedLoader:(WXFeedLoader *)loader didFailWithError:(NSError *)error;
@end

// One request at a time: a new one replaces the one before. Tells its delegate on the main thread.
@interface WXFeedLoader : NSObject
{
    id <WXFeedLoaderDelegate> _delegate;
    NSURLSessionDataTask *_task;
    NSUInteger _generation;
}
@property (nonatomic, assign) id <WXFeedLoaderDelegate> delegate;
@property (nonatomic, readonly) BOOL isLoading;

+ (NSURL *)baseURL;
+ (void)setBaseURL:(NSURL *)url;

- (void)loadForecastForCity:(WXCity *)city;
- (void)loadForecastForCoordinate:(CLLocationCoordinate2D)coordinate;
- (void)loadCitiesMatching:(NSString *)text;
- (void)cancel;
@end
