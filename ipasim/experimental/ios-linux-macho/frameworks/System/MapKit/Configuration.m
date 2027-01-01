// What a map shows, how, and from where.
#import "MapKit_Private.h"

@implementation MKPointOfInterestFilter {
  NSSet *_said;
  BOOL _excludes;  // all but those, or none but those
}
+ (MKPointOfInterestFilter *)filterIncludingAllCategories {
  static MKPointOfInterestFilter *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [[self alloc] initExcludingCategories:@[]]; });
  return all;
}
+ (MKPointOfInterestFilter *)filterExcludingAllCategories {
  static MKPointOfInterestFilter *none;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ none = [[self alloc] initIncludingCategories:@[]]; });
  return none;
}
- (instancetype)initIncludingCategories:(NSArray *)categories {
  if ((self = [super init])) _said = [NSSet setWithArray:categories ?: @[]];
  return self;
}
- (instancetype)initExcludingCategories:(NSArray *)categories {
  if ((self = [super init])) _said = [NSSet setWithArray:categories ?: @[]], _excludes = YES;
  return self;
}
- (BOOL)includesCategory:(MKPointOfInterestCategory)category { return [_said containsObject:category] != _excludes; }
- (BOOL)excludesCategory:(MKPointOfInterestCategory)category { return ![self includesCategory:category]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_said forKey:@"said"], [c encodeBool:_excludes forKey:@"excludes"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _said = [c decodeObjectOfClasses:[NSSet setWithObjects:NSSet.class, NSString.class, nil] forKey:@"said"] ?: [NSSet set];
    _excludes = [c decodeBoolForKey:@"excludes"];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:MKPointOfInterestFilter.class] && _excludes == ((MKPointOfInterestFilter *)o)->_excludes && [_said isEqual:((MKPointOfInterestFilter *)o)->_said]; }
- (NSUInteger)hash { return _said.hash + _excludes; }
@end
@implementation MKAddressFilter {
  MKAddressFilterOption _included;
}
+ (MKAddressFilter *)filterIncludingAll { return [[self alloc] initExcludingOptions:0]; }
+ (MKAddressFilter *)filterExcludingAll { return [[self alloc] initIncludingOptions:0]; }
- (instancetype)initIncludingOptions:(MKAddressFilterOption)options {
  if ((self = [super init])) _included = options;
  return self;
}
- (instancetype)initExcludingOptions:(MKAddressFilterOption)options {
  if ((self = [super init])) _included = ~options;
  return self;
}
- (BOOL)includesOptions:(MKAddressFilterOption)options { return (_included & options) == options; }
- (BOOL)excludesOptions:(MKAddressFilterOption)options { return !(_included & options); }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInt64:(int64_t)_included forKey:@"included"]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initIncludingOptions:(MKAddressFilterOption)[c decodeInt64ForKey:@"included"]]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:MKAddressFilter.class] && _included == ((MKAddressFilter *)o)->_included; }
- (NSUInteger)hash { return _included; }
@end

