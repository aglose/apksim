// Searches, completions, geocoding and directions, over what the control command `map` says there is (Places.m). As long as it says nothing they fail
// as without a network.
#import "MapKit_Private.h"

static const double kWait = 0.1;  // an answer takes a little time, as from a server
static NSError *no_service(const char *gap) { return apx_gap(gap), apx_map_error(MKErrorServerFailure); }
static NSArray<MKMapItem *> *own(NSArray<MKMapItem *> *places) {  // an app may change what it gets
  NSMutableArray *all = [NSMutableArray array];
  for (MKMapItem *m in places) [all addObject:[m _apxCopy]];
  return all;
}
static BOOL has_region(MKCoordinateRegion r) { return r.span.latitudeDelta > 0 && r.span.longitudeDelta > 0 && CLLocationCoordinate2DIsValid(r.center); }
static BOOL is_in(CLLocationCoordinate2D c, MKCoordinateRegion r) {
  MKMapRect in = apx_rect_of_region(r);
  MKMapPoint p = MKMapPointForCoordinate(c);
  p.x += MKMapSizeWorld.width * round((apx_middle(in).x - p.x) / MKMapSizeWorld.width);
  return MKMapRectContainsPoint(in, p);
}
// An address counts when the smallest part that it names is wanted.
static BOOL address_wanted(MKMapItem *m, MKAddressFilter *filter) {
  if (!filter) return YES;
  MKPlacemark *p = m.placemark;
  MKAddressFilterOption part = p.postalCode && !p.thoroughfare && !p.locality ? MKAddressFilterOptionPostalCode : p.subLocality ? MKAddressFilterOptionSubLocality
      : p.locality ? MKAddressFilterOptionLocality : p.subAdministrativeArea ? MKAddressFilterOptionSubAdministrativeArea
      : p.administrativeArea ? MKAddressFilterOptionAdministrativeArea : MKAddressFilterOptionCountry;
  return [filter includesOptions:part];
}
static NSArray<MKMapItem *> *find(NSArray<NSString *> *words, MKCoordinateRegion region, BOOL only, BOOL addresses, BOOL pois, BOOL physical, MKPointOfInterestFilter *filter, MKAddressFilter *parts) {
  NSMutableArray *found = [NSMutableArray array];
  for (MKMapItem *m in apx_map_places()) {
    ApxPlaceKind k = m._apxKind;
    if (words && ![m _apxHasWords:words]) continue;
    if (k == ApxPlacePOI ? !pois || !apx_map_shows(m, filter) : k == ApxPlacePhysical ? !physical : !addresses || !address_wanted(m, parts)) continue;
    if (only && has_region(region) && !is_in(m.placemark.coordinate, region)) continue;
    [found addObject:m];
  }
  return has_region(region) ? apx_nearest(found, region.center) : found;
}

