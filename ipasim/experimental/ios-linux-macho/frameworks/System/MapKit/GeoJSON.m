// GeoJSON (RFC 7946) as shapes, and distances as text.
#import "MapKit_Private.h"

@interface MKGeoJSONFeature ()
@property (nonatomic, readwrite) NSString *identifier;
@property (nonatomic, readwrite) NSData *properties;
@property (nonatomic, readwrite) NSArray *geometry;
@end
@implementation MKGeoJSONFeature
@end
// A position: longitude, latitude, and what more there may be.
static BOOL position(id p, CLLocationCoordinate2D *c) {
  if (![p isKindOfClass:NSArray.class] || [p count] < 2 || ![p[0] isKindOfClass:NSNumber.class] || ![p[1] isKindOfClass:NSNumber.class]) return NO;
  *c = CLLocationCoordinate2DMake([p[1] doubleValue], [p[0] doubleValue]);
  return isfinite(c->latitude) && isfinite(c->longitude) && fabs(c->latitude) <= 90;
}
static NSData *positions(id list, NSUInteger least) {
  if (![list isKindOfClass:NSArray.class] || [list count] < least) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:[list count] * sizeof(MKMapPoint)];
  MKMapPoint *p = d.mutableBytes;
  for (id one in list) {
    CLLocationCoordinate2D c;
    if (!position(one, &c)) return nil;
    double turns = floor((c.longitude + 180) / 360);  // some files go on beyond 180 degrees
    if (c.longitude == 180) turns = 0;
    c.longitude -= 360 * turns;
    *p = MKMapPointForCoordinate(c);
    p++->x += turns * MKMapSizeWorld.width;
  }
  return d;
}
#define COUNT(d) (d).length / sizeof(MKMapPoint)
static MKPolygon *polygon(id rings) {
  if (![rings isKindOfClass:NSArray.class] || ![rings count]) return nil;
  NSData *outer = nil;
  NSMutableArray *inside = [NSMutableArray array];
  for (id ring in rings) {
    NSData *d = positions(ring, 4);
    if (!d) return nil;
    if (!outer) outer = d;
    else [inside addObject:[MKPolygon polygonWithPoints:d.bytes count:COUNT(d)]];
  }
  return [MKPolygon polygonWithPoints:outer.bytes count:COUNT(outer) interiorPolygons:inside.count ? inside : nil];
}
// Adds the shapes of a geometry: one, or those of a collection. NO: it is damaged.
static BOOL geometry(NSDictionary *g, NSMutableArray *to, int depth) {
  if (![g isKindOfClass:NSDictionary.class] || depth > 16) return NO;
  NSString *type = g[@"type"];
  id c = g[@"coordinates"], made = nil;
  if (![type isKindOfClass:NSString.class]) return NO;
  if ([type isEqual:@"GeometryCollection"]) {
    NSArray *all = g[@"geometries"];
    if (![all isKindOfClass:NSArray.class]) return NO;
    for (id one in all) if (!geometry(one, to, depth + 1)) return NO;
    return YES;
  }
  if ([type isEqual:@"Point"]) {
    CLLocationCoordinate2D at;
    if (position(c, &at)) made = [[MKPointAnnotation alloc] initWithCoordinate:at];
  } else if ([type isEqual:@"MultiPoint"]) {
    NSData *d = positions(c, 0);
    if (d) made = [MKMultiPoint apxPoints:d.bytes count:COUNT(d)];
  } else if ([type isEqual:@"LineString"]) {
    NSData *d = positions(c, 2);
    if (d) made = [MKPolyline polylineWithPoints:d.bytes count:COUNT(d)];
  } else if ([type isEqual:@"Polygon"]) {
    made = polygon(c);
  } else if ([type isEqual:@"MultiLineString"] || [type isEqual:@"MultiPolygon"]) {
    if (![c isKindOfClass:NSArray.class]) return NO;
    NSMutableArray *all = [NSMutableArray array];
    BOOL lines = [type isEqual:@"MultiLineString"];
    for (id one in c) {
      NSData *d = lines ? positions(one, 2) : nil;
      id shape = d ? [MKPolyline polylineWithPoints:d.bytes count:COUNT(d)] : lines ? nil : polygon(one);
      if (!shape) return NO;
      [all addObject:shape];
    }
    made = lines ? [[MKMultiPolyline alloc] initWithPolylines:all] : [[MKMultiPolygon alloc] initWithPolygons:all];
  }
  if (made) [to addObject:made];
  return made != nil;
}
static BOOL object(NSDictionary *o, NSMutableArray *to) {
  if (![o isKindOfClass:NSDictionary.class]) return NO;
  if ([o[@"type"] isEqual:@"FeatureCollection"]) {
    if (![o[@"features"] isKindOfClass:NSArray.class]) return NO;
    for (NSDictionary *f in o[@"features"]) if (![f isKindOfClass:NSDictionary.class] || ![f[@"type"] isEqual:@"Feature"] || !object(f, to)) return NO;
    return YES;
  }
  if (![o[@"type"] isEqual:@"Feature"]) return geometry(o, to, 0);
  MKGeoJSONFeature *f = [MKGeoJSONFeature new];
  NSMutableArray *shapes = [NSMutableArray array];
  id g = o[@"geometry"], p = o[@"properties"], i = o[@"id"];
  if (g && g != NSNull.null && !geometry(g, shapes, 0)) return NO;
  f.geometry = shapes;
  if ([p isKindOfClass:NSDictionary.class]) f.properties = [NSJSONSerialization dataWithJSONObject:p options:0 error:NULL];
  f.identifier = [i isKindOfClass:NSString.class] ? i : [i isKindOfClass:NSNumber.class] ? [i stringValue] : nil;
  [to addObject:f];
  return YES;
}
@implementation MKGeoJSONDecoder
- (NSArray<id<MKGeoJSONObject>> *)geoJSONObjectsWithData:(NSData *)data error:(NSError **)error {
  NSError *why = nil;
  id o = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&why] : nil;
  NSMutableArray *all = [NSMutableArray array];
  if (o && object(o, all)) return all;
  if (error) *error = [NSError errorWithDomain:MKErrorDomain code:MKErrorDecodingFailed userInfo:why ? @{NSUnderlyingErrorKey : why} : nil];
  return nil;
}
@end

