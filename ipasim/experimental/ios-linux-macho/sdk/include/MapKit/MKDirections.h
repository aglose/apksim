#ifndef APX_MKDIRECTIONS_H
#define APX_MKDIRECTIONS_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
@class MKDirections, MKDirectionsRequest, MKDirectionsResponse, MKETAResponse, MKRoute, MKRouteStep;
// UNDOCUMENTED: the numbers, which go by when each kind came.
typedef NS_OPTIONS(NSUInteger, MKDirectionsTransportType) {
  MKDirectionsTransportTypeAutomobile = 1 << 0,
  MKDirectionsTransportTypeWalking = 1 << 1,
  MKDirectionsTransportTypeTransit = 1 << 2,
  MKDirectionsTransportTypeCycling = 1 << 3,
  MKDirectionsTransportTypeAny = 0x0FFFFFFF,
};
typedef NS_ENUM(NSInteger, MKDirectionsRoutePreference) { MKDirectionsRoutePreferenceAny, MKDirectionsRoutePreferenceAvoid } NS_SWIFT_NAME(MKDirections.RoutePreference);
NS_SWIFT_NAME(MKRoute.Step)
@interface MKRouteStep : NSObject
@property (nonatomic, readonly) NSString *instructions;
@property (nonatomic, readonly, nullable) NSString *notice;
@property (nonatomic, readonly) MKPolyline *polyline;
@property (nonatomic, readonly) CLLocationDistance distance;
@property (nonatomic, readonly) MKDirectionsTransportType transportType;
@end
@interface MKRoute : NSObject
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSArray<NSString *> *advisoryNotices;
@property (nonatomic, readonly) CLLocationDistance distance;
@property (nonatomic, readonly) NSTimeInterval expectedTravelTime;
@property (nonatomic, readonly) MKDirectionsTransportType transportType;
@property (nonatomic, readonly) BOOL hasTolls, hasHighways;
@property (nonatomic, readonly) MKPolyline *polyline;
@property (nonatomic, readonly) NSArray<MKRouteStep *> *steps;
@end
NS_SWIFT_NAME(MKDirections.Request)
@interface MKDirectionsRequest : NSObject <NSCopying>
@property (nonatomic, strong, nullable) MKMapItem *source;
@property (nonatomic, strong, nullable) MKMapItem *destination;
@property (nonatomic) MKDirectionsTransportType transportType;
@property (nonatomic) BOOL requestsAlternateRoutes;
@property (nonatomic) MKDirectionsRoutePreference highwayPreference, tollPreference;
@property (nonatomic, copy, nullable) NSDate *departureDate, *arrivalDate;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
+ (BOOL)isDirectionsRequestURL:(NSURL *)url NS_SWIFT_NAME(isDirectionsRequest(_:));
@end
NS_SWIFT_NAME(MKDirections.Response)
@interface MKDirectionsResponse : NSObject
@property (nonatomic, readonly) MKMapItem *source, *destination;
@property (nonatomic, readonly) NSArray<MKRoute *> *routes;
@end
NS_SWIFT_NAME(MKDirections.ETAResponse)
@interface MKETAResponse : NSObject
@property (nonatomic, readonly) MKMapItem *source, *destination;
@property (nonatomic, readonly) NSTimeInterval expectedTravelTime;
@property (nonatomic, readonly) CLLocationDistance distance;
@property (nonatomic, readonly) NSDate *expectedArrivalDate, *expectedDepartureDate;
@property (nonatomic, readonly) MKDirectionsTransportType transportType;
@end
typedef void (^MKDirectionsHandler)(MKDirectionsResponse *_Nullable response, NSError *_Nullable error) NS_SWIFT_NAME(MKDirections.DirectionsHandler);
typedef void (^MKETAHandler)(MKETAResponse *_Nullable response, NSError *_Nullable error) NS_SWIFT_NAME(MKDirections.ETAHandler);
@interface MKDirections : NSObject
- (instancetype)initWithRequest:(MKDirectionsRequest *)request NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (void)calculateDirectionsWithCompletionHandler:(MKDirectionsHandler)completionHandler NS_SWIFT_NAME(calculate(completionHandler:));
- (void)calculateETAWithCompletionHandler:(MKETAHandler)completionHandler;
- (void)cancel;
@property (nonatomic, readonly, getter=isCalculating) BOOL calculating;
@end
NS_ASSUME_NONNULL_END
#endif