@interface MKMapConfiguration ()
- (instancetype)_initApx __attribute__((objc_method_family(init)));
+ (NSArray<NSString *> *)_apxKeys;  // what is copied and archived
@end
@implementation MKMapConfiguration
- (instancetype)_initApx { return [super init]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { for (NSString *key in [self.class _apxKeys]) [c encodeObject:[self valueForKey:key] forKey:key]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  NSSet *kinds = [NSSet setWithObjects:NSNumber.class, MKPointOfInterestFilter.class, nil];
  for (NSString *key in [self.class _apxKeys]) {
    id value = [c decodeObjectOfClasses:kinds forKey:key];
    if (value && [key isEqual:@"pointOfInterestFilter"] == [value isKindOfClass:MKPointOfInterestFilter.class]) [self setValue:value forKey:key];
  }
  return self;
}
+ (NSArray<NSString *> *)_apxKeys { return @[ @"elevationStyle" ]; }
- (id)copyWithZone:(NSZone *)zone {
  MKMapConfiguration *c = [[self.class alloc] init];
  for (NSString *key in [self.class _apxKeys]) [c setValue:[self valueForKey:key] forKey:key];
  return c;
}
@end
#define PLAIN_INITS                                                        \
  -(instancetype)init { return [super _initApx]; }                         \
  -(instancetype)initWithElevationStyle : (MKMapElevationStyle)elevation { \
    if ((self = [self init])) self.elevationStyle = elevation;             \
    return self;                                                           \
  }
@implementation MKStandardMapConfiguration
PLAIN_INITS
- (instancetype)initWithElevationStyle:(MKMapElevationStyle)elevation emphasisStyle:(MKStandardMapEmphasisStyle)emphasis {
  if ((self = [self initWithElevationStyle:elevation])) _emphasisStyle = emphasis;
  return self;
}
- (instancetype)initWithEmphasisStyle:(MKStandardMapEmphasisStyle)emphasis { return [self initWithElevationStyle:MKMapElevationStyleFlat emphasisStyle:emphasis]; }
+ (NSArray<NSString *> *)_apxKeys { return @[ @"elevationStyle", @"emphasisStyle", @"pointOfInterestFilter", @"showsTraffic" ]; }
@end
@implementation MKHybridMapConfiguration
PLAIN_INITS
+ (NSArray<NSString *> *)_apxKeys { return @[ @"elevationStyle", @"pointOfInterestFilter", @"showsTraffic" ]; }
@end
@implementation MKImageryMapConfiguration
PLAIN_INITS
@end

// Its distance, pitch and altitude belong together: changing the altitude moves it, and so does the distance; the pitch turns it around the middle.
@implementation MKMapCamera
+ (instancetype)camera { return [self new]; }
+ (instancetype)cameraLookingAtCenterCoordinate:(CLLocationCoordinate2D)center fromDistance:(CLLocationDistance)distance pitch:(CGFloat)pitch heading:(CLLocationDirection)heading {
  MKMapCamera *c = [self new];
  c.centerCoordinate = center;
  c.centerCoordinateDistance = distance;
  c.pitch = pitch;
  c.heading = heading;
  return c;
}
+ (instancetype)cameraLookingAtCenterCoordinate:(CLLocationCoordinate2D)center fromEyeCoordinate:(CLLocationCoordinate2D)eye eyeAltitude:(CLLocationDistance)altitude {
  double far = apx_metres_between(center, eye), heading = 0;
  if (far > 0) {
    MKMapPoint a = MKMapPointForCoordinate(eye), b = MKMapPointForCoordinate(center);
    double dx = b.x - a.x;
    dx -= MKMapSizeWorld.width * round(dx / MKMapSizeWorld.width);
    heading = atan2(dx, a.y - b.y) * 180 / M_PI;
  }
  return [self cameraLookingAtCenterCoordinate:center fromDistance:hypot(far, altitude) pitch:altitude > 0 ? atan2(far, altitude) * 180 / M_PI : 0 heading:heading];
}
// UNDOCUMENTED: a kilometre from top to bottom, and, where it may, 45 degrees.
+ (instancetype)cameraLookingAtMapItem:(MKMapItem *)item forViewSize:(CGSize)size allowPitch:(BOOL)allowPitch {
  return [self cameraLookingAtCenterCoordinate:item.location.coordinate fromDistance:1000 / 0.5359 pitch:allowPitch ? 45 : 0 heading:0];
}
- (void)setHeading:(CLLocationDirection)heading { _heading = isfinite(heading) ? heading - 360 * floor(heading / 360) : 0; }
- (void)setPitch:(CGFloat)pitch { _pitch = MIN(85, MAX(0, pitch)); }
- (void)setCenterCoordinateDistance:(CLLocationDistance)distance { _centerCoordinateDistance = MAX(0, distance); }
- (CLLocationDistance)altitude { return _centerCoordinateDistance * cos(_pitch * M_PI / 180); }
- (void)setAltitude:(CLLocationDistance)altitude { _centerCoordinateDistance = MAX(0, altitude) / cos(_pitch * M_PI / 180); }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeDouble:_centerCoordinate.latitude forKey:@"latitude"], [c encodeDouble:_centerCoordinate.longitude forKey:@"longitude"];
  [c encodeDouble:_centerCoordinateDistance forKey:@"distance"], [c encodeDouble:_heading forKey:@"heading"], [c encodeDouble:_pitch forKey:@"pitch"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _centerCoordinate = CLLocationCoordinate2DMake([c decodeDoubleForKey:@"latitude"], [c decodeDoubleForKey:@"longitude"]);
    self.centerCoordinateDistance = [c decodeDoubleForKey:@"distance"];
    self.heading = [c decodeDoubleForKey:@"heading"];
    self.pitch = [c decodeDoubleForKey:@"pitch"];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [MKMapCamera cameraLookingAtCenterCoordinate:_centerCoordinate fromDistance:_centerCoordinateDistance pitch:_pitch heading:_heading]; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:MKMapCamera.class]) return NO;
  MKMapCamera *c = o;
  return c->_centerCoordinate.latitude == _centerCoordinate.latitude && c->_centerCoordinate.longitude == _centerCoordinate.longitude &&
         c->_centerCoordinateDistance == _centerCoordinateDistance && c->_heading == _heading && c->_pitch == _pitch;
}
- (NSUInteger)hash { return (NSUInteger)(int64_t)(_centerCoordinate.latitude * 1000 + _centerCoordinate.longitude * 7000 + _heading); }
- (NSString *)description {
  return [NSString stringWithFormat:@"<MKMapCamera %p centerCoordinate:%+.6f, %+.6f centerCoordinateDistance:%.0f pitch:%.0f heading:%.0f>", self, _centerCoordinate.latitude,
                                    _centerCoordinate.longitude, _centerCoordinateDistance, _pitch, _heading];
}
@end