// ---- Distances ----
// UNDOCUMENTED: how they are rounded. Metres and feet go by 50 (by 10 and 1 for short ones), a kilometre and a mile have one digit up to 10.
@implementation MKDistanceFormatter
- (instancetype)init {
  if ((self = [super init])) _locale = NSLocale.autoupdatingCurrentLocale;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _locale = [c decodeObjectOfClass:NSLocale.class forKey:@"locale"] ?: NSLocale.autoupdatingCurrentLocale;
    _units = (MKDistanceFormatterUnits)[c decodeIntegerForKey:@"units"], _unitStyle = (MKDistanceFormatterUnitStyle)[c decodeIntegerForKey:@"unitStyle"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeObject:_locale forKey:@"locale"], [c encodeInteger:(NSInteger)_units forKey:@"units"], [c encodeInteger:(NSInteger)_unitStyle forKey:@"unitStyle"];
}
- (id)copyWithZone:(NSZone *)zone {
  MKDistanceFormatter *f = [self.class new];
  f.locale = _locale, f.units = _units, f.unitStyle = _unitStyle;
  return f;
}
- (void)setLocale:(NSLocale *)locale { _locale = [locale copy] ?: NSLocale.autoupdatingCurrentLocale; }
- (NSString *)stringFromDistance:(CLLocationDistance)metres {
  if (!isfinite(metres)) return @"";
  MKDistanceFormatterUnits units = _units;
  if (units == MKDistanceFormatterUnitsDefault) {
    NSString *country = _locale.countryCode;
    units = [_locale objectForKey:NSLocaleUsesMetricSystem] && [[_locale objectForKey:NSLocaleUsesMetricSystem] boolValue] ? MKDistanceFormatterUnitsMetric : MKDistanceFormatterUnitsImperial;
    if ([country isEqual:@"GB"]) units = MKDistanceFormatterUnitsImperialWithYards;
  }
  BOOL metric = units == MKDistanceFormatterUnitsMetric, yards = units == MKDistanceFormatterUnitsImperialWithYards;
  double small = metric ? metres : metres / (yards ? 0.9144 : 0.3048), big = metres / (metric ? 1000 : 1609.344), size = fabs(small);
  NSUnitLength *unit;
  double value;
  int digits = 0;
  if (fabs(big) < (metric ? 0.975 : 0.095)) {
    double by = size < 10 ? 1 : size < 100 ? 10 : 50;
    value = round(small / by) * by;
    unit = metric ? NSUnitLength.meters : yards ? NSUnitLength.yards : NSUnitLength.feet;
  } else {
    digits = fabs(big) < 9.95 ? 1 : 0;
    value = big;
    unit = metric ? NSUnitLength.kilometers : NSUnitLength.miles;
  }
  NSMeasurementFormatter *f = [NSMeasurementFormatter new];
  f.locale = _locale;
  f.unitOptions = NSMeasurementFormatterUnitOptionsProvidedUnit;
  f.unitStyle = _unitStyle == MKDistanceFormatterUnitStyleFull ? NSFormattingUnitStyleLong : NSFormattingUnitStyleMedium;
  f.numberFormatter.locale = _locale;
  f.numberFormatter.minimumFractionDigits = 0;
  f.numberFormatter.maximumFractionDigits = digits;
  return [f stringFromMeasurement:[[NSMeasurement alloc] initWithDoubleValue:value unit:unit]];
}
- (NSString *)stringForObjectValue:(id)o { return [o isKindOfClass:NSNumber.class] ? [self stringFromDistance:[o doubleValue]] : nil; }
- (CLLocationDistance)distanceFromString:(NSString *)text {
  NSScanner *s = [NSScanner scannerWithString:text ?: @""];
  s.locale = _locale;
  double v;
  if (![s scanDouble:&v] || !isfinite(v) || v < 0) return -1;
  NSString *unit = [[text substringFromIndex:s.scanLocation] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .\u00a0\u202f"]].lowercaseString;
  NSDictionary *metres = @{@"m" : @1, @"km" : @1000, @"mi" : @1609.344, @"ft" : @0.3048, @"yd" : @0.9144, @"cm" : @0.01, @"in" : @0.0254};
  if (metres[unit]) return v * [metres[unit] doubleValue];
  // The whole names, also those that this formatter writes in its language.
  for (NSString *one in @[ @"km:kilomet", @"mi:mile", @"ft:feet", @"ft:foot", @"yd:yard", @"cm:centimet", @"in:inch", @"m:met" ]) {
    NSArray *pair = [one componentsSeparatedByString:@":"];
    if ([unit hasPrefix:pair[1]]) return v * [metres[pair[0]] doubleValue];
  }
  if (!unit.length) {
    BOOL metric = _units == MKDistanceFormatterUnitsMetric || (_units == MKDistanceFormatterUnitsDefault && [[_locale objectForKey:NSLocaleUsesMetricSystem] boolValue]);
    return v * (metric ? 1000 : 1609.344);  // UNDOCUMENTED: a number alone counts as the large unit
  }
  return -1;
}
- (BOOL)getObjectValue:(id *)o forString:(NSString *)text errorDescription:(NSString **)error {
  double metres = [self distanceFromString:text];
  if (metres >= 0 && o) *o = @(metres);
  if (metres < 0 && error) *error = @"The text is no distance";
  return metres >= 0;
}
@end