// ---- Searches ----
@interface MKLocalSearchCompletion ()
@property (nonatomic, readwrite) NSString *title, *subtitle;
@property (nonatomic, readwrite) NSArray<NSValue *> *titleHighlightRanges, *subtitleHighlightRanges;
@property (nonatomic) MKMapItem *_apxPlace;  // nil: a text to search for
@end
@implementation MKLocalSearchCompletion
- (BOOL)isEqual:(id)o { return [o isKindOfClass:MKLocalSearchCompletion.class] && [_title isEqual:[o title]] && [_subtitle isEqual:[o subtitle]]; }
- (NSUInteger)hash { return _title.hash ^ _subtitle.hash; }
@end
@interface MKLocalSearchRequest ()
@property (nonatomic) MKMapItem *_apxPlace;  // that of a completion
@end
@implementation MKLocalSearchRequest
- (instancetype)init {
  if ((self = [super init])) _resultTypes = MKLocalSearchResultTypeAddress | MKLocalSearchResultTypePointOfInterest;
  return self;
}
- (instancetype)initWithNaturalLanguageQuery:(NSString *)query {
  if ((self = [self init])) _naturalLanguageQuery = [query copy];
  return self;
}
- (instancetype)initWithNaturalLanguageQuery:(NSString *)query region:(MKCoordinateRegion)region {
  if ((self = [self initWithNaturalLanguageQuery:query])) _region = region;
  return self;
}
- (instancetype)initWithCompletion:(MKLocalSearchCompletion *)completion {
  if ((self = [self initWithNaturalLanguageQuery:completion.title])) __apxPlace = completion._apxPlace;
  return self;
}
- (void)setNaturalLanguageQuery:(NSString *)query {
  _naturalLanguageQuery = [query copy];
  __apxPlace = nil;
}
- (id)copyWithZone:(NSZone *)zone {
  MKLocalSearchRequest *r = [MKLocalSearchRequest new];
  r.naturalLanguageQuery = _naturalLanguageQuery, r.region = _region, r.regionPriority = _regionPriority, r.resultTypes = _resultTypes;
  r.pointOfInterestFilter = _pointOfInterestFilter, r.addressFilter = _addressFilter, r._apxPlace = __apxPlace;
  return r;
}
@end
const CLLocationDistance MKPointsOfInterestRequestMaxRadius = 100000;  // UNDOCUMENTED: how far
@implementation MKLocalPointsOfInterestRequest {
  BOOL _isRound;
}
- (instancetype)initWithCenterCoordinate:(CLLocationCoordinate2D)c radius:(CLLocationDistance)radius {
  if ((self = [super init])) {
    _coordinate = c, _isRound = YES;
    _radius = MIN(MKPointsOfInterestRequestMaxRadius, MAX(0, radius));
    _region = MKCoordinateRegionMakeWithDistance(c, 2 * _radius, 2 * _radius);
  }
  return self;
}
- (instancetype)initWithCoordinateRegion:(MKCoordinateRegion)region {
  if ((self = [super init])) {
    MKMapRect r = apx_rect_of_region(region);
    _coordinate = region.center, _region = region;
    _radius = MIN(MKPointsOfInterestRequestMaxRadius, MAX(r.size.width, r.size.height) / 2 * MKMetersPerMapPointAtLatitude(region.center.latitude));
  }
  return self;
}
- (BOOL)_apxHolds:(CLLocationCoordinate2D)c { return _isRound ? apx_metres_between(c, _coordinate) <= _radius : is_in(c, _region); }
- (id)copyWithZone:(NSZone *)zone {
  MKLocalPointsOfInterestRequest *r = _isRound ? [[MKLocalPointsOfInterestRequest alloc] initWithCenterCoordinate:_coordinate radius:_radius] : [[MKLocalPointsOfInterestRequest alloc] initWithCoordinateRegion:_region];
  r.pointOfInterestFilter = _pointOfInterestFilter;
  return r;
}
@end
@interface MKLocalSearchResponse ()
@property (nonatomic, readwrite) NSArray<MKMapItem *> *mapItems;
@end
@implementation MKLocalSearchResponse
- (MKCoordinateRegion)boundingRegion {
  MKMapRect r = MKMapRectNull;
  for (MKMapItem *m in _mapItems) r = MKMapRectUnion(r, (MKMapRect){MKMapPointForCoordinate(m.placemark.coordinate), {0, 0}});
  // One place alone has no size: half a kilometre around it.
  double least = MKMapRectIsNull(r) ? 0 : 500 * MKMapPointsPerMeterAtLatitude(MKCoordinateForMapPoint(apx_middle(r)).latitude);
  return MKMapRectIsNull(r) ? MKCoordinateRegionMake(CLLocationCoordinate2DMake(0, 0), MKCoordinateSpanMake(0, 0))
                            : MKCoordinateRegionForMapRect(MKMapRectInset(r, -MAX(r.size.width * 0.05, least), -MAX(r.size.height * 0.05, least)));
}
@end
@implementation MKLocalSearch {
  id _answer;
  MKLocalSearchRequest *_request;
  MKLocalPointsOfInterestRequest *_points;
}
- (instancetype)initWithRequest:(MKLocalSearchRequest *)request {
  if ((self = [super init])) _request = [request copy];
  return self;
}
- (instancetype)initWithPointsOfInterestRequest:(MKLocalPointsOfInterestRequest *)request {
  if ((self = [super init])) _points = [request copy];
  return self;
}
- (BOOL)isSearching { return _answer != nil; }
- (NSArray<MKMapItem *> *)_apxFind {
  if (_points) {
    NSMutableArray *found = [NSMutableArray array];
    for (MKMapItem *m in apx_map_places())
      if (m._apxKind == ApxPlacePOI && [_points _apxHolds:m.placemark.coordinate] && apx_map_shows(m, _points.pointOfInterestFilter)) [found addObject:m];
    return apx_nearest(found, _points.coordinate);
  }
  if (_request._apxPlace) return @[ _request._apxPlace ];
  MKLocalSearchResultType t = _request.resultTypes;
  return find(apx_words(_request.naturalLanguageQuery), _request.region, _request.regionPriority == MKLocalSearchRegionPriorityRequired, !!(t & MKLocalSearchResultTypeAddress),
              !!(t & MKLocalSearchResultTypePointOfInterest), !!(t & MKLocalSearchResultTypePhysicalFeature), _request.pointOfInterestFilter, _request.addressFilter);
}
- (void)startWithCompletionHandler:(MKLocalSearchCompletionHandler)completion {
  if (_answer) {
    ApxOnMain(^{ completion(nil, apx_map_error(MKErrorLoadingThrottled)); });  // UNDOCUMENTED: which error a second start gets
    return;
  }
  _answer = ApxAfter(kWait, ^{
    self->_answer = nil;
    if (!apx_map_places()) return completion(nil, no_service("MKLocalSearch (it fails: there is no search service here; the command `map` gives places)"));
    MKLocalSearchResponse *r = [MKLocalSearchResponse new];
    r.mapItems = own([self _apxFind]);
    if (r.mapItems.count) completion(r, nil);
    else completion(nil, apx_map_error(MKErrorPlacemarkNotFound));
  });
}
- (void)cancel {
  if (_answer) ApxCancel(_answer);
  _answer = nil;
}
@end

