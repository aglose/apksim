#import <CoreLocation/CoreLocation.h>

const CLLocationDistance kCLDistanceFilterNone = -1, CLLocationDistanceMax = __DBL_MAX__;
const NSTimeInterval CLTimeIntervalMax = __DBL_MAX__;
const CLLocationDegrees kCLHeadingFilterNone = -1;
const CLLocationAccuracy kCLLocationAccuracyBestForNavigation = -2, kCLLocationAccuracyBest = -1,
                         kCLLocationAccuracyNearestTenMeters = 10, kCLLocationAccuracyHundredMeters = 100,
                         kCLLocationAccuracyKilometer = 1000, kCLLocationAccuracyThreeKilometers = 3000,
                         kCLLocationAccuracyReduced = __DBL_MAX__;
const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid = {-180, -180};
NSErrorDomain const kCLErrorDomain = @"kCLErrorDomain",
                    CLLocationPushServiceErrorDomain = @"CLLocationPushServiceErrorDomain";
NSString *const kCLErrorUserInfoAlternateRegionKey = @"AlternateRegion";

BOOL CLLocationCoordinate2DIsValid(CLLocationCoordinate2D c) {
  return fabs(c.latitude) <= 90 && fabs(c.longitude) <= 180;
}
CLLocationCoordinate2D CLLocationCoordinate2DMake(CLLocationDegrees latitude, CLLocationDegrees longitude) {
  return (CLLocationCoordinate2D){latitude, longitude};
}

// The length of the shortest line on the WGS 84 ellipsoid: T. Vincenty's inverse formula (1975).
static double distance(CLLocationCoordinate2D p, CLLocationCoordinate2D q) {
  const double a = 6378137, f = 1 / 298.257223563, b = a * (1 - f), rad = M_PI / 180;
  double L = remainder(q.longitude - p.longitude, 360) * rad;
  if (L == 0 && p.latitude == q.latitude) return 0;
  double u1 = atan((1 - f) * tan(p.latitude * rad)), u2 = atan((1 - f) * tan(q.latitude * rad));
  double s1 = sin(u1), c1 = cos(u1), s2 = sin(u2), c2 = cos(u2);
  double lambda = L;
  for (int i = 0; i < 100; i++) {
    double sl = sin(lambda), cl = cos(lambda);
    double sinSigma = hypot(c2 * sl, c1 * s2 - s1 * c2 * cl), cosSigma = s1 * s2 + c1 * c2 * cl;
    if (sinSigma == 0) return cosSigma > 0 ? 0 : M_PI * b;
    double sigma = atan2(sinSigma, cosSigma), sinAlpha = c1 * c2 * sl / sinSigma, cos2 = 1 - sinAlpha * sinAlpha;
    double cosM = cos2 > 0 ? cosSigma - 2 * s1 * s2 / cos2 : 0;
    double C = f / 16 * cos2 * (4 + f * (4 - 3 * cos2)), before = lambda;
    lambda = L + (1 - C) * f * sinAlpha * (sigma + C * sinSigma * (cosM + C * cosSigma * (2 * cosM * cosM - 1)));
    if (fabs(lambda - before) > 1e-12) continue;
    double k = cos2 * (a * a - b * b) / (b * b);
    double A = 1 + k / 16384 * (4096 + k * (-768 + k * (320 - 175 * k))),
           B = k / 1024 * (256 + k * (-128 + k * (74 - 47 * k)));
    double delta = B * sinSigma *
                   (cosM + B / 4 *
                               (cosSigma * (2 * cosM * cosM - 1) -
                                B / 6 * cosM * (4 * sinSigma * sinSigma - 3) * (4 * cosM * cosM - 3)));
    return b * A * (sigma - delta);
  }
  // Nearly opposite points, where the iteration has no end: on the sphere.
  double h = pow(sin((q.latitude - p.latitude) * rad / 2), 2) +
             cos(p.latitude * rad) * cos(q.latitude * rad) * pow(sin(L / 2), 2);
  return 2 * 6371008.8 * asin(fmin(1, sqrt(h)));
}

