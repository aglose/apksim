#ifndef APX_MKLOCALSEARCH_H
#define APX_MKLOCALSEARCH_H
#import <MapKit/MapKit.h>
NS_ASSUME_NONNULL_BEGIN
@class MKLocalSearch, MKLocalSearchCompleter, MKLocalSearchCompletion, MKLocalPointsOfInterestRequest, MKAddressFilter, MKMapFeatureAnnotation;
// UNDOCUMENTED: the numbers of these.
typedef NS_OPTIONS(NSUInteger, MKLocalSearchResultType) {
  MKLocalSearchResultTypeAddress = 1 << 0,
  MKLocalSearchResultTypePointOfInterest = 1 << 1,
  MKLocalSearchResultTypePhysicalFeature = 1 << 2,
} NS_SWIFT_NAME(MKLocalSearch.ResultType);
typedef NS_OPTIONS(NSUInteger, MKLocalSearchCompleterResultType) {
  MKLocalSearchCompleterResultTypeAddress = 1 << 0,
  MKLocalSearchCompleterResultTypePointOfInterest = 1 << 1,
  MKLocalSearchCompleterResultTypeQuery = 1 << 2,
  MKLocalSearchCompleterResultTypePhysicalFeature = 1 << 3,
} NS_SWIFT_NAME(MKLocalSearchCompleter.ResultType);
typedef NS_ENUM(NSInteger, MKLocalSearchRegionPriority) { MKLocalSearchRegionPriorityDefault, MKLocalSearchRegionPriorityRequired };
typedef NS_ENUM(NSInteger, MKSearchCompletionFilterType) {
  MKSearchCompletionFilterTypeLocationsAndQueries,
  MKSearchCompletionFilterTypeLocationsOnly,
} NS_SWIFT_NAME(MKLocalSearchCompleter.FilterType);
NS_SWIFT_NAME(MKLocalSearch.Request)
@interface MKLocalSearchRequest : NSObject <NSCopying>
- (instancetype)init;
- (instancetype)initWithCompletion:(MKLocalSearchCompletion *)completion;
- (instancetype)initWithNaturalLanguageQuery:(NSString *)naturalLanguageQuery;
- (instancetype)initWithNaturalLanguageQuery:(NSString *)naturalLanguageQuery region:(MKCoordinateRegion)region;
@property (nonatomic, copy, nullable) NSString *naturalLanguageQuery;
@property (nonatomic) MKCoordinateRegion region;
@property (nonatomic) MKLocalSearchRegionPriority regionPriority;
@property (nonatomic) MKLocalSearchResultType resultTypes;
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@property (nonatomic, copy, nullable) MKAddressFilter *addressFilter;
@end
FOUNDATION_EXPORT const CLLocationDistance MKPointsOfInterestRequestMaxRadius NS_SWIFT_NAME(MKLocalPointsOfInterestRequest.maxRadius);
@interface MKLocalPointsOfInterestRequest : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCenterCoordinate:(CLLocationCoordinate2D)coordinate radius:(CLLocationDistance)radius NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(center:radius:));
- (instancetype)initWithCoordinateRegion:(MKCoordinateRegion)region NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) CLLocationCoordinate2D coordinate;
@property (nonatomic, readonly) CLLocationDistance radius;
@property (nonatomic, readonly) MKCoordinateRegion region;
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@end
NS_SWIFT_NAME(MKLocalSearch.Response)
@interface MKLocalSearchResponse : NSObject
@property (nonatomic, readonly) NSArray<MKMapItem *> *mapItems;
@property (nonatomic, readonly) MKCoordinateRegion boundingRegion;
@end
typedef void (^MKLocalSearchCompletionHandler)(MKLocalSearchResponse *_Nullable response, NSError *_Nullable error);
@interface MKLocalSearch : NSObject
- (instancetype)initWithRequest:(MKLocalSearchRequest *)request;
- (instancetype)initWithPointsOfInterestRequest:(MKLocalPointsOfInterestRequest *)request NS_SWIFT_NAME(init(request:));
- (void)startWithCompletionHandler:(MKLocalSearchCompletionHandler)completionHandler;
- (void)cancel;
@property (nonatomic, readonly, getter=isSearching) BOOL searching;
@end
@protocol MKLocalSearchCompleterDelegate <NSObject>
@optional
- (void)completerDidUpdateResults:(MKLocalSearchCompleter *)completer;
- (void)completer:(MKLocalSearchCompleter *)completer didFailWithError:(NSError *)error;
@end
@interface MKLocalSearchCompletion : NSObject
@property (nonatomic, strong, readonly) NSString *title;
@property (nonatomic, strong, readonly) NSArray<NSValue *> *titleHighlightRanges;
@property (nonatomic, strong, readonly) NSString *subtitle;
@property (nonatomic, strong, readonly) NSArray<NSValue *> *subtitleHighlightRanges;
@end
@interface MKLocalSearchCompleter : NSObject
@property (nonatomic, copy) NSString *queryFragment;
@property (nonatomic) MKCoordinateRegion region;
@property (nonatomic) MKLocalSearchRegionPriority regionPriority;
@property (nonatomic) MKSearchCompletionFilterType filterType;
@property (nonatomic) MKLocalSearchCompleterResultType resultTypes;
@property (nonatomic, copy, nullable) MKPointOfInterestFilter *pointOfInterestFilter;
@property (nonatomic, copy, nullable) MKAddressFilter *addressFilter;
@property (nonatomic, weak, nullable) id<MKLocalSearchCompleterDelegate> delegate;
@property (nonatomic, strong, readonly) NSArray<MKLocalSearchCompletion *> *results;
@property (nonatomic, readonly, getter=isSearching) BOOL searching;
- (void)cancel;
@end
// The three that ask for places in another way. Each can be asked once at a time, and says so.
@interface MKGeocodingRequest : NSObject
- (nullable instancetype)initWithAddressString:(NSString *)addressString NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly) NSString *addressString;
@property (nonatomic) MKCoordinateRegion region;
@property (nonatomic, strong, nullable) NSLocale *preferredLocale;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
- (void)getMapItemsWithCompletionHandler:(void (^)(NSArray<MKMapItem *> *_Nullable mapItems, NSError *_Nullable error))completionHandler;
- (void)cancel;
@end
@interface MKReverseGeocodingRequest : NSObject
- (nullable instancetype)initWithLocation:(CLLocation *)location NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly) CLLocation *location;
@property (nonatomic, strong, nullable) NSLocale *preferredLocale;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
- (void)getMapItemsWithCompletionHandler:(void (^)(NSArray<MKMapItem *> *_Nullable mapItems, NSError *_Nullable error))completionHandler;
- (void)cancel;
@end
@interface MKMapItemRequest : NSObject
- (instancetype)initWithMapItemIdentifier:(MKMapItemIdentifier *)identifier NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithMapFeatureAnnotation:(MKMapFeatureAnnotation *)mapFeatureAnnotation NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, nullable) MKMapItemIdentifier *mapItemIdentifier;
@property (nonatomic, readonly, nullable) MKMapFeatureAnnotation *mapFeatureAnnotation;
@property (nonatomic, readonly, nullable) MKMapFeatureAnnotation *featureAnnotation;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
- (void)getMapItemWithCompletionHandler:(void (^)(MKMapItem *_Nullable mapItem, NSError *_Nullable error))completionHandler;
- (void)cancel;
@end
NS_ASSUME_NONNULL_END
#endif