// Where in a text the words begin that somebody has typed.
static NSArray<NSValue *> *marks(NSString *text, NSArray<NSString *> *words) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *w in words) {
    NSRange left = NSMakeRange(0, text.length);
    while (left.length) {
      NSRange r = [text rangeOfString:w options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch range:left];
      if (r.location == NSNotFound || !r.length) break;
      if (!r.location || ![NSCharacterSet.alphanumericCharacterSet characterIsMember:[text characterAtIndex:r.location - 1]]) {
        [all addObject:[NSValue valueWithRange:r]];
        break;
      }
      left = NSMakeRange(NSMaxRange(r), text.length - NSMaxRange(r));
    }
  }
  return all;
}
@implementation MKLocalSearchCompleter {
  id _answer;
}
- (instancetype)init {
  if ((self = [super init])) {
    _queryFragment = @"", _results = @[];
    _resultTypes = MKLocalSearchCompleterResultTypeAddress | MKLocalSearchCompleterResultTypePointOfInterest | MKLocalSearchCompleterResultTypeQuery;
  }
  return self;
}
- (BOOL)isSearching { return _answer != nil; }
- (void)cancel {
  if (_answer) ApxCancel(_answer);
  _answer = nil;
}
- (void)dealloc { [self cancel]; }
#define AGAIN(Setter, type, ivar) - (void)set##Setter:(type)v { ivar = v; if (_answer) [self _apxAsk]; }
AGAIN(Region, MKCoordinateRegion, _region)
AGAIN(RegionPriority, MKLocalSearchRegionPriority, _regionPriority)
AGAIN(ResultTypes, MKLocalSearchCompleterResultType, _resultTypes)
- (void)setFilterType:(MKSearchCompletionFilterType)type {
  _filterType = type;
  self.resultTypes = type == MKSearchCompletionFilterTypeLocationsOnly ? _resultTypes & ~MKLocalSearchCompleterResultTypeQuery : _resultTypes | MKLocalSearchCompleterResultTypeQuery;
}
- (void)setQueryFragment:(NSString *)fragment {
  _queryFragment = [fragment copy] ?: @"";
  if (apx_words(_queryFragment).count) return [self _apxAsk];
  [self cancel];
  _results = @[];
}
- (void)_apxAsk {
  [self cancel];
  __weak MKLocalSearchCompleter *weak = self;
  _answer = ApxAfter(kWait, ^{ [weak _apxAnswer]; });
}
- (void)_apxAnswer {
  _answer = nil;
  id<MKLocalSearchCompleterDelegate> d = _delegate;
  if (!apx_map_places()) {
    NSError *e = no_service("MKLocalSearchCompleter (it fails: there is no search service here; the command `map` gives places)");
    if ([d respondsToSelector:@selector(completer:didFailWithError:)]) [d completer:self didFailWithError:e];
    return;
  }
  NSArray *words = apx_words(_queryFragment);
  NSMutableArray *all = [NSMutableArray array];
  void (^add)(NSString *, NSString *, MKMapItem *) = ^(NSString *title, NSString *subtitle, MKMapItem *place) {
    MKLocalSearchCompletion *c = [MKLocalSearchCompletion new];
    c.title = title, c.subtitle = subtitle, c._apxPlace = place;
    c.titleHighlightRanges = marks(title, words), c.subtitleHighlightRanges = marks(subtitle, words);
    if (![all containsObject:c]) [all addObject:c];
  };
  MKLocalSearchCompleterResultType t = _resultTypes;
  if (t & MKLocalSearchCompleterResultTypeQuery)
    for (NSString *c in apx_categories()) {
      NSString *title = apx_category_title(c);
      if ((!_pointOfInterestFilter || [_pointOfInterestFilter includesCategory:c]) && marks(title, words).count == words.count) add(title, @"Search Nearby", nil);
    }
  for (MKMapItem *m in find(words, _region, _regionPriority == MKLocalSearchRegionPriorityRequired, !!(t & MKLocalSearchCompleterResultTypeAddress), !!(t & MKLocalSearchCompleterResultTypePointOfInterest),
                            !!(t & MKLocalSearchCompleterResultTypePhysicalFeature), _pointOfInterestFilter, _addressFilter))
    if (all.count < 15) add(m.name, [m.address.fullAddress stringByReplacingOccurrencesOfString:@"\n" withString:@", "] ?: @"", m);
  _results = all;
  if ([d respondsToSelector:@selector(completerDidUpdateResults:)]) [d completerDidUpdateResults:self];
}
@end