@implementation CLFloor
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _level = [c decodeIntegerForKey:@"level"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInteger:_level forKey:@"level"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation CLLocationSourceInformation
- (instancetype)initWithSoftwareSimulationState:(BOOL)software andExternalAccessoryState:(BOOL)accessory {
  if ((self = [super init])) _isSimulatedBySoftware = software, _isProducedByAccessory = accessory;
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeBool:_isSimulatedBySoftware forKey:@"software"], [c encodeBool:_isProducedByAccessory forKey:@"accessory"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithSoftwareSimulationState:[c decodeBoolForKey:@"software"] andExternalAccessoryState:[c decodeBoolForKey:@"accessory"]];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation CLLocation
- (instancetype)initWithLatitude:(CLLocationDegrees)latitude longitude:(CLLocationDegrees)longitude {
  return [self initWithCoordinate:CLLocationCoordinate2DMake(latitude, longitude) altitude:0 horizontalAccuracy:0
                 verticalAccuracy:-1 timestamp:[NSDate date]];
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)h
                  verticalAccuracy:(CLLocationAccuracy)v
                         timestamp:(NSDate *)timestamp {
  return [self initWithCoordinate:coordinate altitude:altitude horizontalAccuracy:h verticalAccuracy:v course:-1
                            speed:-1
                        timestamp:timestamp];
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)h
                  verticalAccuracy:(CLLocationAccuracy)v
                            course:(CLLocationDirection)course
                             speed:(CLLocationSpeed)speed
                         timestamp:(NSDate *)timestamp {
  if ((self = [super init])) {
    _coordinate = coordinate;
    _altitude = altitude;
    _horizontalAccuracy = h;
    _verticalAccuracy = v;
    _course = course;
    _speed = speed;
    _courseAccuracy = _speedAccuracy = -1;
    _timestamp = [timestamp copy];
  }
  return self;
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)h
                  verticalAccuracy:(CLLocationAccuracy)v
                            course:(CLLocationDirection)course
                    courseAccuracy:(CLLocationDirectionAccuracy)courseAccuracy
                             speed:(CLLocationSpeed)speed
                     speedAccuracy:(CLLocationSpeedAccuracy)speedAccuracy
                         timestamp:(NSDate *)timestamp {
  if ((self = [self initWithCoordinate:coordinate altitude:altitude horizontalAccuracy:h verticalAccuracy:v course:course speed:speed timestamp:timestamp]))
    _courseAccuracy = courseAccuracy, _speedAccuracy = speedAccuracy;
  return self;
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate
                          altitude:(CLLocationDistance)altitude
                horizontalAccuracy:(CLLocationAccuracy)h
                  verticalAccuracy:(CLLocationAccuracy)v
                            course:(CLLocationDirection)course
                    courseAccuracy:(CLLocationDirectionAccuracy)courseAccuracy
                             speed:(CLLocationSpeed)speed
                     speedAccuracy:(CLLocationSpeedAccuracy)speedAccuracy
                         timestamp:(NSDate *)timestamp
                        sourceInfo:(CLLocationSourceInformation *)source {
  if ((self = [self initWithCoordinate:coordinate altitude:altitude horizontalAccuracy:h verticalAccuracy:v course:course courseAccuracy:courseAccuracy speed:speed
                         speedAccuracy:speedAccuracy timestamp:timestamp]))
    _sourceInformation = source;
  return self;
}
- (instancetype)init { return [self initWithLatitude:0 longitude:0]; }
- (CLLocationDistance)ellipsoidalAltitude { return _altitude; }
- (CLLocationDistance)distanceFromLocation:(const CLLocation *)location {
  return location ? distance(_coordinate, ((CLLocation *)location).coordinate) : 0;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  double v[] = {
      _coordinate.latitude, _coordinate.longitude, _altitude, _horizontalAccuracy, _verticalAccuracy, _course, _speed};
  static NSString *const keys[] = {@"lat", @"lon", @"altitude", @"hAccuracy", @"vAccuracy", @"course", @"speed"};
  for (int i = 0; i < 7; i++) [c encodeDouble:v[i] forKey:keys[i]];
  [c encodeObject:_timestamp forKey:@"timestamp"];
  if (_sourceInformation) [c encodeObject:_sourceInformation forKey:@"source"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  CLLocationCoordinate2D p = {[c decodeDoubleForKey:@"lat"], [c decodeDoubleForKey:@"lon"]};
  _sourceInformation = [c decodeObjectOfClass:CLLocationSourceInformation.class forKey:@"source"];
  return [self initWithCoordinate:p altitude:[c decodeDoubleForKey:@"altitude"]
               horizontalAccuracy:[c decodeDoubleForKey:@"hAccuracy"]
                 verticalAccuracy:[c decodeDoubleForKey:@"vAccuracy"]
                           course:[c decodeDoubleForKey:@"course"]
                            speed:[c decodeDoubleForKey:@"speed"]
                        timestamp:[c decodeObjectOfClass:[NSDate class] forKey:@"timestamp"]];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<%+.8f,%+.8f> +/- %.2fm (speed %.2f mps / course %.2f) @ %@",
                                    _coordinate.latitude, _coordinate.longitude, _horizontalAccuracy, _speed, _course,
                                    [NSDateFormatter localizedStringFromDate:_timestamp
                                                                   dateStyle:NSDateFormatterShortStyle
                                                                   timeStyle:NSDateFormatterFullStyle]];
}
@end

@implementation CLHeading
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_timestamp forKey:@"timestamp"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) _timestamp = [c decodeObjectOfClass:[NSDate class] forKey:@"timestamp"];
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation CLRegion {
 @protected
  NSString *_identifier;
}
@synthesize identifier = _identifier;
- (instancetype)init {
  if ((self = [super init])) _notifyOnEntry = _notifyOnExit = YES;
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_identifier forKey:@"identifier"];
  [c encodeBool:_notifyOnEntry forKey:@"entry"];
  [c encodeBool:_notifyOnExit forKey:@"exit"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    _identifier = [c decodeObjectOfClass:[NSString class] forKey:@"identifier"];
    _notifyOnEntry = [c decodeBoolForKey:@"entry"];
    _notifyOnExit = [c decodeBoolForKey:@"exit"];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  CLRegion *r = [[self class] new];
  r->_identifier = _identifier;
  r->_notifyOnEntry = _notifyOnEntry;
  r->_notifyOnExit = _notifyOnExit;
  return r;
}
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[CLRegion class]] && [((CLRegion *)o).identifier isEqualToString:_identifier];
}
- (NSUInteger)hash { return _identifier.hash; }
@end
@implementation CLCircularRegion
- (instancetype)initWithCenter:(CLLocationCoordinate2D)center
                        radius:(CLLocationDistance)radius
                    identifier:(NSString *)identifier {
  if ((self = [super init])) {
    _center = center;
    _radius = radius;
    _identifier = [identifier copy];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeDouble:_center.latitude forKey:@"lat"];
  [c encodeDouble:_center.longitude forKey:@"lon"];
  [c encodeDouble:_radius forKey:@"radius"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _center = CLLocationCoordinate2DMake([c decodeDoubleForKey:@"lat"], [c decodeDoubleForKey:@"lon"]);
    _radius = [c decodeDoubleForKey:@"radius"];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  CLCircularRegion *r = [super copyWithZone:zone];
  r->_center = _center;
  r->_radius = _radius;
  return r;
}
- (BOOL)containsCoordinate:(CLLocationCoordinate2D)c { return distance(_center, c) <= _radius; }
- (NSString *)description {
  return [NSString stringWithFormat:@"CLCircularRegion (identifier:'%@', center:<%+.8f,%+.8f>, radius:%.2fm)",
                                    _identifier, _center.latitude, _center.longitude, _radius];
}
@end

@implementation CLPlacemark
- (instancetype)initWithPlacemark:(CLPlacemark *)p {
  if ((self = [super init])) {
    for (NSString *key in [CLPlacemark _apxKeys]) [self setValue:[p valueForKey:key] forKey:key];
  }
  return self;
}
+ (NSArray<NSString *> *)_apxKeys {
  return @[
    @"location", @"region", @"timeZone", @"name", @"thoroughfare", @"subThoroughfare", @"locality", @"subLocality",
    @"administrativeArea", @"subAdministrativeArea", @"postalCode", @"ISOcountryCode", @"country", @"inlandWater",
    @"ocean", @"areasOfInterest"
  ];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  for (NSString *key in [CLPlacemark _apxKeys]) [c encodeObject:[self valueForKey:key] forKey:key];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    NSSet *all = [NSSet setWithObjects:[CLLocation class], [CLRegion class], [NSTimeZone class], [NSString class],
                                       [NSArray class], nil];
    for (NSString *key in [CLPlacemark _apxKeys]) [self setValue:[c decodeObjectOfClasses:all forKey:key] forKey:key];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [[[self class] alloc] initWithPlacemark:self]; }
@end