@implementation MKMapCameraBoundary
- (instancetype)initWithMapRect:(MKMapRect)r {
  if (!isfinite(r.origin.x) || !isfinite(r.origin.y) || !isfinite(r.size.width) || !isfinite(r.size.height) || r.size.width < 0 || r.size.height < 0) return nil;
  if ((self = [super init])) _mapRect = r;
  return self;
}
- (instancetype)initWithCoordinateRegion:(MKCoordinateRegion)region {
  if (!CLLocationCoordinate2DIsValid(region.center)) return nil;
  return [self initWithMapRect:apx_rect_of_region(region)];
}
- (MKCoordinateRegion)region { return MKCoordinateRegionForMapRect(_mapRect); }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeDouble:_mapRect.origin.x forKey:@"x"], [c encodeDouble:_mapRect.origin.y forKey:@"y"];
  [c encodeDouble:_mapRect.size.width forKey:@"width"], [c encodeDouble:_mapRect.size.height forKey:@"height"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithMapRect:MKMapRectMake([c decodeDoubleForKey:@"x"], [c decodeDoubleForKey:@"y"], [c decodeDoubleForKey:@"width"], [c decodeDoubleForKey:@"height"])];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

const CLLocationDistance MKMapCameraZoomDefault = -1;  // UNDOCUMENTED: the number
@implementation MKMapCameraZoomRange
- (instancetype)initWithMinCenterCoordinateDistance:(CLLocationDistance)min maxCenterCoordinateDistance:(CLLocationDistance)max {
  if (min >= 0 && max >= 0 && min > max) return nil;
  if ((self = [super init])) _minCenterCoordinateDistance = min, _maxCenterCoordinateDistance = max;
  return self;
}
- (instancetype)initWithMinCenterCoordinateDistance:(CLLocationDistance)min { return [self initWithMinCenterCoordinateDistance:min maxCenterCoordinateDistance:MKMapCameraZoomDefault]; }
- (instancetype)initWithMaxCenterCoordinateDistance:(CLLocationDistance)max { return [self initWithMinCenterCoordinateDistance:MKMapCameraZoomDefault maxCenterCoordinateDistance:max]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeDouble:_minCenterCoordinateDistance forKey:@"min"], [c encodeDouble:_maxCenterCoordinateDistance forKey:@"max"]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithMinCenterCoordinateDistance:[c decodeDoubleForKey:@"min"] maxCenterCoordinateDistance:[c decodeDoubleForKey:@"max"]]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