// ---- Requests that are asked once ----
// `find` gives the answer or an error. UNDOCUMENTED: that a request that is cancelled tells its handler so, and with which error.
#define ASKED_ONCE(Name, Kind, find)                                                                               \
  {                                                                                                                \
    if (_loading) {                                                                                                \
      ApxOnMain(^{ done(nil, apx_map_error(MKErrorLoadingThrottled)); });                                          \
      return;                                                                                                      \
    }                                                                                                              \
    _loading = YES, _cancelled = NO;                                                                               \
    ApxAfter(kWait, ^{                                                                                             \
      self->_loading = NO;                                                                                         \
      NSError *error = nil;                                                                                        \
      Kind answer = nil;                                                                                           \
      if (self->_cancelled) error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]; \
      else if (!apx_map_places()) error = no_service(#Name " (it fails: there is no such service here; the command `map` gives places)"); \
      else if (!(answer = find)) error = apx_map_error(MKErrorPlacemarkNotFound);                                  \
      done(answer, error);                                                                                         \
    });                                                                                                            \
  }                                                                                                                \
  -(void)cancel { if (_loading) _cancelled = YES; }
@implementation MKGeocodingRequest
- (instancetype)initWithAddressString:(NSString *)address {
  if (!address.length) return nil;
  if ((self = [super init])) _addressString = [address copy], _region = MKCoordinateRegionForMapRect(MKMapRectWorld);
  return self;
}
- (NSArray<MKMapItem *> *)_apxFind {
  NSArray *found = own(find(apx_words(_addressString), _region, NO, YES, YES, YES, nil, nil));
  return found.count ? found : nil;
}
- (void)getMapItemsWithCompletionHandler:(void (^)(NSArray<MKMapItem *> *, NSError *))done ASKED_ONCE(MKGeocodingRequest, NSArray *, [self _apxFind])
@end
@implementation MKReverseGeocodingRequest
- (instancetype)initWithLocation:(CLLocation *)location {
  if (!location || !CLLocationCoordinate2DIsValid(location.coordinate)) return nil;
  if ((self = [super init])) _location = [location copy];
  return self;
}
- (NSArray<MKMapItem *> *)_apxFind {  // the nearest one, within a kilometre
  MKMapItem *m = apx_nearest(apx_map_places(), _location.coordinate).firstObject;
  return m && apx_metres_between(m.placemark.coordinate, _location.coordinate) <= 1000 ? @[ [m _apxCopy] ] : nil;
}
- (void)getMapItemsWithCompletionHandler:(void (^)(NSArray<MKMapItem *> *, NSError *))done ASKED_ONCE(MKReverseGeocodingRequest, NSArray *, [self _apxFind])
@end
@implementation MKMapItemRequest
- (instancetype)initWithMapItemIdentifier:(MKMapItemIdentifier *)identifier {
  if ((self = [super init])) _mapItemIdentifier = [identifier copy];
  return self;
}
- (instancetype)initWithMapFeatureAnnotation:(MKMapFeatureAnnotation *)annotation {
  if ((self = [super init])) _mapFeatureAnnotation = annotation;
  return self;
}
- (MKMapFeatureAnnotation *)featureAnnotation { return _mapFeatureAnnotation; }
- (MKMapItem *)_apxFind {
  if (_mapFeatureAnnotation) return [_mapFeatureAnnotation._apxPlace _apxCopy];
  for (MKMapItem *m in apx_map_places()) if ([m.identifier isEqual:_mapItemIdentifier]) return [m _apxCopy];
  return nil;
}
- (void)getMapItemWithCompletionHandler:(void (^)(MKMapItem *, NSError *))done ASKED_ONCE(MKMapItemRequest, MKMapItem *, [self _apxFind])
@end

// ---- Directions ----
@implementation MKDirectionsRequest
- (instancetype)init {
  if ((self = [super init])) _transportType = MKDirectionsTransportTypeAny;
  return self;
}
// UNDOCUMENTED: what is in such an address. The Maps app writes them, which is not here.
- (instancetype)initWithContentsOfURL:(NSURL *)url { return [self init]; }
+ (BOOL)isDirectionsRequestURL:(NSURL *)url { return NO; }
- (id)copyWithZone:(NSZone *)zone {
  MKDirectionsRequest *r = [MKDirectionsRequest new];
  r.source = _source, r.destination = _destination, r.transportType = _transportType, r.requestsAlternateRoutes = _requestsAlternateRoutes;
  r.highwayPreference = _highwayPreference, r.tollPreference = _tollPreference, r.departureDate = _departureDate, r.arrivalDate = _arrivalDate;
  return r;
}
@end
@interface MKDirectionsResponse ()
@property (nonatomic, readwrite) MKMapItem *source, *destination;
@property (nonatomic, readwrite) NSArray<MKRoute *> *routes;
@end
@implementation MKDirectionsResponse
@end
@interface MKETAResponse ()
@property (nonatomic, readwrite) MKMapItem *source, *destination;
@property (nonatomic, readwrite) NSTimeInterval expectedTravelTime;
@property (nonatomic, readwrite) CLLocationDistance distance;
@property (nonatomic, readwrite) NSDate *expectedArrivalDate, *expectedDepartureDate;
@property (nonatomic, readwrite) MKDirectionsTransportType transportType;
@end
@implementation MKETAResponse
@end
@implementation MKDirections {
  MKDirectionsRequest *_request;
  id _answer;
}
- (instancetype)initWithRequest:(MKDirectionsRequest *)request {
  if ((self = [super init])) _request = [request copy];
  return self;
}
- (BOOL)isCalculating { return _answer != nil; }
- (void)_apxRoutes:(void (^)(NSArray<MKRoute *> *, NSError *))done {
  if (_answer) {
    ApxOnMain(^{ done(nil, apx_map_error(MKErrorLoadingThrottled)); });
    return;
  }
  _answer = ApxAfter(kWait, ^{
    self->_answer = nil;
    MKDirectionsRequest *q = self->_request;
    if (!q.source || !q.destination) return done(nil, apx_map_error(MKErrorDirectionsNotFound));
    NSArray *all = apx_map_routes(q.source.location.coordinate, q.destination.location.coordinate, q.transportType);
    if (!all) return done(nil, no_service("MKDirections (it fails: there is no such service here; the command `map` gives routes)"));
    // Those that go where they should not come last.
    all = [all sortedArrayWithOptions:NSSortStable usingComparator:^(MKRoute *a, MKRoute *b) {
      int x = (a.hasTolls && q.tollPreference) + (a.hasHighways && q.highwayPreference), y = (b.hasTolls && q.tollPreference) + (b.hasHighways && q.highwayPreference);
      return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    if (!q.requestsAlternateRoutes && all.count > 1) all = @[ all[0] ];
    done(all.count ? all : nil, all.count ? nil : apx_map_error(MKErrorDirectionsNotFound));
  });
}
- (void)calculateDirectionsWithCompletionHandler:(MKDirectionsHandler)done {
  [self _apxRoutes:^(NSArray<MKRoute *> *routes, NSError *error) {
    if (!routes) return done(nil, error);
    MKDirectionsResponse *r = [MKDirectionsResponse new];
    r.source = self->_request.source, r.destination = self->_request.destination, r.routes = routes;
    done(r, nil);
  }];
}
- (void)calculateETAWithCompletionHandler:(MKETAHandler)done {
  [self _apxRoutes:^(NSArray<MKRoute *> *routes, NSError *error) {
    if (!routes) return done(nil, error);
    MKRoute *best = routes[0];
    MKDirectionsRequest *q = self->_request;
    MKETAResponse *r = [MKETAResponse new];
    r.source = q.source, r.destination = q.destination, r.distance = best.distance, r.expectedTravelTime = best.expectedTravelTime, r.transportType = best.transportType;
    r.expectedDepartureDate = q.departureDate ?: q.arrivalDate ? [q.departureDate ?: q.arrivalDate dateByAddingTimeInterval:q.departureDate ? 0 : -best.expectedTravelTime] : NSDate.date;
    r.expectedArrivalDate = [r.expectedDepartureDate dateByAddingTimeInterval:best.expectedTravelTime];
    done(r, nil);
  }];
}
- (void)cancel {
  if (_answer) ApxCancel(_answer);
  _answer = nil;
}
@end
